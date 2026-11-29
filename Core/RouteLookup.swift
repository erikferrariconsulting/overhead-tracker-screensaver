import Foundation
import OSLog

public enum RouteLookupRequest {
    public static func normalizeCallsign(_ callsign: String) -> String {
        callsign
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .uppercased()
    }
}

public struct RouteLookupResponse: Codable, Equatable, Sendable {
    public let callsign: String
    public let dep: String?
    public let arr: String?
    public let originCity: String
    public let destinationCity: String
    public let unknown: Bool
    public struct Coordinate: Codable, Equatable, Sendable {
        public let latitude: Double
        public let longitude: Double
        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude; self.longitude = longitude
        }
        var valid: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }
    }
    public let originCoordinate: Coordinate?
    public let destinationCoordinate: Coordinate?

    /// Reject only clear geographic contradictions, allowing wide routing detours.
    public func conflicts(with flight: Flight) -> Bool {
        guard let origin = originCoordinate, let destination = destinationCoordinate,
              origin.valid, destination.valid, let lat = flight.latitude, let lon = flight.longitude,
              (-90...90).contains(lat), (-180...180).contains(lon) else { return false }
        func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
            Flight.distanceKm(fromLatitude: a.latitude, longitude: a.longitude,
                              toLatitude: b.latitude, longitude: b.longitude)
        }
        let position = Coordinate(latitude: lat, longitude: lon)
        let fromOrigin = distance(origin, position)
        let toDestination = distance(position, destination)
        let routeLength = distance(origin, destination)
        if fromOrigin + toDestination - routeLength > max(1500, routeLength * 0.5) { return true }
        if flight.altitudeFt < 10000 {
            if flight.phase == .takeoff && fromOrigin > 500 { return true }
            if [.landing, .approach].contains(flight.phase) && toDestination > 500 { return true }
        }
        return false
    }

    public init(
        callsign: String,
        dep: String?,
        arr: String?,
        originCity: String,
        destinationCity: String,
        unknown: Bool,
        originCoordinate: Coordinate? = nil,
        destinationCoordinate: Coordinate? = nil
    ) {
        self.callsign = callsign
        self.dep = dep
        self.arr = arr
        self.originCity = originCity
        self.destinationCity = destinationCity
        self.unknown = unknown
        self.originCoordinate = originCoordinate
        self.destinationCoordinate = destinationCoordinate
    }

    private enum CodingKeys: String, CodingKey {
        case callsign
        case dep
        case arr
        case originCity
        case destinationCity
        case unknown
        case originCoordinate, destinationCoordinate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawCallsign = try container.decodeIfPresent(String.self, forKey: .callsign) ?? "UNKNOWN"
        let rawDep = try container.decodeIfPresent(String.self, forKey: .dep)
        let rawArr = try container.decodeIfPresent(String.self, forKey: .arr)
        let rawOriginCity = try container.decodeIfPresent(String.self, forKey: .originCity)
        let rawDestinationCity = try container.decodeIfPresent(String.self, forKey: .destinationCity)

        callsign = rawCallsign.trimmingCharacters(in: .whitespacesAndNewlines)
        dep = Self.trimmed(rawDep)
        arr = Self.trimmed(rawArr)
        originCity = Self.trimmed(rawOriginCity) ?? dep ?? "Unknown"
        destinationCity = Self.trimmed(rawDestinationCity) ?? arr ?? "Unknown"
        unknown = try container.decodeIfPresent(Bool.self, forKey: .unknown) ?? false
        originCoordinate = try container.decodeIfPresent(Coordinate.self, forKey: .originCoordinate)
        destinationCoordinate = try container.decodeIfPresent(Coordinate.self, forKey: .destinationCoordinate)
    }

    private static func trimmed(_ value: String?) -> String? {
        let result = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let result, !result.isEmpty else { return nil }
        return result
    }
}

public protocol RouteLookupFetching: Sendable {
    func fetchRoute(callsign: String) async throws -> RouteLookupResponse?
}

public actor AdsbdbRouteLookupClient: RouteLookupFetching {
    public static let shared = AdsbdbRouteLookupClient()
    private var nextAllowed = Date.distantPast
    private var failures = 0
    private var requestInFlight = false
    private let logger = Logger(subsystem: "com.erikferrari.airabove", category: "routes")
    public static let defaultBaseURL = URL(string: "https://api.adsbdb.com/v0/callsign")!

    private let session: URLSession
    private let baseURL: URL

    public init(
        session: URLSession = {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 8
            configuration.timeoutIntervalForResource = 12
            return URLSession(configuration: configuration)
        }(),
        baseURL: URL = defaultBaseURL
    ) {
        self.session = session
        self.baseURL = baseURL
    }

    public func fetchRoute(callsign: String) async throws -> RouteLookupResponse? {
        let normalizedCallsign = RouteLookupRequest.normalizeCallsign(callsign)
        guard (3...10).contains(normalizedCallsign.count),
              normalizedCallsign.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) }) else { return nil }
        try Task.checkCancellation()
        // Wait for the shared transport slot instead of dropping a queued lookup.
        // Actor reentrancy lets cancellation and completed requests progress.
        while requestInFlight || Date() < nextAllowed {
            let remaining = nextAllowed.timeIntervalSinceNow
            try await Task.sleep(for: .seconds(requestInFlight ? 0.1 : min(max(remaining, 0.01), 1)))
            try Task.checkCancellation()
        }
        nextAllowed = Date().addingTimeInterval(1)
        requestInFlight = true
        defer { requestInFlight = false }

        let url = baseURL.appendingPathComponent(normalizedCallsign)
        var request = URLRequest(url: url)
        request.setValue("AirAbove/1.0 (mailto:support@erikferrari.com)", forHTTPHeaderField: "User-Agent")
        let started = Date()
        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let httpResponse = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }

            logger.debug("Route HTTP \(httpResponse.statusCode) in \(Date().timeIntervalSince(started)) seconds")
            guard (200...299).contains(httpResponse.statusCode) else {
                if httpResponse.statusCode == 404 {
                    failures = 0
                    return nil
                }
                throw FlightFeedError.httpStatus(httpResponse.statusCode,
                                                 retryAfter: AdsbLolClient.retryAfter(httpResponse, now: Date()))
            }

            let route = try AdsbdbRouteResponseDecoder.decode(from: data, callsign: normalizedCallsign)
            failures = 0
            return route
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
            failures = min(6, failures + 1)
            var delay = min(300, 15 * pow(2, Double(failures - 1)))
            if case FlightFeedError.httpStatus(let status, let retryAfter) = error {
                if (400..<500).contains(status), status != 408, status != 429 { delay = 3600 }
                delay = max(delay, retryAfter ?? 0)
            }
            nextAllowed = Date().addingTimeInterval(delay)
            throw error
        }
    }
}

private enum AdsbdbRouteResponseDecoder {
    private struct Airport: Decodable {
        let municipality: String?
        let latitude: Double?
        let longitude: Double?
        var coordinate: RouteLookupResponse.Coordinate? {
            guard let latitude, let longitude else { return nil }
            return .init(latitude: latitude, longitude: longitude)
        }
        let icao_code: String?
        let iata_code: String?
        let name: String?
    }

    private struct FlightRoute: Decodable {
        let origin: Airport?
        let destination: Airport?
    }

    private struct Envelope: Decodable {
        let response: ResponsePayload?

        struct ResponsePayload: Decodable {
            let flightroute: FlightRoute?
            let flightRoute: FlightRoute?
            let route: FlightRoute?
        }
    }

    static func decode(from data: Data, callsign: String) throws -> RouteLookupResponse? {
        let decoder = JSONDecoder()
        let envelope = try decoder.decode(Envelope.self, from: data)
        let route = envelope.response?.flightroute ?? envelope.response?.flightRoute ?? envelope.response?.route
        guard let route else { return nil }

        let originCity = formatAirportLabel(route.origin)
        let destinationCity = formatAirportLabel(route.destination)
        guard !originCity.isEmpty || !destinationCity.isEmpty else {
            return nil
        }

        return RouteLookupResponse(
            callsign: callsign,
            dep: formatAirportCode(route.origin),
            arr: formatAirportCode(route.destination),
            originCity: originCity.isEmpty ? "Unknown" : originCity,
            destinationCity: destinationCity.isEmpty ? "Unknown" : destinationCity,
            unknown: false,
            originCoordinate: route.origin?.coordinate,
            destinationCoordinate: route.destination?.coordinate
        )
    }

    private static func formatAirportLabel(_ airport: Airport?) -> String {
        guard let airport else { return "" }
        return preferredTrimmedValue(
            airport.municipality,
            airport.iata_code,
            airport.icao_code,
            airport.name
        ) ?? ""
    }

    private static func formatAirportCode(_ airport: Airport?) -> String? {
        guard let airport else { return nil }
        return preferredTrimmedValue(
            airport.icao_code,
            airport.iata_code,
            airport.municipality,
            airport.name
        )
    }

    private static func preferredTrimmedValue(_ values: String?...) -> String? {
        for value in values {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let trimmed, !trimmed.isEmpty {
                return trimmed
            }
        }

        return nil
    }
}

public actor RouteHydrationController {
    public static let shared = RouteHydrationController(diskCache: .routes)
    private struct CacheEntry: Codable {
        let value: RouteLookupResponse?
        let storedAt: Date
    }

    private let fetcher: any RouteLookupFetching
    private let hitTTL: TimeInterval = 60 * 5
    private let retentionTTL: TimeInterval = 60 * 60 * 24
    private let now: @Sendable () -> Date
    private var retryAt: [String: Date] = [:]
    private let diskCache: BoundedDiskCache?
    // Only confirmed misses are cached. Transport and rate-limit errors throw.
    // A callsign can acquire route information later, so retry misses after 5 minutes.
    private let missTTL: TimeInterval = 60 * 5
    private var cache: [String: CacheEntry] = [:]
    private struct PendingLookup {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<RouteLookupResponse?, Error>]
    }
    private var inFlight: [String: PendingLookup] = [:]

    public init(fetcher: some RouteLookupFetching = AdsbdbRouteLookupClient.shared, diskCache: BoundedDiskCache? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.fetcher = fetcher
        self.diskCache = diskCache
        self.now = now
    }

    /// Apply resolved routes before publishing a fresh position snapshot. This
    /// never waits for the network or limits restoration to the prefetch window.
    public func restoringCachedRoutes(in flights: [Flight]) -> [Flight] {
        let now = self.now()
        return flights.map { flight in
            guard needsRouteData(flight),
                  let entry = cache[cacheKey(for: flight.callsign)], now.timeIntervalSince(entry.storedAt) < retentionTTL,
                  let route = entry.value, !route.unknown else { return flight }
            if route.conflicts(with: flight) { return flight.withUnverifiedRoute() }
            var restored = merge(flight: flight, with: route)
            restored.routeState = .available
            return restored
        }
    }

    public func hydrate(flights: [Flight], focusIndex: Int, prefetchCount: Int = 4, onUpdate: (@Sendable ([Flight]) async -> Void)? = nil) async -> [Flight] {
        guard !flights.isEmpty else { return flights }

        var hydratedFlights = flights
        for index in selectedIndexes(for: flights, focusIndex: focusIndex, prefetchCount: prefetchCount) {
            guard !Task.isCancelled else { break }
            do {
                if let route = try await lookupRoute(for: flights[index]), !route.unknown {
                    if route.conflicts(with: flights[index]) {
                        hydratedFlights[index] = flights[index].withUnverifiedRoute()
                    } else {
                        hydratedFlights[index] = merge(flight: flights[index], with: route)
                        hydratedFlights[index].routeState = .available
                    }
                } else if needsRouteData(hydratedFlights[index]) {
                    hydratedFlights[index].routeState = .notListed
                }
            } catch {
                guard !Task.isCancelled else { break }
                if needsRouteData(hydratedFlights[index]) { hydratedFlights[index].routeState = .unavailable }
            }
            if let onUpdate { await onUpdate(hydratedFlights) }
        }

        return hydratedFlights
    }

    private func selectedIndexes(for flights: [Flight], focusIndex: Int, prefetchCount: Int) -> [Int] {
        guard !flights.isEmpty, prefetchCount > 0 else { return [] }

        let maxCount = min(prefetchCount, flights.count)
        let startingIndex = max(0, min(focusIndex, flights.count - 1))
        var indexes: [Int] = []

        var offset = 0
        while indexes.count < maxCount && offset < flights.count {
            let candidateIndex = (startingIndex + offset) % flights.count
            offset += 1

            indexes.append(candidateIndex)
        }

        return indexes
    }

    private func needsRouteData(_ flight: Flight) -> Bool {
        !isKnownLabel(flight.originCity) || !isKnownLabel(flight.destinationCity)
    }

    private func isKnownLabel(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.lowercased() != "unknown"
    }

    private func currentUTCDateKey() -> String {
        let calendar = Calendar(identifier: .gregorian)
        var utcCalendar = calendar
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let components = utcCalendar.dateComponents([.year, .month, .day], from: self.now())
        let year = components.year ?? 1970
        let month = String(format: "%02d", components.month ?? 1)
        let day = String(format: "%02d", components.day ?? 1)
        return "\(year)-\(month)-\(day)"
    }

    private func cacheKey(for callsign: String) -> String {
        let normalized = RouteLookupRequest.normalizeCallsign(callsign)
        return "route:v2:\(normalized):\(currentUTCDateKey())"
    }

    private func isFresh(_ entry: CacheEntry, now: Date) -> Bool {
        let ttl = entry.value == nil ? missTTL : hitTTL
        return now.timeIntervalSince(entry.storedAt) <= ttl
    }

    private func lookupRoute(for flight: Flight) async throws -> RouteLookupResponse? {
        let normalizedCallsign = RouteLookupRequest.normalizeCallsign(flight.callsign)
        if normalizedCallsign.isEmpty || normalizedCallsign == "UNKNOWN" {
            return nil
        }

        let key = cacheKey(for: normalizedCallsign)
        let now = self.now()
        if let retry = retryAt[key], retry > now { return cache[key]?.value }
        if let cached = cache[key], isFresh(cached, now: now) {
            return cached.value
        }

        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if inFlight[key] != nil {
                    inFlight[key]?.waiters[waiterID] = continuation
                } else {
                    let requestID = UUID()
                    let task = Task {
                        let result: Result<RouteLookupResponse?, Error>
                        do {
                            if cache[key] == nil, let data = await diskCache?.load(key),
                               let entry = try? JSONDecoder().decode(CacheEntry.self, from: data),
                               let route = entry.value, !route.unknown,
                               isKnownLabel(route.originCity), isKnownLabel(route.destinationCity) {
                                // Disk entries are keyed by UTC date and expire at midnight.
                                // The five-minute TTL only controls in-process revalidation.
                                result = .success(route)
                            } else {
                                let route = try await fetcher.fetchRoute(callsign: normalizedCallsign)
                                try Task.checkCancellation()
                                if let route, !route.unknown, isKnownLabel(route.originCity),
                                   isKnownLabel(route.destinationCity), let diskCache {
                                    var calendar = Calendar(identifier: .gregorian)
                                    calendar.timeZone = .gmt
                                    let expiry = calendar.startOfDay(for: self.now()).addingTimeInterval(86400)
                                    let entry = CacheEntry(value: route, storedAt: self.now())
                                    if let data = try? JSONEncoder().encode(entry) {
                                        await diskCache.store(data, key: key, expiresAt: expiry)
                                    }
                                }
                                result = .success(route)
                            }
                        } catch { result = .failure(error) }
                        completeLookup(key: key, requestID: requestID, result: result)
                    }
                    inFlight[key] = PendingLookup(id: requestID, task: task, waiters: [waiterID: continuation])
                }
            }
        } onCancel: {
            Task { await self.cancelLookup(key: key, waiterID: waiterID) }
        }
    }

    private func cancelLookup(key: String, waiterID: UUID) {
        guard let continuation = inFlight[key]?.waiters.removeValue(forKey: waiterID) else { return }
        continuation.resume(throwing: CancellationError())
        // A card rotation or position refresh cancels the consumer, not the
        // shared lookup. Let it finish and populate the cache even during a gap
        // with no visible consumers; the next consumer can join the same task.
    }

    private func completeLookup(key: String, requestID: UUID, result: Result<RouteLookupResponse?, Error>) {
        guard let pending = inFlight[key], pending.id == requestID else { return }
        inFlight[key] = nil
        var result = result
        // An incomplete refresh cannot replace a previously resolved route.
        if cache[key]?.value != nil, case .success(let route) = result, let route,
           route.unknown || !isKnownLabel(route.originCity) || !isKnownLabel(route.destinationCity) {
            result = .success(nil)
        }
        if case .success(let route) = result, let route, !route.unknown {
            cache[key] = CacheEntry(value: route, storedAt: self.now())
            retryAt[key] = nil
            if cache.count > 512, let oldest = cache.min(by: { $0.value.storedAt < $1.value.storedAt })?.key {
                cache[oldest] = nil
            }
        }
        if case .success(let route) = result, route == nil || route?.unknown == true {
            if cache[key]?.value == nil { cache[key] = CacheEntry(value: nil, storedAt: self.now()) }
            retryAt[key] = self.now().addingTimeInterval(missTTL)
        } else if case .failure = result, cache[key]?.value != nil {
            retryAt[key] = self.now().addingTimeInterval(60)
        }
        // A failed refresh must not discard a valid same-day route, even if the
        // caller supplied a fresh position snapshot with unknown route fields.
        if case .failure = result, let entry = cache[key],
           (0..<retentionTTL).contains(self.now().timeIntervalSince(entry.storedAt)), let route = entry.value {
            result = .success(route)
        }
        retryAt = retryAt.filter { $0.value > self.now() }
        for continuation in pending.waiters.values { continuation.resume(with: result) }
    }

    private func merge(flight: Flight, with route: RouteLookupResponse) -> Flight {
        func preferredLabel(existing: String, routeLabel: String?, code: String?) -> String {
            if let routeLabel, isKnownLabel(routeLabel) {
                return routeLabel
            }
            if let code, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return code
            }
            return existing
        }

        return Flight(
            id: flight.id,
            callsign: flight.callsign,
            airline: flight.airline,
            aircraftType: flight.aircraftType,
            registration: flight.registration,
            originCity: preferredLabel(existing: flight.originCity, routeLabel: route.originCity, code: route.dep),
            destinationCity: preferredLabel(existing: flight.destinationCity, routeLabel: route.destinationCity, code: route.arr),
            originAirportCode: preferredCode(existing: flight.originAirportCode, routeCode: route.dep, routeLabel: route.originCity),
            destinationAirportCode: preferredCode(existing: flight.destinationAirportCode, routeCode: route.arr, routeLabel: route.destinationCity),
            altitudeFt: flight.altitudeFt,
            speedKt: flight.speedKt,
            distanceKm: flight.distanceKm,
            phase: flight.phase,
            squawk: flight.squawk,
            hex: flight.hex,
            category: flight.category,
            latitude: flight.latitude,
            longitude: flight.longitude,
            track: flight.track,
            positionUpdatedAt: flight.positionUpdatedAt
        )
    }

    private func preferredCode(existing: String?, routeCode: String?, routeLabel: String) -> String? {
        if let routeCode, !routeCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return routeCode
        }
        // Do not pair a newly supplied city with the previous destination's code.
        return isKnownLabel(routeLabel) ? nil : existing
    }
}
