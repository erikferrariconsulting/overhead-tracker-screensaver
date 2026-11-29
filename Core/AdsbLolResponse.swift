import Foundation
import CoreFoundation

/// Adapter for the provider's readsb-compatible response. Never trust `dst` units
/// or positions from a different query: distance and geofencing are computed here.
public enum AdsbLolResponse {
    public static func decode(_ data: Data, query: FlightQuery, receivedAt: Date, serverDate: Date? = nil, cacheAge: TimeInterval = 0) throws -> FlightFeedSnapshot {
        guard cacheAge.isFinite, cacheAge >= 0 else { throw FlightFeedError.invalidResponse }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let aircraft = root["ac"] as? [Any],
              let timestamp = number(root["now"]), timestamp > 0 else {
            throw FlightFeedError.invalidResponse
        }
        if let message = root["msg"] as? String, message != "No error" {
            throw FlightFeedError.invalidResponse
        }
        // ADSB.lol's v2 `now` is milliseconds since the Unix epoch.
        let providerDate = Date(timeIntervalSince1970: timestamp / 1000)
        // The HTTP Date header and payload share the provider's clock. Preserve
        // response age while translating timestamps onto the local clock.
        let referenceDate = serverDate?.addingTimeInterval(cacheAge) ?? receivedAt
        guard providerDate.timeIntervalSince(referenceDate) <= 30 else { throw FlightFeedError.invalidResponse }
        // Without Date, Age still provides a lower bound. The local/payload
        // difference may already include that cache time, so do not add it twice.
        let responseAge = max(cacheAge, referenceDate.timeIntervalSince(providerDate))
        let generatedAt = receivedAt.addingTimeInterval(-responseAge)
        guard responseAge < FlightFeedSnapshot.maximumAge else {
            throw FlightFeedError.staleResponse
        }
        var flights: [String: (flight: Flight, age: Double)] = [:]
        for case let row as [String: Any] in aircraft {
            guard let hex = text(row["hex"])?.lowercased(), !hex.hasPrefix("~"),
                  hex.count == 6, hex.allSatisfy({ $0.isHexDigit }),
                  let lat = number(row["lat"]), let lon = number(row["lon"]),
                  (-90...90).contains(lat), (-180...180).contains(lon),
                  let seen = number(row["seen_pos"]), seen >= 0,
                  seen + receivedAt.timeIntervalSince(generatedAt) < FlightFeedSnapshot.maximumAge,
                  let altitude = number(row["alt_baro"]), (0...100_000).contains(altitude), altitude > 0 else { continue }
            let category = text(row["category"])?.uppercased()
            guard category?.hasPrefix("C") != true else { continue }
            let distance = Flight.distanceKm(fromLatitude: query.latitude, longitude: query.longitude,
                                             toLatitude: lat, longitude: lon)
            guard distance <= Double(query.radiusNm) * 1.852 else { continue }
            let speed = number(row["gs"]) ?? 0
            guard (0...10_000).contains(speed) else { continue }
            let verticalSpeed = number(row["baro_rate"]) ?? number(row["geom_rate"])
            let phase = phase(altitude: altitude, verticalSpeed: verticalSpeed, distance: distance)
            let heading = number(row["track"]).flatMap { (0..<360).contains($0) ? $0 : nil }
            let flight = Flight(
                id: hex, callsign: text(row["flight"]) ?? hex.uppercased(),
                airline: text(row["ownOp"]) ?? "Unknown", aircraftType: text(row["t"]) ?? "Unknown",
                registration: text(row["r"]) ?? "Unknown", originCity: "Unknown", destinationCity: "Unknown",
                altitudeFt: Int(altitude.rounded()), speedKt: Int(speed.rounded()), distanceKm: distance,
                phase: phase, squawk: text(row["squawk"]), hex: hex, category: category,
                latitude: lat, longitude: lon, track: heading,
                positionUpdatedAt: generatedAt.addingTimeInterval(-seen)
            )
            if let existing = flights[hex], existing.age <= seen { continue }
            flights[hex] = (flight, seen)
        }
        // Feed freshness follows the response; each position has its own expiry.
        return FlightFeedSnapshot(flights: FlightOrderer.closestFirst(flights.values.map(\.flight)),
                                  generatedAt: generatedAt,
                                  isStale: receivedAt.timeIntervalSince(generatedAt) >= FlightFeedSnapshot.refreshInterval)
    }

    private static func number(_ value: Any?) -> Double? {
        guard let value, !(value is NSNull), CFGetTypeID(value as CFTypeRef) != CFBooleanGetTypeID(),
              let number = value as? NSNumber, number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    private static func text(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func phase(altitude: Double, verticalSpeed: Double?, distance: Double) -> FlightPhase {
        if distance < 2 && altitude < 8000 { return .overhead }
        guard let verticalSpeed else { return .unknown }
        if altitude < 3000 {
            if verticalSpeed < -200 { return .landing }
            if verticalSpeed > 200 { return .takeoff }
            if verticalSpeed < -50 { return .approach }
        }
        if verticalSpeed < -100 { return .descending }
        if verticalSpeed > 100 { return .climbing }
        return .cruising
    }
}
