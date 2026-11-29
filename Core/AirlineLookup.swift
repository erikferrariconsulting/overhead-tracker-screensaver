import Foundation

public struct AirlineIdentity: Codable, Equatable, Sendable {
    public let name: String
    public let icao: String
    public let iata: String?

    public static func correction(for code: String) -> Self? {
        code.uppercased() == "TGW" ? Self(name: "Scoot", icao: "TGW", iata: "TR") : nil
    }

    public static func decode(_ data: Data, for code: String) throws -> Self? {
        struct Envelope: Decodable { let response: [AirlineIdentity] }
        let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let corrected = correction(for: normalized) { return corrected }
        let rows = try JSONDecoder().decode(Envelope.self, from: data).response
        guard let row = rows.first(where: { $0.icao.uppercased() == normalized }) else { return nil }
        let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.lowercased() != "unknown", name.count <= 120 else { return nil }
        let iata = row.iata?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let validIata = iata.flatMap { value in
            value.count == 2 && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) } ? value : nil
        }
        return Self(name: name, icao: normalized, iata: validIata)
    }

    public func displayCallsign(_ callsign: String) -> String {
        let callsign = callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let iata, callsign.hasPrefix(icao) else { return callsign }
        return iata + callsign.dropFirst(icao.count)
    }
}

/// Online metadata supplements the immediate bundled fallback. Verified corrections
/// always win, including over previously persisted online responses.
public actor AirlineLookupClient {
    public static let shared = AirlineLookupClient()
    private struct Cached: Codable, Sendable {
        let identity: AirlineIdentity
        let fetchedAt: Date
    }
    private let session: URLSession
    private let disk: BoundedDiskCache
    private let now: @Sendable () -> Date
    private var cache: [String: Cached] = [:]
    private var retryAt: [String: Date] = [:]
    private struct Pending {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<AirlineIdentity?, Never>]
    }
    private var pending: [String: Pending] = [:]
    private var nextRequest = Date.distantPast
    private var cooldown = Date.distantPast
    private let freshAge: TimeInterval = 7 * 86400
    private let maximumAge: TimeInterval = 30 * 86400

    public init(session: URLSession? = nil, disk: BoundedDiskCache? = nil,
                now: @escaping @Sendable () -> Date = { Date() }) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.urlCache = nil
        config.httpCookieStorage = nil
        self.session = session ?? URLSession(configuration: config)
        self.disk = disk ?? BoundedDiskCache(name: "airline-identities-v1", maximumBytes: 1_000_000)
        self.now = now
    }

    public func lookup(icao: String) async -> AirlineIdentity? {
        let code = icao.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 3, code.utf8.allSatisfy({ (65...90).contains($0) }) else { return nil }
        if let corrected = AirlineIdentity.correction(for: code) { return corrected }
        guard !Task.isCancelled else { return nil }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: nil) }
                else if pending[code] != nil { pending[code]?.waiters[waiterID] = continuation }
                else {
                    let requestID = UUID()
                    let task = Task {
                        let result = await resolve(code)
                        finish(code, requestID: requestID, result: result)
                    }
                    pending[code] = Pending(id: requestID, task: task, waiters: [waiterID: continuation])
                }
            }
        } onCancel: {
            Task { await self.cancel(code, waiterID: waiterID) }
        }
    }

    private func cancel(_ code: String, waiterID: UUID) {
        pending[code]?.waiters.removeValue(forKey: waiterID)?.resume(returning: nil)
        if pending[code]?.waiters.isEmpty == true { pending.removeValue(forKey: code)?.task.cancel() }
    }

    private func finish(_ code: String, requestID: UUID, result: AirlineIdentity?) {
        guard let request = pending[code], request.id == requestID else { return }
        pending[code] = nil
        for waiter in request.waiters.values { waiter.resume(returning: result) }
    }

    private func resolve(_ code: String) async -> AirlineIdentity? {
        if cache[code] == nil, let data = await disk.load(code),
           let saved = try? JSONDecoder().decode(Cached.self, from: data), saved.identity.icao == code {
            cache[code] = saved
        }
        if let saved = cache[code], now().timeIntervalSince(saved.fetchedAt) >= maximumAge { cache[code] = nil }
        let fallback = cache[code]?.identity
        if let saved = cache[code], now().timeIntervalSince(saved.fetchedAt) < freshAge { return saved.identity }
        if cooldown > now() || (retryAt[code] ?? .distantPast) > now() { return fallback }
        // Shared pacing across cards and displays. Airliner identities change slowly.
        do {
            while nextRequest > now() {
                try await Task.sleep(for: .milliseconds(200))
            }
            try Task.checkCancellation()
        } catch { return fallback }
        guard cooldown <= now() else { return fallback }
        nextRequest = now().addingTimeInterval(1)
        do {
            var request = URLRequest(url: URL(string: "https://api.adsbdb.com/v0/airline/" + code)!)
            request.setValue("AirAbove/1.0 (mailto:support@erikferrari.com)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if response.statusCode == 429 {
                cooldown = now().addingTimeInterval(max(60, AdsbLolClient.retryAfter(response, now: now()) ?? 60))
            }
            guard response.statusCode == 200, data.count < 100_000,
                  let identity = try AirlineIdentity.decode(data, for: code) else {
                retryAt[code] = now().addingTimeInterval(response.statusCode == 404 ? 3600 : 300)
                return fallback
            }
            let entry = Cached(identity: identity, fetchedAt: now())
            cache[code] = entry
            if let encoded = try? JSONEncoder().encode(entry) {
                await disk.store(encoded, key: code, expiresAt: now().addingTimeInterval(maximumAge))
            }
            if cache.count > 512, let oldest = cache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key { cache[oldest] = nil }
            retryAt = retryAt.filter { $0.value > now() }
            return identity
        } catch {
            guard !Task.isCancelled else { return fallback }
            retryAt[code] = now().addingTimeInterval(300)
            return fallback
        }
    }
}
