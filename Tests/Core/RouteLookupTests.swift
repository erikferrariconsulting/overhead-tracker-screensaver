import Foundation
import XCTest
@testable import AirAboveScreensaverCore

final class RouteLookupTests: XCTestCase {
    func testGeographicValidationRejectsReportedIncorrectRoutesAndCachedCopies() async throws {
        let syd = RouteLookupResponse.Coordinate(latitude: -33.946, longitude: 151.177)
        let hnl = RouteLookupResponse.Coordinate(latitude: 21.321, longitude: -157.924)
        let sfo = RouteLookupResponse.Coordinate(latitude: 37.619, longitude: -122.375)
        let per = RouteLookupResponse.Coordinate(latitude: -31.940, longitude: 115.967)
        let kgi = RouteLookupResponse.Coordinate(latitude: -30.789, longitude: 121.462)
        let bne = RouteLookupResponse.Coordinate(latitude: -27.384, longitude: 153.117)
        func route(_ from: RouteLookupResponse.Coordinate, _ to: RouteLookupResponse.Coordinate) -> RouteLookupResponse {
            RouteLookupResponse(callsign: "ASA852", dep: "TEST", arr: "TEST", originCity: "Origin",
                destinationCity: "Destination", unknown: false, originCoordinate: from, destinationCoordinate: to)
        }
        let flight = Flight(id: "a46ad6", callsign: "ASA852", airline: "Alaska", aircraftType: "A332",
            registration: "N384HA", originCity: "Unknown", destinationCity: "Unknown", altitudeFt: 8675,
            speedKt: 270, distanceKm: 20, phase: .descending, squawk: "7700",
            latitude: -33.63, longitude: 151.12, positionUpdatedAt: Date())
        XCTAssertTrue(route(sfo, hnl).conflicts(with: flight))
        XCTAssertTrue(route(per, kgi).conflicts(with: flight))
        XCTAssertFalse(route(syd, hnl).conflicts(with: flight))
        XCTAssertFalse(route(bne, syd).conflicts(with: flight))
        let controller = RouteHydrationController(fetcher: FixedGeographicRouteFetcher(route: route(sfo, hnl)))
        let first = await controller.hydrate(flights: [flight], focusIndex: 0)
        XCTAssertEqual(first[0].routeState, .unverified)
        XCTAssertEqual(first[0].originCity, "Unknown")
        XCTAssertNil(first[0].originAirportCode)
        XCTAssertTrue(first[0].isEmergency)
        XCTAssertEqual(first[0].positionUpdatedAt, flight.positionUpdatedAt)
        let cached = await controller.restoringCachedRoutes(in: [flight])
        XCTAssertEqual(cached[0].routeState, .unverified)
        let decoded = try JSONDecoder().decode(RouteLookupResponse.self, from: JSONEncoder().encode(route(sfo, hnl)))
        XCTAssertTrue(decoded.conflicts(with: flight))
    }

    func testRouteRevalidationReplacesDestinationButSurvivesFailureAndMiss() async {
        let clock = RouteRefreshClock()
        let fetcher = ChangingRouteFetcher()
        let controller = RouteHydrationController(fetcher: fetcher, now: { clock.now })
        let original = [flight(id: "1", callsign: "QFA75", distanceKm: 4)]
        let first = await controller.hydrate(flights: original, focusIndex: 0)
        XCTAssertEqual(first[0].destinationCity, "Honolulu")
        clock.advance(301)
        let retained = await controller.restoringCachedRoutes(in: original)
        XCTAssertEqual(retained[0].destinationCity, "Honolulu")
        await fetcher.setMode(1)
        let changed = await controller.hydrate(flights: retained, focusIndex: 0)
        XCTAssertEqual(changed[0].destinationCity, "Brisbane")
        XCTAssertEqual(changed[0].destinationAirportCode, "YBBN")
        clock.advance(301)
        await fetcher.setMode(2)
        let failed = await controller.hydrate(flights: changed, focusIndex: 0)
        XCTAssertEqual(failed[0].destinationCity, "Brisbane")
        XCTAssertEqual(failed[0].routeState, .available)
        clock.advance(61)
        await fetcher.setMode(3)
        _ = await controller.hydrate(flights: failed, focusIndex: 0)
        let afterMiss = await controller.restoringCachedRoutes(in: original)
        XCTAssertEqual(afterMiss[0].destinationCity, "Brisbane")
        clock.advance(301)
        await fetcher.setMode(4)
        _ = await controller.hydrate(flights: afterMiss, focusIndex: 0)
        let afterPartial = await controller.restoringCachedRoutes(in: original)
        XCTAssertEqual(afterPartial[0].destinationAirportCode, "YBBN")
        clock.advance(301)
        await fetcher.setMode(5)
        let withoutCode = await controller.hydrate(flights: afterPartial, focusIndex: 0)
        XCTAssertEqual(withoutCode[0].destinationCity, "Brisbane")
        XCTAssertNil(withoutCode[0].destinationAirportCode)
    }

    func testFailedRouteRefreshRestoresRouteIntoFreshUnknownFlight() async {
        let clock = RouteRefreshClock()
        clock.set(Date(timeIntervalSince1970: 1_800_446_400))
        let fetcher = ChangingRouteFetcher()
        let controller = RouteHydrationController(fetcher: fetcher, now: { clock.now })
        let fresh = [flight(id: "1", callsign: "QFA75", distanceKm: 4)]
        _ = await controller.hydrate(flights: fresh, focusIndex: 0)
        clock.advance(301)
        await fetcher.setMode(2)
        let offline = await controller.hydrate(flights: fresh, focusIndex: 0)
        XCTAssertEqual(offline[0].originCity, "Sydney")
        XCTAssertEqual(offline[0].destinationCity, "Honolulu")
        XCTAssertEqual(offline[0].routeState, .available)
    }

    func testRefreshRestoresKnownRoutesBeforeAnyNetworkLookup() async {
        let fetcher = StubRouteFetcher()
        let controller = RouteHydrationController(fetcher: fetcher)
        _ = await controller.hydrate(flights: [flight(id: "75", callsign: "QFA75", distanceKm: 1)], focusIndex: 0)
        // The known route is outside the normal four-card prefetch window.
        let refreshed = (0..<5).map { flight(id: "new\($0)", callsign: "NEW\($0)", distanceKm: 2) }
            + [flight(id: "75", callsign: "QFA75", distanceKm: 4.9)]
        let restored = await controller.restoringCachedRoutes(in: refreshed)
        XCTAssertEqual(restored.last?.originCity, "Sydney")
        XCTAssertEqual(restored.last?.destinationCity, "Melbourne")
        XCTAssertEqual(restored.last?.originAirportCode, "YSSY")
        XCTAssertEqual(restored.last?.routeState, .available)
        XCTAssertEqual(restored.last?.distanceKm, 4.9)
        XCTAssertEqual(restored.first?.routeState, .loading)
        let calls = await fetcher.recordedCalls()
        XCTAssertEqual(calls, ["QFA75"])
        let changedCallsign = await controller.restoringCachedRoutes(in: [flight(id: "75", callsign: "QFA76", distanceKm: 5)])
        XCTAssertEqual(changedCallsign[0].routeState, .loading)
    }

    func testRouteHydrationPreservesPositionExpiry() async {
        let observed = Date().addingTimeInterval(-59)
        let aircraft = Flight(id: "abc123", callsign: "QFA1", airline: "Qantas", aircraftType: "B738",
            registration: "VH-ABC", originCity: "Unknown", destinationCity: "Unknown",
            altitudeFt: 10000, speedKt: 250, distanceKm: 10, phase: .cruising, squawk: nil,
            positionUpdatedAt: observed)
        let result = await RouteHydrationController(fetcher: StubRouteFetcher()).hydrate(flights: [aircraft], focusIndex: 0)
        XCTAssertEqual(result[0].routeState, .available)
        XCTAssertEqual(result[0].positionUpdatedAt, observed)
        XCTAssertFalse(result[0].hasUsablePosition(at: observed.addingTimeInterval(60)))
    }

    func testConfirmedMissHasDistinctStateAndIsCached() async {
        let fetcher = MissingRouteFetcher()
        let controller = RouteHydrationController(fetcher: fetcher)
        let flights = [flight(id: "1", callsign: "MISSING", distanceKm: 1)]
        let first = await controller.hydrate(flights: flights, focusIndex: 0)
        _ = await controller.hydrate(flights: flights, focusIndex: 0)
        XCTAssertEqual(first[0].routeState, .notListed)
        let count = await fetcher.count
        XCTAssertEqual(count, 1)
    }

    func testVisibleRouteIsPublishedBeforePrefetchCompletes() async {
        let recorder = RouteUpdateRecorder()
        let controller = RouteHydrationController(fetcher: StubRouteFetcher())
        let flights = [flight(id: "1", callsign: "QFA1", distanceKm: 1),
                       flight(id: "2", callsign: "QFA2", distanceKm: 2)]
        _ = await controller.hydrate(flights: flights, focusIndex: 1) { update in
            await recorder.append(update)
        }
        let updates = await recorder.updates
        XCTAssertEqual(updates.count, 2)
        XCTAssertEqual(updates.first?[1].routeState, .available)
        XCTAssertEqual(updates.first?[0].routeState, .loading)
    }

    func testOriginAirportLookupUsesRouteCodeInsteadOfCityName() {
        func makeFlight(code: String?, city: String) -> Flight {
            Flight(id: "1", callsign: "QFA1", airline: "Qantas", aircraftType: "B738",
                   registration: "VH-ABC", originCity: city, destinationCity: "Sydney",
                   originAirportCode: code, altitudeFt: 10000, speedKt: 250,
                   distanceKm: 10, phase: .cruising, squawk: nil)
        }
        XCTAssertEqual(makeFlight(code: " ymml ", city: "Melbourne").originAirportLookupKey, "YMML")
        XCTAssertEqual(makeFlight(code: "MEL", city: "Melbourne").originAirportLookupKey, "MEL")
        XCTAssertEqual(makeFlight(code: nil, city: "YMML").originAirportLookupKey, "YMML")
        XCTAssertEqual(makeFlight(code: " ", city: "YMML").originAirportLookupKey, "YMML")
    }

    func testSuccessfulRoutesSurviveControllerRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = BoundedDiskCache(name: "routes", maximumBytes: 10000, root: root)
        let flights = [flight(id: "1", callsign: "QFA1", distanceKm: 1)]
        let original = RouteHydrationController(fetcher: StubRouteFetcher(), diskCache: disk)
        _ = await original.hydrate(flights: flights, focusIndex: 0)
        let offline = MissingRouteFetcher()
        let restarted = RouteHydrationController(fetcher: offline, diskCache: disk)
        let result = await restarted.hydrate(flights: flights, focusIndex: 0)
        let requests = await offline.count
        XCTAssertEqual(result[0].originCity, "Sydney")
        XCTAssertEqual(requests, 0)
    }

    func testPersistedRoutesSurviveFiveMinuteRefreshTTLButExpireAtUTCMidnight() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = RouteRefreshClock()
        // A deterministic UTC noon avoids depending on the wall clock near midnight.
        clock.set(Date(timeIntervalSince1970: 1_800_446_400))
        let disk = BoundedDiskCache(name: "routes", maximumBytes: 10000, root: root, now: { clock.now })
        let flights = [flight(id: "1", callsign: "QFA1", distanceKm: 1)]
        let original = RouteHydrationController(fetcher: StubRouteFetcher(), diskCache: disk, now: { clock.now })
        _ = await original.hydrate(flights: flights, focusIndex: 0)

        clock.advance(6 * 60)
        let missing = MissingRouteFetcher()
        let restarted = RouteHydrationController(fetcher: missing, diskCache: disk, now: { clock.now })
        let restored = await restarted.hydrate(flights: flights, focusIndex: 0)
        XCTAssertEqual(restored[0].originCity, "Sydney")
        XCTAssertEqual(restored[0].routeState, .available)
        let requestsBeforeMidnight = await missing.count
        XCTAssertEqual(requestsBeforeMidnight, 0)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        clock.set(calendar.startOfDay(for: clock.now).addingTimeInterval(86400))
        let nextDay = RouteHydrationController(fetcher: missing, diskCache: disk, now: { clock.now })
        let expired = await nextDay.hydrate(flights: flights, focusIndex: 0)
        XCTAssertEqual(expired[0].originCity, "Unknown")
        let requestsAfterMidnight = await missing.count
        XCTAssertEqual(requestsAfterMidnight, 1)
    }

    func testMissingRoutesAreNotPersisted() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = BoundedDiskCache(name: "routes", maximumBytes: 10000, root: root)
        let flights = [flight(id: "1", callsign: "QFA1", distanceKm: 1)]
        _ = await RouteHydrationController(fetcher: MissingRouteFetcher(), diskCache: disk).hydrate(flights: flights, focusIndex: 0)
        let result = await RouteHydrationController(fetcher: StubRouteFetcher(), diskCache: disk).hydrate(flights: flights, focusIndex: 0)
        XCTAssertEqual(result[0].originCity, "Sydney")
    }

    func test_decodes_known_route() throws {
        let data = """
        {
          "callsign": "QFA1",
          "dep": "YSSY",
          "arr": "YMML",
          "originCity": "Sydney",
          "destinationCity": "Melbourne",
          "unknown": false
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(RouteLookupResponse.self, from: data)

        XCTAssertEqual(decoded.callsign, "QFA1")
        XCTAssertEqual(decoded.dep, "YSSY")
        XCTAssertEqual(decoded.arr, "YMML")
        XCTAssertEqual(decoded.originCity, "Sydney")
        XCTAssertEqual(decoded.destinationCity, "Melbourne")
        XCTAssertFalse(decoded.unknown)
    }

    func test_hydrates_only_the_visible_window_and_uses_cache() async throws {
        let fetcher = StubRouteFetcher()
        let controller = RouteHydrationController(fetcher: fetcher)

        let flights = [
            flight(id: "1", callsign: "QFA1", distanceKm: 1),
            flight(id: "2", callsign: "QFA2", distanceKm: 2),
            flight(id: "3", callsign: "QFA3", distanceKm: 3),
            flight(id: "4", callsign: "QFA4", distanceKm: 4),
            flight(id: "5", callsign: "QFA5", distanceKm: 5)
        ]

        let first = await controller.hydrate(flights: flights, focusIndex: 0, prefetchCount: 4)
        let second = await controller.hydrate(flights: first, focusIndex: 0, prefetchCount: 4)

        let recordedCalls = await fetcher.recordedCalls()
        XCTAssertEqual(recordedCalls, ["QFA1", "QFA2", "QFA3", "QFA4"])
        XCTAssertEqual(first[0].originCity, "Sydney")
        XCTAssertEqual(first[0].destinationCity, "Melbourne")
        XCTAssertEqual(first[4].originCity, "Unknown")
        XCTAssertEqual(second[0].originCity, "Sydney")
        XCTAssertEqual(second[0].routeState, .available)
    }

    func test_dedupes_in_flight_lookups() async throws {
        let fetcher = StubRouteFetcher(delayNanoseconds: 100_000_000)
        let controller = RouteHydrationController(fetcher: fetcher)

        let flights = [
            flight(id: "1", callsign: "QFA1", distanceKm: 1),
            flight(id: "2", callsign: "QFA1", distanceKm: 2)
        ]

        async let first = controller.hydrate(flights: flights, focusIndex: 0, prefetchCount: 2)
        async let second = controller.hydrate(flights: flights, focusIndex: 1, prefetchCount: 2)

        _ = await (first, second)

        let qfa1Count = await fetcher.count(for: "QFA1")
        XCTAssertEqual(qfa1Count, 1)
    }

    func testTransientFailureIsNotCachedAsMissingRoute() async {
        let fetcher = RecoveringRouteFetcher()
        let controller = RouteHydrationController(fetcher: fetcher)
        let flights = [flight(id: "1", callsign: "QFA1", distanceKm: 1)]
        let first = await controller.hydrate(flights: flights, focusIndex: 0)
        XCTAssertEqual(first[0].originCity, "Unknown")
        XCTAssertEqual(first[0].routeState, .unavailable)
        let second = await controller.hydrate(flights: flights, focusIndex: 0)
        XCTAssertEqual(second[0].originCity, "Sydney")
        XCTAssertEqual(second[0].routeState, .available)
        let calls = await fetcher.count
        XCTAssertEqual(calls, 2)
    }

    func testRouteLookupSurvivesGapBetweenCardConsumers() async throws {
        let fetcher = StubRouteFetcher(delayNanoseconds: 150_000_000)
        let controller = RouteHydrationController(fetcher: fetcher)
        let flights = [flight(id: "1", callsign: "QFA1", distanceKm: 1)]
        let first = Task { await controller.hydrate(flights: flights, focusIndex: 0) }
        try await Task.sleep(for: .milliseconds(30))
        first.cancel()
        _ = await first.value
        // A feed refresh or card rotation leaves no consumer until the next render.
        try await Task.sleep(for: .milliseconds(200))
        let restored = await controller.restoringCachedRoutes(in: flights)
        XCTAssertEqual(restored[0].routeState, .available)
        let second = await controller.hydrate(flights: flights, focusIndex: 0)
        XCTAssertEqual(second[0].originCity, "Sydney")
        let calls = await fetcher.count(for: "QFA1")
        XCTAssertEqual(calls, 1)
    }

    func testCancellingOneRouteConsumerDoesNotCancelAnother() async throws {
        let fetcher = StubRouteFetcher(delayNanoseconds: 150_000_000)
        let controller = RouteHydrationController(fetcher: fetcher)
        let flights = [flight(id: "1", callsign: "QFA1", distanceKm: 1)]
        let first = Task { await controller.hydrate(flights: flights, focusIndex: 0) }
        let second = Task { await controller.hydrate(flights: flights, focusIndex: 0) }
        try await Task.sleep(for: .milliseconds(30))
        first.cancel()
        let result = await second.value
        XCTAssertEqual(result[0].originCity, "Sydney")
        let calls = await fetcher.count(for: "QFA1")
        XCTAssertEqual(calls, 1)
    }

    private func flight(id: String, callsign: String, distanceKm: Double) -> Flight {
        Flight(
            id: id,
            callsign: callsign,
            airline: "Qantas",
            aircraftType: "B789",
            registration: "VH-ZNA",
            originCity: "Unknown",
            destinationCity: "Unknown",
            altitudeFt: 35000,
            speedKt: 460,
            distanceKm: distanceKm,
            phase: .cruising,
            squawk: nil
        )
    }
}

private actor StubRouteFetcher: RouteLookupFetching {
    private(set) var calls: [String] = []
    private let delayNanoseconds: UInt64

    init(delayNanoseconds: UInt64 = 0) {
        self.delayNanoseconds = delayNanoseconds
    }

    func fetchRoute(callsign: String) async throws -> RouteLookupResponse? {
        calls.append(callsign)

        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }

        return RouteLookupResponse(
            callsign: callsign,
            dep: "YSSY",
            arr: "YMML",
            originCity: "Sydney",
            destinationCity: "Melbourne",
            unknown: false
        )
    }

    func recordedCalls() -> [String] {
        calls
    }

    func count(for callsign: String) -> Int {
        calls.filter { $0 == callsign }.count
    }
}

private actor RecoveringRouteFetcher: RouteLookupFetching {
    private(set) var count = 0
    func fetchRoute(callsign: String) async throws -> RouteLookupResponse? {
        count += 1
        if count == 1 { throw URLError(.timedOut) }
        return RouteLookupResponse(callsign: callsign, dep: "YSSY", arr: "EGLL",
                                   originCity: "Sydney", destinationCity: "London", unknown: false)
    }
}

private actor MissingRouteFetcher: RouteLookupFetching {
    var count = 0
    func fetchRoute(callsign: String) async throws -> RouteLookupResponse? {
        count += 1
        return nil
    }
}

private actor RouteUpdateRecorder {
    var updates: [[Flight]] = []
    func append(_ flights: [Flight]) { updates.append(flights) }
}

private final class RouteRefreshClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date()
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: Double) { lock.withLock { value.addTimeInterval(seconds) } }
    func set(_ date: Date) { lock.withLock { value = date } }
}

private actor ChangingRouteFetcher: RouteLookupFetching {
    private var mode = 0
    func setMode(_ mode: Int) { self.mode = mode }
    func fetchRoute(callsign: String) async throws -> RouteLookupResponse? {
        if mode == 2 { throw URLError(.timedOut) }
        if mode == 3 { return nil }
        return RouteLookupResponse(callsign: callsign, dep: "YSSY", arr: mode == 5 ? nil : (mode == 0 ? "PHNL" : "YBBN"),
            originCity: "Sydney", destinationCity: mode == 4 ? "Unknown" : (mode == 0 ? "Honolulu" : "Brisbane"), unknown: false)
    }
}

private struct FixedGeographicRouteFetcher: RouteLookupFetching {
    let route: RouteLookupResponse
    func fetchRoute(callsign: String) async throws -> RouteLookupResponse? { route }
}
