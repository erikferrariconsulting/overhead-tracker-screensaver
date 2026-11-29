import XCTest
@testable import AirAboveScreensaverCore

final class FlightFeedServiceTests: XCTestCase {
    private let query = try! FlightQuery(latitude: 0, longitude: 0, radiusNm: 20)

    func testCancellingPacedAirlineLookupPreventsRequestAndAllowsRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = FeedTestClock()
        let disk = BoundedDiskCache(name: "airlines", maximumBytes: 10000, root: root, now: { clock.now })
        let session = TestHTTPProtocol.session(status: 404)
        let client = AirlineLookupClient(session: session, disk: disk, now: { clock.now })
        _ = await client.lookup(icao: "QFA")
        TestHTTPProtocol.state.configure(status: 404, body: "{}", headers: [:])
        let waiting = Task { await client.lookup(icao: "THA") }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(TestHTTPProtocol.state.request, "The injected clock must govern pacing")
        waiting.cancel()
        let cancelled = await waiting.value
        XCTAssertNil(cancelled)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertNil(TestHTTPProtocol.state.request, "Cancellation must not issue a request")
        clock.advance(2)
        TestHTTPProtocol.state.configure(status: 200, body: "{\"response\":[{\"name\":\"Thai Airways\",\"icao\":\"THA\",\"iata\":\"TG\"}]}", headers: [:])
        let retried = await client.lookup(icao: "THA")
        XCTAssertEqual(retried?.name, "Thai Airways", "Cancellation must not create a failure cooldown")
    }

    func testCancellingOneAirlineConsumerKeepsSharedLookupAlive() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = FeedTestClock()
        let disk = BoundedDiskCache(name: "airlines", maximumBytes: 10000, root: root, now: { clock.now })
        let session = TestHTTPProtocol.session(status: 404)
        let client = AirlineLookupClient(session: session, disk: disk, now: { clock.now })
        _ = await client.lookup(icao: "QFA")
        TestHTTPProtocol.state.configure(status: 200, body: "{\"response\":[{\"name\":\"Thai Airways\",\"icao\":\"THA\",\"iata\":\"TG\"}]}", headers: [:])
        let first = Task { await client.lookup(icao: "THA") }
        let second = Task { await client.lookup(icao: "THA") }
        try await Task.sleep(for: .milliseconds(50))
        first.cancel()
        _ = await first.value
        XCTAssertNil(TestHTTPProtocol.state.request)
        clock.advance(2)
        let result = await second.value
        XCTAssertEqual(result?.icao, "THA")
    }

    func testOnlineAirlineLookupCachesAcrossRestartAndSurvivesOfflineRefresh() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = FeedTestClock()
        let disk = BoundedDiskCache(name: "airlines", maximumBytes: 10000, root: root, now: { clock.now })
        let body = "{\"response\":[{\"name\":\"Thai Airways\",\"icao\":\"THA\",\"iata\":\"TG\"}]}"
        let session = TestHTTPProtocol.session(status: 200, body: body)
        let client = AirlineLookupClient(session: session, disk: disk, now: { clock.now })
        let first = await client.lookup(icao: " tha ")
        XCTAssertEqual(first?.name, "Thai Airways")
        XCTAssertEqual(first?.displayCallsign("THA475"), "TG475")
        XCTAssertEqual(TestHTTPProtocol.state.request?.url?.path, "/v0/airline/THA")
        TestHTTPProtocol.state.configure(status: 503, body: "{}", headers: [:])
        let cached = await client.lookup(icao: "THA")
        XCTAssertEqual(cached, first)
        XCTAssertNil(TestHTTPProtocol.state.request)
        let restarted = AirlineLookupClient(session: session, disk: disk, now: { clock.now })
        let persisted = await restarted.lookup(icao: "THA")
        XCTAssertEqual(persisted, first)
        XCTAssertNil(TestHTTPProtocol.state.request)
        clock.advance(8 * 86400)
        let offline = await restarted.lookup(icao: "THA")
        XCTAssertEqual(offline, first)
        XCTAssertNotNil(TestHTTPProtocol.state.request)
    }

    func testAirlineCorrectionCannotBeOverwrittenAndUnknownFailuresStayNil() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = BoundedDiskCache(name: "test", maximumBytes: 10000, root: root)
        let session = TestHTTPProtocol.session(status: 404)
        let client = AirlineLookupClient(session: session, disk: disk)
        let scoot = await client.lookup(icao: "TGW")
        XCTAssertEqual(scoot?.name, "Scoot")
        XCTAssertEqual(scoot?.displayCallsign("TGW15"), "TR15")
        XCTAssertNil(TestHTTPProtocol.state.request)
        let missing = await client.lookup(icao: "ZZZ")
        XCTAssertNil(missing)
        let old = Data("{\"response\":[{\"name\":\"Tiger Airways\",\"icao\":\"TGW\",\"iata\":\"TT\"}]}".utf8)
        XCTAssertEqual(try AirlineIdentity.decode(old, for: "TGW")?.name, "Scoot")
        XCTAssertNil(try AirlineIdentity.decode(old, for: "QFA"))
        TestHTTPProtocol.state.configure(status: 200, body: "{}", headers: [:])
        let invalid = await client.lookup(icao: "../QFA")
        XCTAssertNil(invalid)
        XCTAssertNil(TestHTTPProtocol.state.request)
    }

    func testIncompleteRefreshPreservesAircraftIdentityButNotLiveTelemetry() async throws {
        let clock = FeedTestClock()
        let provider = FeedTestProvider(clock: clock)
        let service = FlightFeedService(provider: provider, now: { clock.now })
        func flight(type: String, registration: String, altitude: Int) -> Flight {
            Flight(id: "abc123", callsign: "QLK1515", airline: "Unknown", aircraftType: type,
                   registration: registration, originCity: "Unknown", destinationCity: "Unknown",
                   altitudeFt: altitude, speedKt: 234, distanceKm: 20.7, phase: .climbing,
                   squawk: nil, hex: "abc123", positionUpdatedAt: clock.now)
        }
        await provider.setFlights([flight(type: "B738", registration: "VH-ABC", altitude: 1000)])
        _ = try await service.fetch(query)
        clock.advance(15)
        await provider.setFlights([flight(type: "Unknown", registration: "", altitude: 4550)])
        let refreshed = try await service.fetch(query)
        let aircraft = try XCTUnwrap(refreshed.flights.first)
        XCTAssertEqual(aircraft.aircraftType, "B738")
        XCTAssertEqual(aircraft.registration, "VH-ABC")
        XCTAssertEqual(aircraft.altitudeFt, 4550)
        XCTAssertEqual(aircraft.positionUpdatedAt, clock.now)
        XCTAssertEqual(refreshed.generatedAt, clock.now)
        clock.advance(15)
        await provider.setFlights([flight(type: "A320", registration: "VH-NEW", altitude: 6000)])
        let corrected = try await service.fetch(query)
        XCTAssertEqual(corrected.flights.first?.aircraftType, "A320")
        XCTAssertEqual(corrected.flights.first?.registration, "VH-NEW")
        clock.advance(60)
        await provider.setFlights([flight(type: "Unknown", registration: "Unknown", altitude: 7000)])
        let expired = try await service.fetch(query)
        XCTAssertEqual(expired.flights.first?.aircraftType, "Unknown")
    }

    func testFallbackRespectsPrimaryRetryAfterAndRecovers() async throws {
        let clock = FeedTestClock()
        let primary = FeedTestProvider(clock: clock)
        let secondary = FeedTestProvider(clock: clock)
        await primary.fail(.httpStatus(429, retryAfter: 120))
        let client = FallbackFlightClient(primary: primary, secondary: secondary, now: { clock.now })
        _ = try await client.fetch(query)
        clock.advance(15)
        _ = try await client.fetch(query)
        let primaryCount = await primary.count
        let secondaryCount = await secondary.count
        XCTAssertEqual(primaryCount, 1)
        XCTAssertEqual(secondaryCount, 2)
        clock.advance(105)
        await primary.recover()
        _ = try await client.fetch(query)
        let recoveredCount = await primary.count
        XCTAssertEqual(recoveredCount, 2)
    }

    func testEmptyPrimaryDoesNotTriggerFallback() async throws {
        let clock = FeedTestClock()
        let primary = FeedTestProvider(clock: clock)
        let secondary = FeedTestProvider(clock: clock)
        let client = FallbackFlightClient(primary: primary, secondary: secondary, now: { clock.now })
        let result = try await client.fetch(query)
        XCTAssertTrue(result.flights.isEmpty)
        let count = await secondary.count
        XCTAssertEqual(count, 0)
    }

    func testAdsbFiEndpointAndAttribution() async throws {
        let clock = FeedTestClock()
        let session = TestHTTPProtocol.session(status: 200, body: "{\"ac\":[],\"now\":\(clock.now.timeIntervalSince1970 * 1000),\"msg\":\"No error\"}")
        let client = AdsbLolClient(useAdsbFi: true, session: session, now: { clock.now })
        let result = try await client.fetch(query)
        XCTAssertEqual(TestHTTPProtocol.state.request?.url?.absoluteString, "https://opendata.adsb.fi/api/v3/lat/0.0/lon/0.0/dist/20")
        XCTAssertEqual(result.source, "adsb.fi")
        XCTAssertTrue(result.flights.isEmpty)
    }

    func testRouteRequestsWaitForPacingInsteadOfBeingDropped() async throws {
        let body = "{\"response\":{\"flightroute\":{\"origin\":{\"municipality\":\"Sydney\"},\"destination\":{\"municipality\":\"Brisbane\"}}}}"
        let client = AdsbdbRouteLookupClient(session: TestHTTPProtocol.session(status: 200, body: body))
        _ = try await client.fetchRoute(callsign: "JST824")
        let started = Date()
        let second = try await client.fetchRoute(callsign: "QFA1")
        XCTAssertEqual(second?.destinationCity, "Brisbane")
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.8)
    }

    func testRouteCooldownWaitCanBeCancelled() async throws {
        let client = AdsbdbRouteLookupClient(session: TestHTTPProtocol.session(status: 429, headers: ["Retry-After": "120"]))
        do { _ = try await client.fetchRoute(callsign: "JST824"); XCTFail() } catch { }
        let waiting = Task { try await client.fetchRoute(callsign: "QFA1") }
        try await Task.sleep(for: .milliseconds(30))
        waiting.cancel()
        do { _ = try await waiting.value; XCTFail() } catch is CancellationError { } catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(TestHTTPProtocol.state.request?.url?.lastPathComponent, "JST824")
    }

    func testCachesSuccessAndCoalescesConcurrentRequests() async throws {
        let clock = FeedTestClock()
        let provider = FeedTestProvider(clock: clock, delay: .milliseconds(50))
        let service = FlightFeedService(provider: provider, now: { clock.now }, jitter: { 0 })
        let query = self.query
        async let first = service.fetch(query)
        async let second = service.fetch(query)
        _ = try await (first, second)
        _ = try await service.fetch(query)
        let count = await provider.count
        XCTAssertEqual(count, 1)
    }

    func testFailureReturnsStaleCacheThenExpiresWithoutRefreshingTimestamp() async throws {
        let clock = FeedTestClock()
        let provider = FeedTestProvider(clock: clock)
        let service = FlightFeedService(provider: provider, now: { clock.now }, jitter: { 0 })
        let original = try await service.fetch(query)
        clock.advance(15)
        await provider.fail(.httpStatus(503, retryAfter: 120))
        let stale = try await service.fetch(query)
        XCTAssertTrue(stale.isStale)
        XCTAssertEqual(stale.generatedAt, original.generatedAt)
        clock.advance(44)
        let stillStale = try await service.fetch(query)
        XCTAssertTrue(stillStale.isStale)
        clock.advance(1)
        do { _ = try await service.fetch(query); XCTFail("Expired cache must not appear live") }
        catch { }
        let count = await provider.count
        XCTAssertEqual(count, 2)
    }

    func testRetryAfterIsProviderWideAndRecoveryResetsBackoff() async throws {
        let clock = FeedTestClock()
        let provider = FeedTestProvider(clock: clock)
        await provider.fail(.httpStatus(429, retryAfter: 120))
        let service = FlightFeedService(provider: provider, now: { clock.now }, jitter: { 0 })
        do { _ = try await service.fetch(query); XCTFail() } catch { }
        clock.advance(119)
        let otherQuery = try FlightQuery(latitude: 10, longitude: 0, radiusNm: 20)
        do { _ = try await service.fetch(otherQuery); XCTFail() } catch { }
        var count = await provider.count
        XCTAssertEqual(count, 1)
        clock.advance(1)
        await provider.recover()
        let snapshot = try await service.fetch(query)
        XCTAssertFalse(snapshot.isStale)
        clock.advance(15)
        _ = try await service.fetch(query)
        count = await provider.count
        XCTAssertEqual(count, 3)
    }

    func testNeverReturnsCacheFromAnotherLocation() async throws {
        let clock = FeedTestClock()
        let provider = FeedTestProvider(clock: clock)
        let service = FlightFeedService(provider: provider, now: { clock.now })
        _ = try await service.fetch(query)
        let changed = try FlightQuery(latitude: 1, longitude: 1, radiusNm: 40)
        do { _ = try await service.fetch(changed); XCTFail("Other area must wait for its own result") }
        catch { }
    }

    func testCancellingLastConsumerCancelsTransport() async throws {
        let clock = FeedTestClock()
        let provider = FeedTestProvider(clock: clock, delay: .seconds(10))
        let service = FlightFeedService(provider: provider, now: { clock.now })
        let query = self.query
        let request = Task { try await service.fetch(query) }
        for _ in 0..<100 {
            if await provider.count == 1 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        request.cancel()
        do { _ = try await request.value; XCTFail("Cancellation must propagate") }
        catch is CancellationError { }
        for _ in 0..<100 {
            if await provider.cancelled { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        let cancelled = await provider.cancelled
        XCTAssertTrue(cancelled)
    }

    func testCancellingOneConsumerKeepsOtherConsumerAlive() async throws {
        let clock = FeedTestClock()
        let provider = FeedTestProvider(clock: clock, delay: .milliseconds(150))
        let service = FlightFeedService(provider: provider, now: { clock.now })
        let query = self.query
        let first = Task { try await service.fetch(query) }
        let second = Task { try await service.fetch(query) }
        try await Task.sleep(for: .milliseconds(30))
        first.cancel()
        _ = try await second.value
        let count = await provider.count
        let cancelled = await provider.cancelled
        XCTAssertEqual(count, 1)
        XCTAssertFalse(cancelled)
    }

    func testHTTPClientDecodesDirectResponseAndPropagatesRateLimit() async throws {
        let session = TestHTTPProtocol.session(status: 200, body: "{\"ac\":[],\"now\":1789640499000}")
        let client = AdsbLolClient(session: session, now: { Date(timeIntervalSince1970: 1_789_640_499) })
        let snapshot = try await client.fetch(query)
        XCTAssertTrue(snapshot.flights.isEmpty)
        XCTAssertEqual(TestHTTPProtocol.state.request?.url?.host, "api.adsb.lol")
        XCTAssertNil(TestHTTPProtocol.state.request?.value(forHTTPHeaderField: "Authorization"))

        let limited = AdsbLolClient(session: TestHTTPProtocol.session(status: 429, headers: ["Retry-After": "90"]))
        do { _ = try await limited.fetch(query); XCTFail() }
        catch FlightFeedError.httpStatus(let code, let retryAfter) {
            XCTAssertEqual(code, 429)
            XCTAssertEqual(retryAfter, 90)
        }
    }

    func testHTTPDateCorrectsClockSkewAndAgeStillRejectsStaleResponses() async throws {
        let providerTime = Date(timeIntervalSince1970: 1_789_640_499)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .gmt
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        let session = TestHTTPProtocol.session(status: 200, body: "{\"ac\":[],\"now\":1789640499000}", headers: ["Date": format.string(from: providerTime)])
        let client = AdsbLolClient(session: session, now: { providerTime.addingTimeInterval(3600) })
        let result = try await client.fetch(query)
        XCTAssertEqual(result.generatedAt, providerTime.addingTimeInterval(3600))
        TestHTTPProtocol.state.configure(status: 200, body: "{\"ac\":[],\"now\":1789640499000}", headers: ["Date": format.string(from: providerTime), "Age": "61"])
        do { _ = try await client.fetch(query); XCTFail("CDN age must remain part of response freshness") }
        catch FlightFeedError.staleResponse {}
    }

    func testHTTPAgeStillExpiresCachedResponsesWithoutAValidDateHeader() async throws {
        let receivedAt = Date(timeIntervalSince1970: 1_789_640_499)
        let body = "{\"ac\":[],\"now\":1789640499000}"
        for date in [nil, "not an HTTP date"] as [String?] {
            var headers = ["Age": "60"]
            if let date { headers["Date"] = date }
            let session = TestHTTPProtocol.session(status: 200, body: body, headers: headers)
            let client = AdsbLolClient(session: session, now: { receivedAt })
            do {
                _ = try await client.fetch(query)
                XCTFail("A missing Date must not erase the cache's 60-second age")
            } catch FlightFeedError.staleResponse {}
        }
    }

    func testHTTPAgeWithoutDateIsAMinimumRatherThanAddedTwice() async throws {
        let receivedAt = Date(timeIntervalSince1970: 1_789_640_499)
        for payloadAge in [0.0, 20.0, 40.0] {
            let body = "{\"ac\":[],\"now\":\((receivedAt.timeIntervalSince1970 - payloadAge) * 1000)}"
            let session = TestHTTPProtocol.session(status: 200, body: body, headers: ["Age": "20"])
            let client = AdsbLolClient(session: session, now: { receivedAt })
            let snapshot = try await client.fetch(query)
            XCTAssertEqual(snapshot.generatedAt, receivedAt.addingTimeInterval(-max(payloadAge, 20)))
            XCTAssertTrue(snapshot.isStale)
        }
    }

    func testHTTPDateAndCacheAgeIncludePayloadGenerationDelay() async throws {
        let receivedAt = Date(timeIntervalSince1970: 1_789_640_499)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .gmt
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        let headers = ["Date": format.string(from: receivedAt), "Age": "20"]
        let body = "{\"ac\":[],\"now\":\((receivedAt.timeIntervalSince1970 - 10) * 1000)}"
        let session = TestHTTPProtocol.session(status: 200, body: body, headers: headers)
        for skew in [-3600.0, 3600.0] {
            let localTime = receivedAt.addingTimeInterval(skew)
            let client = AdsbLolClient(session: session, now: { localTime })
            let snapshot = try await client.fetch(query)
            XCTAssertEqual(snapshot.generatedAt, localTime.addingTimeInterval(-30))
        }
    }

    func testInvalidHTTPCacheAgesAreRejected() async throws {
        for age in ["-1", "NaN", "Inf", "garbage"] {
            let session = TestHTTPProtocol.session(status: 200,
                body: "{\"ac\":[],\"now\":1789640499000}", headers: ["Age": age])
            let client = AdsbLolClient(session: session, now: { Date(timeIntervalSince1970: 1_789_640_499) })
            do { _ = try await client.fetch(query); XCTFail("Invalid Age: \(age)") }
            catch FlightFeedError.invalidResponse {}
        }
    }

    func testHTTPClientRejectsMalformedSuccessInsteadOfNoFlights() async throws {
        let client = AdsbLolClient(session: TestHTTPProtocol.session(status: 200, body: "{}"))
        do { _ = try await client.fetch(query); XCTFail() }
        catch FlightFeedError.invalidResponse { }
    }

    func testDirectRoutesDecodeWithoutWorkerOrCredentials() async throws {
        let body = """
        {"response":{"flightroute":{"origin":{"municipality":"Sydney","icao_code":"YSSY"},"destination":{"municipality":"London","icao_code":"EGLL"}}}}
        """
        let client = AdsbdbRouteLookupClient(session: TestHTTPProtocol.session(status: 200, body: body))
        let route = try await client.fetchRoute(callsign: " qfa 1 ")
        XCTAssertEqual(route?.originCity, "Sydney")
        XCTAssertEqual(route?.arr, "EGLL")
        XCTAssertEqual(TestHTTPProtocol.state.request?.url?.absoluteString, "https://api.adsbdb.com/v0/callsign/QFA1")
        XCTAssertNil(TestHTTPProtocol.state.request?.value(forHTTPHeaderField: "Authorization"))
    }

    func testRouteRateLimitCreatesCooldownButNotMissingRoute() async throws {
        let client = AdsbdbRouteLookupClient(session: TestHTTPProtocol.session(status: 429, headers: ["Retry-After": "90"]))
        do { _ = try await client.fetchRoute(callsign: "QFA1"); XCTFail() }
        catch FlightFeedError.httpStatus(let code, _) { XCTAssertEqual(code, 429) }
        let waiting = Task { try await client.fetchRoute(callsign: "QFA2") }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(TestHTTPProtocol.state.request?.url?.lastPathComponent, "QFA1")
        waiting.cancel()
        do { _ = try await waiting.value; XCTFail() } catch is CancellationError { }
    }

    func testRetryAfterAcceptsSecondsAndHTTPDate() throws {
        let url = URL(string: "https://api.adsb.lol")!
        let date = Date(timeIntervalSince1970: 0)
        for (header, expected) in [("90", 90.0), ("Thu, 01 Jan 1970 00:02:00 GMT", 120.0)] {
            let response = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": header])!
            XCTAssertEqual(AdsbLolClient.retryAfter(response, now: date), expected)
        }
    }
}

private final class FeedTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_789_640_499)
    var now: Date { lock.lock(); defer { lock.unlock() }; return value }
    func advance(_ seconds: Double) { lock.lock(); defer { lock.unlock() }; value.addTimeInterval(seconds) }
}

private actor FeedTestProvider: FlightFetching {
    let clock: FeedTestClock
    let delay: Duration
    var error: FlightFeedError?
    private(set) var count = 0
    private(set) var cancelled = false
    init(clock: FeedTestClock, delay: Duration = .zero) { self.clock = clock; self.delay = delay }
    func fail(_ error: FlightFeedError) { self.error = error }
    func recover() { error = nil }
    private var flights: [Flight] = []
    func setFlights(_ flights: [Flight]) { self.flights = flights }
    func fetch(_ query: FlightQuery) async throws -> FlightFeedSnapshot {
        count += 1
        do { try await Task.sleep(for: delay) }
        catch { cancelled = true; throw error }
        if let error { throw error }
        return FlightFeedSnapshot(flights: flights, generatedAt: clock.now)
    }
}

// Each test creates a new ephemeral URLSession; the suite is non-parallel.
private final class TestHTTPProtocol: URLProtocol {
    static let state = HTTPTestState()
    static func session(status: Int, body: String = "{}", headers: [String: String] = [:]) -> URLSession {
        state.configure(status: status, body: body, headers: headers)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TestHTTPProtocol.self]
        return URLSession(configuration: configuration)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, body, headers) = Self.state.record(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class HTTPTestState: @unchecked Sendable {
    private let lock = NSLock()
    private var lastRequest: URLRequest?
    private var status = 200
    private var body = "{}"
    private var headers: [String: String] = [:]
    var request: URLRequest? { lock.lock(); defer { lock.unlock() }; return lastRequest }
    func configure(status: Int, body: String, headers: [String: String]) {
        lock.lock(); defer { lock.unlock() }
        self.status = status; self.body = body; self.headers = headers; lastRequest = nil
    }
    func record(_ request: URLRequest) -> (Int, String, [String: String]) {
        lock.lock(); defer { lock.unlock() }
        lastRequest = request
        return (status, body, headers)
    }
}
