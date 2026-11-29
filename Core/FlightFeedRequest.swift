import Foundation

public struct FlightQuery: Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public let radiusNm: Int

    public init(latitude: Double, longitude: Double, radiusNm: Int) throws {
        guard latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude),
              (1...100).contains(radiusNm) else {
            throw FlightFeedError.invalidLocation
        }
        self.latitude = latitude
        self.longitude = longitude
        self.radiusNm = radiusNm
    }
}

public enum FlightFeedRequest {
    public static func request(for query: FlightQuery) -> URLRequest {
        // All input is validated numeric data. Credentials are never needed or attached.
        let url = URL(string: "https://api.adsb.lol/v2/point/\(query.latitude)/\(query.longitude)/\(query.radiusNm)")!
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("AirAbove/1.0 (mailto:support@erikferrari.com)", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }
}
