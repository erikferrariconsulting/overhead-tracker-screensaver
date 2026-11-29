import Foundation
import SwiftUI

public struct Flight: Equatable, Sendable {
    public enum RouteState: Equatable, Sendable {
        case loading, unavailable, notListed, available, unverified
        public var message: String {
            switch self {
            case .loading: return "Looking up route…"
            case .unavailable: return "Route temporarily unavailable"
            case .notListed: return "No route listed"
            case .available: return ""
            case .unverified: return "Route unverified"
            }
        }
    }
    public var routeState: RouteState = .loading
    public let id: String
    public let callsign: String
    public let airline: String
    public private(set) var aircraftType: String
    public private(set) var registration: String
    public private(set) var originCity: String
    public private(set) var destinationCity: String
    public private(set) var originAirportCode: String?
    public private(set) var destinationAirportCode: String?
    public let altitudeFt: Int
    public let speedKt: Int
    public let distanceKm: Double
    public let phase: FlightPhase
    public let squawk: String?
    public let hex: String?
    public private(set) var category: String?
    public let latitude: Double?
    public let longitude: Double?
    public let track: Double?
    public let positionUpdatedAt: Date?

    public init(
        id: String,
        callsign: String,
        airline: String,
        aircraftType: String,
        registration: String,
        originCity: String,
        destinationCity: String,
        originAirportCode: String? = nil,
        destinationAirportCode: String? = nil,
        altitudeFt: Int,
        speedKt: Int,
        distanceKm: Double,
        phase: FlightPhase,
        squawk: String?,
        hex: String? = nil,
        category: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        track: Double? = nil,
        positionUpdatedAt: Date? = nil
    ) {
        self.id = id
        self.callsign = callsign
        self.airline = airline
        self.aircraftType = aircraftType
        self.registration = registration
        self.originCity = originCity
        self.destinationCity = destinationCity
        self.originAirportCode = originAirportCode
        self.destinationAirportCode = destinationAirportCode
        self.altitudeFt = altitudeFt
        self.speedKt = speedKt
        self.distanceKm = distanceKm
        self.phase = phase
        self.squawk = squawk
        self.hex = hex
        self.category = category
        self.latitude = latitude
        self.longitude = longitude
        self.track = track
        self.positionUpdatedAt = positionUpdatedAt
    }

    /// Missing reference metadata does not invalidate an aircraft's known identity.
    /// Live telemetry and route information always come from the new observation.
    func retainingAircraftDetails(from previous: Flight) -> Flight {
        guard id == previous.id else { return self }
        if let hex, let oldHex = previous.hex,
           hex.caseInsensitiveCompare(oldHex) != .orderedSame { return self }
        func missing(_ value: String?) -> Bool {
            let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty || value.caseInsensitiveCompare("Unknown") == .orderedSame
        }
        // A corrected registration may indicate an address reassignment.
        if !missing(registration), !missing(previous.registration),
           registration.caseInsensitiveCompare(previous.registration) != .orderedSame { return self }
        var result = self
        if missing(aircraftType) { result.aircraftType = previous.aircraftType }
        if missing(registration) { result.registration = previous.registration }
        if missing(category) { result.category = previous.category }
        return result
    }

    func withUnverifiedRoute() -> Flight {
        var copy = self
        copy.originCity = "Unknown"
        copy.destinationCity = "Unknown"
        copy.originAirportCode = nil
        copy.destinationAirportCode = nil
        copy.routeState = .unverified
        return copy
    }

    public func hasUsablePosition(at date: Date) -> Bool {
        guard let positionUpdatedAt else { return true } // Preview and legacy fixtures.
        return (0..<FlightFeedSnapshot.maximumAge).contains(date.timeIntervalSince(positionUpdatedAt))
    }

    /// ADS-B emitter category A7 identifies rotorcraft, independently of callsign.
    public var isHelicopter: Bool {
        category?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "A7"
            || aircraftType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "A139"
    }

    /// Airport reference data uses codes, whereas originCity is a display label.
    public var originAirportLookupKey: String {
        let code = originAirportCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        return code.isEmpty ? originCity.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() : code
    }

    public var isAustralianAmbulance: Bool {
        let callsign = callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard callsign.hasPrefix("AM"), callsign.count > 2,
              callsign.dropFirst(2).utf8.allSatisfy({ (48...57).contains($0) }),
              let latitude, let longitude else { return false }
        return (-45..<0).contains(latitude) && (110..<155).contains(longitude)
    }

    public var isEmergency: Bool {
        squawk == "7700" || squawk == "7600" || squawk == "7500"
    }

    public var isGroundVehicle: Bool {
        guard let cat = category?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() else {
            return false
        }
        return cat.hasPrefix("C")
    }

    public var isNonAircraft: Bool {
        guard let h = hex?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return h.hasPrefix("~")
    }
}

public extension Flight {
    func isInsideGeofence(radiusKm: Double) -> Bool {
        distanceKm <= radiusKm
    }

    var mapHeadingDegrees: Double {
        guard let track else { return -90 }
        return track - 90
    }

    static func bearingDegrees(
        fromLatitude startLatitude: Double,
        longitude startLongitude: Double,
        toLatitude endLatitude: Double,
        longitude endLongitude: Double
    ) -> Double {
        let startLat = startLatitude * .pi / 180
        let endLat = endLatitude * .pi / 180
        let deltaLon = (endLongitude - startLongitude) * .pi / 180

        let y = sin(deltaLon) * cos(endLat)
        let x = cos(startLat) * sin(endLat) - sin(startLat) * cos(endLat) * cos(deltaLon)
        let bearing = atan2(y, x) * 180 / .pi

        return (bearing + 360).truncatingRemainder(dividingBy: 360)
    }

    static func distanceKm(
        fromLatitude startLatitude: Double,
        longitude startLongitude: Double,
        toLatitude endLatitude: Double,
        longitude endLongitude: Double
    ) -> Double {
        let earthRadiusKm = 6371.0
        let lat1 = startLatitude * .pi / 180
        let lat2 = endLatitude * .pi / 180
        let deltaLat = (endLatitude - startLatitude) * .pi / 180
        let deltaLon = (endLongitude - startLongitude) * .pi / 180

        let a = sin(deltaLat / 2) * sin(deltaLat / 2) +
                cos(lat1) * cos(lat2) *
                sin(deltaLon / 2) * sin(deltaLon / 2)
        let c = 2 * atan2(sqrt(a), sqrt(1 - a))
        return earthRadiusKm * c
    }

    var passengerCapacity: Int {
        let u = aircraftType.uppercased()
        if u.contains("380") || u.contains("388") { return 850 }
        if u.contains("747") || u.contains("744") || u.contains("748") { return 600 }
        if u.contains("777") || u.contains("77W") || u.contains("772") || u.contains("773") { return 400 }
        if u.contains("350") || u.contains("359") || u.contains("35K") { return 380 }
        if u.contains("787") || u.contains("789") || u.contains("788") || u.contains("78X") { return 330 }
        if u.contains("330") || u.contains("332") || u.contains("333") { return 300 }
        if u.contains("737") || u.contains("738") || u.contains("739") || u.contains("73H") || u.contains("320") || u.contains("321") || u.contains("A20N") || u.contains("A21N") { return 180 }
        if u.contains("DH8") || u.contains("AT7") { return 78 }
        if u.contains("E90") || u.contains("E19") { return 100 }
        return 20
    }
}

// Shared by cards and map overlays so phase and emergency colours cannot drift.
extension Flight {
    public var phaseColor: Color {
        if isEmergency { return .red }
        switch phase {
        case .landing: return .orange
        case .takeoff: return .green
        case .approach: return .yellow
        case .descending: return .cyan
        case .climbing: return .green
        case .cruising: return .teal
        case .overhead: return .white
        case .unknown: return .gray
        }
    }
}

extension Flight {
    public static func routeEndpointLabel(city: String, code: String?, airportNameForCode: (String) -> String?) -> String {
        let cleanedCity = city.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedCode = code?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""

        // Route providers supply municipalities. Airport names are only a fallback
        // when the provider supplies an airport code instead of a city.
        let cityIsKnown = !cleanedCity.isEmpty && cleanedCity.caseInsensitiveCompare("Unknown") != .orderedSame
        let cityCodeName = airportNameForCode(cleanedCity)
        if cityIsKnown && cleanedCity.uppercased() != cleanedCode && cityCodeName == nil {
            return cleanedCode.isEmpty ? cleanedCity : "\(cleanedCity) (\(cleanedCode))"
        }

        if let codeName = cityCodeName {
            if !cleanedCode.isEmpty {
                return "\(codeName) (\(cleanedCode))"
            }
            return codeName
        }

        if let airportName = airportNameForCode(cleanedCode) {
            return cleanedCode.isEmpty ? airportName : "\(airportName) (\(cleanedCode))"
        }

        if !cleanedCode.isEmpty { return cleanedCode }
        return cityIsKnown ? cleanedCity : "Unknown"
    }
}
