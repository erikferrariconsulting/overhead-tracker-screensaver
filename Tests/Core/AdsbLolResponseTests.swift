import XCTest
import SwiftUI
@testable import AirAboveScreensaverCore

final class AdsbLolResponseTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_789_640_499)
    private var row: [String: Any] {
        ["hex": "ABC123", "flight": " QFA1  ", "r": " VH-ZNA ", "t": "B789",
         "alt_baro": 35000, "gs": 460.5, "lat": 0, "lon": 0.1, "track": 90,
         "seen_pos": 0, "baro_rate": 0, "category": "A5", "squawk": "7700", "dst": 9999]
    }

    private func decode(_ rows: [Any], radius: Int = 20, age: Double = 0) throws -> FlightFeedSnapshot {
        let data = try JSONSerialization.data(withJSONObject: ["ac": rows, "now": now.addingTimeInterval(-age).timeIntervalSince1970 * 1000, "msg": "No error"])
        return try AdsbLolResponse.decode(data, query: FlightQuery(latitude: 0, longitude: 0, radiusNm: radius), receivedAt: now)
    }

    func testLandingAndTakeoffUseDistinctColoursAcrossPresentation() throws {
        var arrival = row
        arrival["hex"] = "7c0001"
        arrival["flight"] = "QFA549"
        arrival["alt_baro"] = 575
        arrival["gs"] = 143
        arrival["baro_rate"] = -640
        arrival["squawk"] = "1200"
        var departure = arrival
        departure["hex"] = "7c0002"
        departure["flight"] = "QFA139"
        departure["baro_rate"] = 1400
        let flights = try decode([arrival, departure]).flights
        let landing = try XCTUnwrap(flights.first { $0.callsign == "QFA549" })
        let takeoff = try XCTUnwrap(flights.first { $0.callsign == "QFA139" })
        XCTAssertEqual(landing.phase, .landing)
        XCTAssertEqual(takeoff.phase, .takeoff)
        XCTAssertEqual(landing.phaseColor, .orange)
        XCTAssertEqual(takeoff.phaseColor, .green)
        XCTAssertNotEqual(landing.phaseColor, takeoff.phaseColor)
        departure["squawk"] = "7700"
        XCTAssertEqual(try XCTUnwrap(decode([departure]).flights.first).phaseColor, .red)
    }

    func testNormalizesProviderFieldsAndComputesDistanceLocally() throws {
        let result = try decode([row])
        let flight = try XCTUnwrap(result.flights.first)
        XCTAssertEqual(flight.id, "abc123")
        XCTAssertEqual(flight.hex, "abc123")
        XCTAssertEqual(flight.callsign, "QFA1")
        XCTAssertEqual(flight.registration, "VH-ZNA")
        XCTAssertEqual(flight.aircraftType, "B789")
        XCTAssertEqual(flight.airline, "Unknown") // readsb `type` and `desc` are not an airline
        XCTAssertEqual(flight.distanceKm, 11.119, accuracy: 0.01)
        XCTAssertEqual(flight.speedKt, 461)
        XCTAssertEqual(flight.phase, .cruising)
        XCTAssertEqual(flight.track, 90)
        XCTAssertTrue(flight.isEmergency)
        XCTAssertEqual(result.generatedAt, now)
        XCTAssertFalse(result.isStale)
    }

    func testRotorcraftCategorySelectsHelicopterWithoutCallsignGuessing() throws {
        for (category, expected) in [("A7", true), (" a7 ", true), ("A1", false), ("A0", false)] {
            var aircraft = row
            aircraft["category"] = category
            let flight = try XCTUnwrap(decode([aircraft]).flights.first)
            XCTAssertEqual(flight.isHelicopter, expected)
        }
        var aircraft = row
        aircraft["category"] = nil
        aircraft["flight"] = "HELI123"
        XCTAssertFalse(try XCTUnwrap(decode([aircraft]).flights.first).isHelicopter)
    }

    func testSelectedRadiusIsRespected() throws {
        var distant = row
        distant["lon"] = 0.5 // ~55.6 km: outside 20 NM, inside 40 NM
        XCTAssertTrue(try decode([distant], radius: 20).flights.isEmpty)
        XCTAssertEqual(try decode([distant], radius: 40).flights.count, 1)
    }

    func testFiltersInvalidGroundNonAircraftAndStaleRecords() throws {
        let invalidFields: [(String, Any)] = [
            ("alt_baro", "ground"), ("alt_baro", NSNull()), ("alt_baro", -20),
            ("hex", "~abc12"), ("hex", "bogus"), ("category", "C1"),
            ("lat", 91), ("lon", -181), ("lat", true), ("seen_pos", 60),
            ("seen_pos", -1), ("seen_pos", NSNull()), ("gs", 1e30)
        ]
        for (key, value) in invalidFields {
            var invalid = row
            invalid[key] = value
            XCTAssertTrue(try decode([invalid]).flights.isEmpty, "Expected rejection for \(key)=\(value)")
        }
    }

    func testDeduplicatesByHexUsingFreshestPositionAndSkipsMalformedRows() throws {
        var old = row
        old["seen_pos"] = 20
        old["alt_baro"] = 10000
        let result = try decode([old, NSNull(), "broken", row])
        XCTAssertEqual(result.flights.count, 1)
        XCTAssertEqual(result.flights[0].altitudeFt, 35000)
    }

    func testMissingOptionalFieldsDoNotLoseAircraft() throws {
        var minimal = row
        for key in ["flight", "r", "t", "gs", "baro_rate", "track", "category", "squawk"] { minimal[key] = nil }
        let flight = try XCTUnwrap(decode([minimal]).flights.first)
        XCTAssertEqual(flight.callsign, "ABC123")
        XCTAssertEqual(flight.phase, .unknown)
        XCTAssertNil(flight.track)
    }

    func testHTTPClockReferenceToleratesLocalSkewWithoutAcceptingStalePositions() throws {
        var aircraft = row
        aircraft["seen_pos"] = 20
        let data = try JSONSerialization.data(withJSONObject: ["ac": [aircraft], "now": now.addingTimeInterval(-10).timeIntervalSince1970 * 1000])
        let query = try FlightQuery(latitude: 0, longitude: 0, radiusNm: 20)
        for offset in [-3600.0, 3600.0] {
            let receivedAt = now.addingTimeInterval(offset)
            let snapshot = try AdsbLolResponse.decode(data, query: query, receivedAt: receivedAt, serverDate: now)
            XCTAssertEqual(snapshot.generatedAt, receivedAt.addingTimeInterval(-10))
            XCTAssertEqual(snapshot.flights.first?.positionUpdatedAt, receivedAt.addingTimeInterval(-30))
            XCTAssertTrue(snapshot.isUsable(at: receivedAt))
        }
        XCTAssertThrowsError(try AdsbLolResponse.decode(data, query: query, receivedAt: now, serverDate: now.addingTimeInterval(60)))
    }

    func testHTTPCacheAgeExpiresIndividualPositionsWithoutDate() throws {
        var aircraft = row
        aircraft["seen_pos"] = 45
        let data = try JSONSerialization.data(withJSONObject: ["ac": [aircraft], "now": now.timeIntervalSince1970 * 1000])
        let query = try FlightQuery(latitude: 0, longitude: 0, radiusNm: 20)
        let fresh = try AdsbLolResponse.decode(data, query: query, receivedAt: now, cacheAge: 10)
        XCTAssertEqual(fresh.flights.first?.positionUpdatedAt, now.addingTimeInterval(-55))
        let expired = try AdsbLolResponse.decode(data, query: query, receivedAt: now, cacheAge: 15)
        XCTAssertTrue(expired.flights.isEmpty, "45-second position plus 15-second cache age is expired")
    }

    func testDecoderRejectsInvalidCacheAge() throws {
        let query = try FlightQuery(latitude: 0, longitude: 0, radiusNm: 20)
        let data = try JSONSerialization.data(withJSONObject: ["ac": [], "now": now.timeIntervalSince1970 * 1000])
        for age in [-1, Double.nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try AdsbLolResponse.decode(data, query: query, receivedAt: now, cacheAge: age)) {
                guard case FlightFeedError.invalidResponse = $0 else {
                    return XCTFail("Unexpected error: \($0)")
                }
            }
        }
    }

    func testEnvelopeMustBeValidAndFresh() throws {
        let query = try FlightQuery(latitude: 0, longitude: 0, radiusNm: 20)
        for json in ["{}", "{\"ac\":[]}", "{\"ac\":null,\"now\":1789640499000}"] {
            XCTAssertThrowsError(try AdsbLolResponse.decode(Data(json.utf8), query: query, receivedAt: now))
        }
        XCTAssertThrowsError(try decode([row], age: 61))
        XCTAssertThrowsError(try decode([row], age: -31))
        XCTAssertTrue(try decode([row], age: 20).isStale)
        XCTAssertTrue(try decode([]).flights.isEmpty)
    }

    func testMixedAgePositionsExpireIndividuallyWithoutStalingFreshFeed() throws {
        var oldPosition = row
        oldPosition["hex"] = "ABC124"
        oldPosition["seen_pos"] = 59
        let snapshot = try decode([row, oldPosition])
        XCTAssertFalse(snapshot.isStale)
        XCTAssertEqual(snapshot.generatedAt, now)
        XCTAssertTrue(snapshot.isUsable(at: now.addingTimeInterval(2)))
        let remaining = snapshot.flights.filter { $0.hasUsablePosition(at: now.addingTimeInterval(2)) }
        XCTAssertEqual(remaining.map(\.id), ["abc123"])
        XCTAssertTrue(snapshot.flights.filter { $0.hasUsablePosition(at: now.addingTimeInterval(60)) }.isEmpty)
    }

    func testPositionExpiryIncludesResponseAge() throws {
        var oldPosition = row
        oldPosition["seen_pos"] = 45
        let snapshot = try decode([oldPosition], age: 10)
        let flight = try XCTUnwrap(snapshot.flights.first)
        XCTAssertEqual(flight.positionUpdatedAt, now.addingTimeInterval(-55))
        XCTAssertTrue(flight.hasUsablePosition(at: now.addingTimeInterval(4)))
        XCTAssertFalse(flight.hasUsablePosition(at: now.addingTimeInterval(5)))
    }

    func testPositionAgeIncludesProviderResponseAge() throws {
        var oldPosition = row
        oldPosition["seen_pos"] = 45
        XCTAssertTrue(try decode([oldPosition], age: 20).flights.isEmpty)
    }
}
