import Foundation

public struct AirportWeather: Decodable, Sendable {
    public let icaoId: String
    public let obsTime: Double
    public let temp: Double?
    public let wspd: Double?
    public let wgst: Double?
    public let lat: Double
    public let lon: Double
    public let cover: String?
    public let rawOb: String?
    public let wdir: WeatherValue?
    public let visib: WeatherValue?

    public enum WeatherValue: Decodable, Sendable {
        case number(Double), text(String)
        public init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let number = try? value.decode(Double.self) { self = .number(number) }
            else { self = .text(try value.decode(String.self)) }
        }
        var number: Double? {
            let value: Double?
            switch self { case .number(let n): value = n; case .text(let t): value = Double(t) }
            guard let value, value.isFinite else { return nil }
            return value
        }
    }
    public var observedAt: Date { Date(timeIntervalSince1970: obsTime) }
    public var temperature: String {
        guard let temp, let value = Int(exactly: temp.rounded()) else { return "Temperature unavailable" }
        return "\(value)°C"
    }
    public var conditions: String {
        switch cover {
        case "CLR", "SKC": return "Clear skies"
        case "FEW": return "Mostly clear"
        case "SCT": return "Scattered clouds"
        case "BKN": return "Mostly cloudy"
        case "OVC": return "Overcast"
        case "OVX": return "Sky obscured"
        default: return "Sky not reported"
        }
    }
    public var wind: String {
        guard let wspd, wspd >= 0, let speed = Int(exactly: wspd.rounded()) else { return "Not reported" }
        if speed == 0 { return "Calm" }
        let direction: String
        if let degrees = wdir?.number {
            let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
            direction = points[Int((degrees.truncatingRemainder(dividingBy: 360) + 360 + 22.5) / 45) % 8]
        } else if case .text("VRB") = wdir { direction = "Variable" }
        else { direction = "Direction unknown" }
        let gusts = wgst.flatMap { $0 >= 0 ? Int(exactly: $0.rounded()) : nil }.map { " · gust \($0)" } ?? ""
        return "\(direction) \(speed)\(gusts) kt"
    }
    public var visibility: String {
        // METAR JSON uses statute miles, while 9999 in the raw report means >=10 km.
        if rawOb?.components(separatedBy: .whitespaces).contains("9999") == true ||
            rawOb?.components(separatedBy: .whitespaces).contains("CAVOK") == true { return "10+ km" }
        if let miles = visib?.number, miles >= 0, (miles * 1.609344).isFinite { return String(format: "%.1f km", miles * 1.609344) }
        if case .text(let value) = visib, value.hasSuffix("+"), let miles = Double(value.dropLast()), miles >= 0, (miles * 1.609344).isFinite {
            return String(format: "%.1f+ km", miles * 1.609344)
        }
        return "Not reported"
    }
    public static func nearest(in data: Data, latitude: Double, longitude: Double, now: Date = Date()) throws -> AirportWeather? {
        let reports = try JSONDecoder().decode([AirportWeather].self, from: data)
        return reports.filter {
            (0...10800).contains(now.timeIntervalSince($0.observedAt)) &&
            (-90...90).contains($0.lat) && (-180...180).contains($0.lon) &&
            Flight.distanceKm(fromLatitude: latitude, longitude: longitude, toLatitude: $0.lat, longitude: $0.lon) <= 150
        }.min {
            let left = Flight.distanceKm(fromLatitude: latitude, longitude: longitude, toLatitude: $0.lat, longitude: $0.lon)
            let right = Flight.distanceKm(fromLatitude: latitude, longitude: longitude, toLatitude: $1.lat, longitude: $1.lon)
            return left == right ? $0.obsTime > $1.obsTime : left < right
        }
    }
}

public actor AirportWeatherClient {
    public static let shared = AirportWeatherClient()
    private let session: URLSession
    private var responses: [String: (Date, Data)] = [:]
    private var pending: [String: Task<Data, Error>] = [:]
    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }
    public func fetch(stations: [String], latitude: Double, longitude: Double) async throws -> AirportWeather? {
        let key = stations.filter { $0.count == 4 && $0.allSatisfy(\.isLetter) }.sorted().joined(separator: ",")
        guard !key.isEmpty else { return nil }
        let data: Data
        if let cached = responses[key], Date().timeIntervalSince(cached.0) < 600 { data = cached.1 }
        else {
            let task: Task<Data, Error>
            if let existing = pending[key] { task = existing }
            else {
                let session = self.session
                task = Task {
                    var url = URLComponents(string: "https://aviationweather.gov/api/data/metar")!
                    url.queryItems = [URLQueryItem(name: "ids", value: key), URLQueryItem(name: "format", value: "json")]
                    var request = URLRequest(url: url.url!)
                    request.setValue("AirAbove/1.0 (support@erikferrari.com)", forHTTPHeaderField: "User-Agent")
                    let (bytes, response) = try await session.data(for: request)
                    guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                    if response.statusCode == 204 { return Data("[]".utf8) }
                    guard response.statusCode == 200, bytes.count < 1_000_000 else { throw URLError(.badServerResponse) }
                    return bytes
                }
                pending[key] = task
            }
            do { data = try await task.value }
            catch { pending[key] = nil; throw error }
            pending[key] = nil
            responses[key] = (Date(), data)
            if responses.count > 16, let oldest = responses.min(by: { $0.value.0 < $1.value.0 })?.key { responses[oldest] = nil }
        }
        return try AirportWeather.nearest(in: data, latitude: latitude, longitude: longitude)
    }
}
