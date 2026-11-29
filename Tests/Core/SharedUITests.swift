import XCTest
import AppKit
@testable import AirAboveUI
import AirAboveScreensaverCore

final class SharedUITests: XCTestCase {
    @MainActor func testPreviewAircraftHavePositionsAndStatsAtEverySupportedRange() throws {
        for (latitude, longitude) in [(-33.8, 151.2), (51.5, -0.1), (0.0, 180.0),
                                       (90.0, -180.0), (-90.0, 0.0)] {
            for radius in [1, 20, 100] {
                let flights = FlightFeedClient.previewFlights(latitude: latitude, longitude: longitude, radiusNm: radius)
                XCTAssertEqual(flights.count, 2)
                let model = ScreensaverViewModel()
                model.isPreviewData = true
                model.geofenceRadiusKm = Double(radius) * 1.852
                model.updateStats(with: flights)
                XCTAssertEqual(model.sessionStats.uniqueAircraftHexes.count, 2)
                XCTAssertEqual(model.sessionStats.maxAltitudeFt, 36000)
                for flight in flights {
                    let lat = try XCTUnwrap(flight.latitude)
                    let lon = try XCTUnwrap(flight.longitude)
                    XCTAssertTrue((-90...90).contains(lat))
                    XCTAssertTrue((-180...180).contains(lon))
                    XCTAssertTrue(flight.isInsideGeofence(radiusKm: model.geofenceRadiusKm))
                    XCTAssertEqual(flight.distanceKm, Flight.distanceKm(fromLatitude: latitude,
                        longitude: longitude, toLatitude: lat, longitude: lon), accuracy: 0.000001)
                }
            }
        }
    }

    func testPreviewRejectsInvalidHomeCoordinates() {
        for (latitude, longitude) in [(91.0, 0.0), (0.0, 181.0), (Double.nan, 0.0), (0.0, Double.infinity)] {
            XCTAssertTrue(FlightFeedClient.previewFlights(latitude: latitude, longitude: longitude, radiusNm: 20).isEmpty)
        }
    }

    @MainActor func testConfirmedCommonsMissPersistsWithoutImageBytes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = BoundedDiskCache(name: "photos", maximumBytes: 10000, root: root)
        let first = FlightImageCache(disk: disk)
        await first.store(.missing, for: "commons:test")
        let reopened = FlightImageCache(disk: disk)
        let miss = await reopened.load("commons:test")
        XCTAssertEqual(miss?.notFound, true)
        XCTAssertNil(miss?.image)
        XCTAssertNil(miss?.imageData)
        let bytes = await disk.usageBytes()
        XCTAssertGreaterThan(bytes, 0)
        await reopened.clear()
        let cleared = await reopened.load("commons:test")
        XCTAssertNil(cleared)
    }

    func testCSVParserHandlesQuotedCommasAndEscapedQuotes() {
        XCTAssertEqual(AirportDatabase.parseCSVRow("\"Airport \"\"Name\"\", City\",ABC,,"), ["Airport \"Name\", City", "ABC", "", ""])
    }

    @MainActor func testSharedFrameworkHasIndependentResources() async throws {
        let bundle = Bundle(for: AirlineDatabase.self)
        XCTAssertEqual(bundle.bundleIdentifier, "com.erikferrari.airabove.ui")
        for resource in ["Privacy", "ThirdPartyNotices"] {
            XCTAssertNotNil(bundle.url(forResource: resource, withExtension: "txt"))
        }
        XCTAssertNotNil(bundle.image(forResource: "AirlineQFA"))
        XCTAssertNotNil(bundle.image(forResource: "AirlineTGW"))
        XCTAssertNotNil(bundle.url(forResource: "iata_airlines", withExtension: "csv"))
        XCTAssertNotNil(findSPMBundle(named: "Ip2LocationIataIcao"))
        XCTAssertNotNil(findSPMBundle(named: "AirlineLogos"))
        await ReferenceData.prepare()
        XCTAssertEqual(AirlineDatabase.shared.iataCode(foricao: "TGW"), "TR")
        XCTAssertNotNil(AirportDatabase.shared.airportCoordinates(for: "EGLL"))
    }

    @MainActor func testPreviewStatsCountAircraftAndTrailsDoNotDuplicate() {
        let model = ScreensaverViewModel()
        model.isPreviewData = true
        let flight = Flight(id: "preview", callsign: "QFA1", airline: "Qantas", aircraftType: "A332",
            registration: "VH-ABC", originCity: "Unknown", destinationCity: "Unknown",
            altitudeFt: 36000, speedKt: 480, distanceKm: 2, phase: .cruising, squawk: nil,
            latitude: -33, longitude: 151)
        model.updateStats(with: [flight])
        model.updateTrails(with: [flight])
        model.updateTrails(with: [flight])
        XCTAssertEqual(model.sessionStats.uniqueAircraftHexes.count, 1)
        XCTAssertEqual(model.sessionStats.maxAltitudeFt, 36000)
        XCTAssertEqual(model.flightTrails[flight.id]?.count, 1)
        model.resetFeed()
        XCTAssertFalse(model.canPresentFlights)
        XCTAssertTrue(model.flightTrails.isEmpty)
    }
}
