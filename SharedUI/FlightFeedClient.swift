import Foundation
import AirAboveScreensaverCore

/// Thin host adapter. Both hosts use Core's process-wide request budget and cache.
public struct FlightFeedClient: Sendable {
    public static let defaultHomeLatitude = -33.7749
    public static let defaultHomeLongitude = 151.28783
    public static let defaultRadiusNm = 20

    public init() {}

    /// Preview samples belong inside the selected range and have map coordinates.
    /// This never requests GPS or live positions.
    public static func previewFlights(latitude: Double, longitude: Double, radiusNm: Int) -> [Flight] {
        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return [] }
        let radiusKm = Double(min(100, max(1, radiusNm))) * 1.852
        func position(fraction: Double, west: Bool) -> (latitude: Double, longitude: Double, distance: Double) {
            let offset = radiusKm * fraction / 111.2
            // Move toward the equator to remain valid even at either pole.
            let sampleLatitude = latitude + (latitude >= 0 ? -offset : offset)
            let sampleLongitude = (longitude + (west ? -offset : offset) + 540)
                .truncatingRemainder(dividingBy: 360) - 180
            let distance = Flight.distanceKm(fromLatitude: latitude, longitude: longitude,
                toLatitude: sampleLatitude, longitude: sampleLongitude)
            return (sampleLatitude, sampleLongitude, distance)
        }
        let first = position(fraction: 0.2, west: false)
        let second = position(fraction: 0.4, west: true)
        return [
            Flight(id: "preview-1", callsign: "QFA1", airline: "Qantas", aircraftType: "A332",
                registration: "VH-EBL", originCity: "Sydney", destinationCity: "Perth",
                altitudeFt: 36000, speedKt: 480, distanceKm: first.distance, phase: .cruising, squawk: nil,
                latitude: first.latitude, longitude: first.longitude, track: 90),
            Flight(id: "preview-2", callsign: "JQ42", airline: "Jetstar", aircraftType: "A320",
                registration: "VH-VQF", originCity: "Melbourne", destinationCity: "Gold Coast",
                altitudeFt: 12400, speedKt: 305, distanceKm: second.distance, phase: .descending, squawk: nil,
                latitude: second.latitude, longitude: second.longitude, track: 270)
        ]
    }

    public func fetchFlights(latitude: Double, longitude: Double, radiusNm: Int) async throws -> FlightFeedSnapshot {
        let query = try FlightQuery(latitude: latitude, longitude: longitude, radiusNm: radiusNm)
        return try await FlightFeedService.shared.fetch(query)
    }
}
