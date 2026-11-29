import Foundation

public struct FlightFeedSnapshot: Sendable {
    public static let refreshInterval: TimeInterval = 15
    public static let maximumAge: TimeInterval = 60
    public let flights: [Flight]
    public let generatedAt: Date
    public let isStale: Bool
    public let source: String

    public init(flights: [Flight], generatedAt: Date, isStale: Bool = false, source: String = "ADSB.lol") {
        self.flights = flights
        self.generatedAt = generatedAt
        self.isStale = isStale
        self.source = source
    }

    public func isUsable(at date: Date) -> Bool {
        (0..<Self.maximumAge).contains(date.timeIntervalSince(generatedAt))
    }

    func stale() -> Self {
        Self(flights: flights, generatedAt: generatedAt, isStale: true, source: source)
    }
}

public enum FlightFeedError: Error, LocalizedError, Sendable {
    case invalidLocation
    case invalidResponse
    case staleResponse
    case httpStatus(Int, retryAfter: TimeInterval?)
    case coolingDown(until: Date)

    public var errorDescription: String? {
        switch self {
        case .invalidLocation: return "Choose a valid location and radar range."
        case .invalidResponse: return "The flight provider returned an unreadable response."
        case .staleResponse: return "Current aircraft positions are unavailable. Retrying automatically."
        case .httpStatus(401, _), .httpStatus(403, _): return "The flight provider is refusing access."
        case .httpStatus(429, _), .coolingDown: return "Waiting before contacting the flight provider again."
        case .httpStatus: return "The flight provider is temporarily unavailable."
        }
    }
}
