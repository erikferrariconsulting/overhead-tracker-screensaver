import Foundation
import AirAboveScreensaverCore

/// Thin host adapter. Both hosts use Core's process-wide request budget and cache.
public struct FlightFeedClient: Sendable {
    public static let defaultHomeLatitude = -33.7749
    public static let defaultHomeLongitude = 151.28783
    public static let defaultRadiusNm = 20

    public init() {}

    public func fetchFlights(latitude: Double, longitude: Double, radiusNm: Int) async throws -> FlightFeedSnapshot {
        let query = try FlightQuery(latitude: latitude, longitude: longitude, radiusNm: radiusNm)
        return try await FlightFeedService.shared.fetch(query)
    }
}
