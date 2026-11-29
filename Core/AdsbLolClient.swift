import Foundation

public protocol FlightFetching: Sendable {
    func fetch(_ query: FlightQuery) async throws -> FlightFeedSnapshot
}

public struct AdsbLolClient: FlightFetching {
    private let useAdsbFi: Bool
    private let session: URLSession
    private let now: @Sendable () -> Date

    public init(useAdsbFi: Bool = false, session: URLSession? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        self.session = session ?? URLSession(configuration: configuration)
        self.now = now
        self.useAdsbFi = useAdsbFi
    }

    public func fetch(_ query: FlightQuery) async throws -> FlightFeedSnapshot {
        var request = FlightFeedRequest.request(for: query)
        if useAdsbFi {
            request.url = URL(string: "https://opendata.adsb.fi/api/v3/lat/\(query.latitude)/lon/\(query.longitude)/dist/\(query.radiusNm)")!
        }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw FlightFeedError.invalidResponse }
        guard http.statusCode == 200 else {
            throw FlightFeedError.httpStatus(http.statusCode, retryAfter: Self.retryAfter(http, now: now()))
        }
        guard data.count <= 5_000_000 else { throw FlightFeedError.invalidResponse }
        let serverDate = http.value(forHTTPHeaderField: "Date").flatMap(Self.httpDate)
        var cacheAge: TimeInterval = 0
        if let ageHeader = http.value(forHTTPHeaderField: "Age") {
            guard let age = Double(ageHeader), age.isFinite, age >= 0 else { throw FlightFeedError.invalidResponse }
            cacheAge = age
        }
        let snapshot = try AdsbLolResponse.decode(data, query: query, receivedAt: now(), serverDate: serverDate, cacheAge: cacheAge)
        return FlightFeedSnapshot(flights: snapshot.flights, generatedAt: snapshot.generatedAt,
                                  isStale: snapshot.isStale, source: useAdsbFi ? "adsb.fi" : "ADSB.lol")
    }

    static func retryAfter(_ response: HTTPURLResponse, now: Date) -> TimeInterval? {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After") else { return nil }
        if let seconds = Double(raw), seconds.isFinite, seconds >= 0 { return seconds }
        return httpDate(raw).map { max(0, $0.timeIntervalSince(now)) }
    }

    private static func httpDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter.date(from: value)
    }
}
