import Foundation

/// Shared per process by all windows and screensaver displays. A provider-wide
/// budget also limits requests when the user changes the search area repeatedly.
public actor FlightFeedService {
    public static let shared = FlightFeedService()
    private struct Pending {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<FlightFeedSnapshot, Error>]
    }

    private let provider: any FlightFetching
    private let now: @Sendable () -> Date
    private let jitter: @Sendable () -> Double
    private var cache: [FlightQuery: FlightFeedSnapshot] = [:]
    private var pending: [FlightQuery: Pending] = [:]
    private var nextAllowed = Date.distantPast
    private var failures = 0

    public init(provider: any FlightFetching = FallbackFlightClient(),
                now: @escaping @Sendable () -> Date = { Date() },
                jitter: @escaping @Sendable () -> Double = { Double.random(in: 0...0.2) }) {
        self.provider = provider
        self.now = now
        self.jitter = jitter
    }

    public func fetch(_ query: FlightQuery) async throws -> FlightFeedSnapshot {
        try Task.checkCancellation()
        let date = now()
        if let cached = cache[query], cached.isUsable(at: date),
           date.timeIntervalSince(cached.generatedAt) < FlightFeedSnapshot.refreshInterval, failures == 0 {
            return cached
        }
        let waiterID = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if pending[query] != nil {
                    pending[query]?.waiters[waiterID] = continuation
                } else if date < nextAllowed {
                    continuation.resume(with: staleOrError(query, error: FlightFeedError.coolingDown(until: nextAllowed)))
                } else {
                    nextAllowed = date.addingTimeInterval(FlightFeedSnapshot.refreshInterval)
                    let requestID = UUID()
                    let task = Task {
                        let result: Result<FlightFeedSnapshot, Error>
                        do { result = .success(try await provider.fetch(query)) }
                        catch { result = .failure(error) }
                        finish(query, requestID: requestID, result: result)
                    }
                    pending[query] = Pending(id: requestID, task: task, waiters: [waiterID: continuation])
                }
            }
        } onCancel: {
            Task { await self.cancel(query, waiterID: waiterID) }
        }
    }

    private func cancel(_ query: FlightQuery, waiterID: UUID) {
        guard let continuation = pending[query]?.waiters.removeValue(forKey: waiterID) else { return }
        continuation.resume(throwing: CancellationError())
        if pending[query]?.waiters.isEmpty == true {
            pending.removeValue(forKey: query)?.task.cancel()
        }
    }

    private func finish(_ query: FlightQuery, requestID: UUID, result: Result<FlightFeedSnapshot, Error>) {
        guard let request = pending[query], request.id == requestID else { return }
        pending[query] = nil
        let output: Result<FlightFeedSnapshot, Error>
        switch result {
        case .success(let snapshot) where snapshot.isUsable(at: now()):
            failures = 0
            // Carry only stable aircraft details across consecutive usable snapshots.
            // Never resurrect aircraft absent from the new feed or extend position age.
            let previous = cache[query].flatMap { $0.isUsable(at: now()) ? $0 : nil }
            let previousByID = Dictionary((previous?.flights ?? []).map { ($0.id, $0) },
                                          uniquingKeysWith: { first, _ in first })
            let flights = snapshot.flights.map { flight in
                guard let old = previousByID[flight.id], old.hasUsablePosition(at: now()) else { return flight }
                return flight.retainingAircraftDetails(from: old)
            }
            let snapshot = FlightFeedSnapshot(flights: flights, generatedAt: snapshot.generatedAt,
                                              isStale: snapshot.isStale, source: snapshot.source)
            cache[query] = snapshot
            if cache.count > 16, let oldest = cache.min(by: { $0.value.generatedAt < $1.value.generatedAt })?.key {
                cache[oldest] = nil
            }
            output = .success(snapshot)
        case .success:
            output = failed(query, error: FlightFeedError.staleResponse)
        case .failure(let error):
            output = failed(query, error: error)
        }
        for continuation in request.waiters.values { continuation.resume(with: output) }
    }

    private func failed(_ query: FlightQuery, error: Error) -> Result<FlightFeedSnapshot, Error> {
        failures = min(failures + 1, 6)
        var delay = min(300, 15 * pow(2, Double(failures - 1)) * (1 + max(0, min(jitter(), 0.2))))
        if case FlightFeedError.httpStatus(let status, let retryAfter) = error {
            if (400..<500).contains(status), status != 408, status != 429 { delay = 3600 }
            delay = max(delay, retryAfter ?? 0)
        }
        nextAllowed = max(nextAllowed, now().addingTimeInterval(delay))
        return staleOrError(query, error: error)
    }

    private func staleOrError(_ query: FlightQuery, error: Error) -> Result<FlightFeedSnapshot, Error> {
        if let cached = cache[query], cached.isUsable(at: now()) { return .success(cached.stale()) }
        cache[query] = nil
        return .failure(error)
    }
}

/// Tries the secondary only on failure. Each provider retains its own backoff
/// even when the other succeeds, so fallback never bypasses Retry-After.
public actor FallbackFlightClient: FlightFetching {
    private let providers: [any FlightFetching]
    private let now: @Sendable () -> Date
    private var nextAllowed = [Date.distantPast, Date.distantPast]
    private var failures = [0, 0]
    private var busy = false

    public init(primary: any FlightFetching = AdsbLolClient(),
                secondary: any FlightFetching = AdsbLolClient(useAdsbFi: true),
                now: @escaping @Sendable () -> Date = { Date() }) {
        providers = [primary, secondary]
        self.now = now
    }

    public func fetch(_ query: FlightQuery) async throws -> FlightFeedSnapshot {
        try Task.checkCancellation()
        guard !busy else { throw FlightFeedError.coolingDown(until: now().addingTimeInterval(15)) }
        busy = true
        defer { busy = false }
        for index in providers.indices {
            try Task.checkCancellation()
            guard now() >= nextAllowed[index] else { continue }
            nextAllowed[index] = now().addingTimeInterval(15)
            do {
                let snapshot = try await providers[index].fetch(query)
                try Task.checkCancellation()
                guard snapshot.isUsable(at: now()) else { throw FlightFeedError.staleResponse }
                failures[index] = 0
                return snapshot
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw error
                }
                failures[index] = min(6, failures[index] + 1)
                var delay = min(300, 15 * pow(2, Double(failures[index] - 1)))
                if case FlightFeedError.httpStatus(let status, let retryAfter) = error {
                    if (400..<500).contains(status), status != 408, status != 429 { delay = 3600 }
                    delay = max(delay, retryAfter ?? 0)
                }
                nextAllowed[index] = now().addingTimeInterval(delay)
            }
        }
        throw FlightFeedError.coolingDown(until: nextAllowed.min()!)
    }
}
