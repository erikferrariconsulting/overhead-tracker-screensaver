import XCTest
@testable import AirAboveScreensaverCore

final class FlightPresentationTests: XCTestCase {
    func testAmbulanceClassificationUsesAircraftCoordinatesAndASCIICallsign() {
        func flight(_ callsign: String, _ latitude: Double?, _ longitude: Double?) -> Flight {
            Flight(id: "1", callsign: callsign, airline: "Unknown", aircraftType: "A139",
                registration: "VH-ABC", originCity: "Unknown", destinationCity: "Unknown",
                altitudeFt: 1000, speedKt: 100, distanceKm: 1, phase: .cruising, squawk: nil,
                latitude: latitude, longitude: longitude)
        }
        XCTAssertTrue(flight(" am123 ", -33.8, 151.2).isAustralianAmbulance)
        XCTAssertFalse(flight("AM123", 51.5, -0.1).isAustralianAmbulance)
        XCTAssertFalse(flight("AM123", nil, nil).isAustralianAmbulance)
        XCTAssertFalse(flight("AM", -33.8, 151.2).isAustralianAmbulance)
        XCTAssertFalse(flight("AM12A", -33.8, 151.2).isAustralianAmbulance)
        XCTAssertFalse(flight("AM１２", -33.8, 151.2).isAustralianAmbulance)
        for (latitude, longitude) in [(40.7, -74.0), (35.7, 139.7), (-33.4, -70.7),
                                       (-41.3, 174.8), (Double.nan, 151.2), (-33.8, Double.infinity)] {
            XCTAssertFalse(flight("AM123", latitude, longitude).isAustralianAmbulance)
        }
    }

    func testMapProjectionMatchesCenteredAspectFillDuringResize() {
        let source = CGSize(width: 1000, height: 500)
        let viewport = CGSize(width: 500, height: 500)
        XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 500, y: 250), snapshotSize: source, viewport: viewport), CGPoint(x: 250, y: 250))
        XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 250, y: 500), snapshotSize: source, viewport: viewport), .zero)
        XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 750, y: 0), snapshotSize: source, viewport: viewport), CGPoint(x: 500, y: 500))
        XCTAssertEqual(MapSnapshotProjection.project(.zero, snapshotSize: .zero, viewport: viewport), .zero)
    }

    func testMapProjectionRejectsInvalidGeometry() {
        let valid = CGSize(width: 500, height: 500)
        for size in [CGSize.zero, CGSize(width: 0, height: 500),
                     CGSize(width: -1, height: 500), CGSize(width: CGFloat.infinity, height: 500),
                     CGSize(width: 500, height: CGFloat.nan)] {
            XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 250, y: 250), snapshotSize: size, viewport: valid), .zero)
            XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 250, y: 250), snapshotSize: valid, viewport: size), .zero)
        }
    }

    func testMapProjectionTracksPortraitAndLandscapeCropping() {
        let source = CGSize(width: 500, height: 500)
        let landscape = CGSize(width: 1000, height: 250)
        XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 250, y: 250), snapshotSize: source, viewport: landscape), CGPoint(x: 500, y: 125))
        XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 0, y: 312.5), snapshotSize: source, viewport: landscape), .zero)
        XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 500, y: 187.5), snapshotSize: source, viewport: landscape), CGPoint(x: 1000, y: 250))
        let portrait = CGSize(width: 250, height: 1000)
        XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 250, y: 250), snapshotSize: source, viewport: portrait), CGPoint(x: 125, y: 500))
        XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 187.5, y: 500), snapshotSize: source, viewport: portrait), .zero)
        XCTAssertEqual(MapSnapshotProjection.project(CGPoint(x: 312.5, y: 0), snapshotSize: source, viewport: portrait), CGPoint(x: 250, y: 1000))
    }

    func testRouteLabelsPreserveCityInsteadOfReplacingItWithAirportName() {
        let airports = ["VTBS": "Suvarnabhumi", "BKK": "Suvarnabhumi", "YSSY": "Sydney"]
        func label(_ city: String, _ code: String?) -> String {
            Flight.routeEndpointLabel(city: city, code: code, airportNameForCode: { airports[$0] })
        }
        XCTAssertEqual(label("Bangkok", "VTBS"), "Bangkok (VTBS)")
        XCTAssertEqual(label(" Sydney ", " yssy "), "Sydney (YSSY)")
        XCTAssertEqual(label("Bangkok", nil), "Bangkok")
        XCTAssertEqual(label("BKK", "VTBS"), "Suvarnabhumi (VTBS)")
        XCTAssertEqual(label("Unknown", "VTBS"), "Suvarnabhumi (VTBS)")
        XCTAssertEqual(label("", "ZZZZ"), "ZZZZ")
        XCTAssertEqual(label("", nil), "Unknown")
    }

    func testRetentionUsesLatestEmergencySquawkIncludingClearingIt() {
        func observation(_ squawk: String?) -> Flight {
            Flight(id: "abc123", callsign: "QFA75", airline: "Qantas", aircraftType: "B789",
                   registration: "VH-ZNI", originCity: "Sydney", destinationCity: "Honolulu",
                   altitudeFt: 5000, speedKt: 250, distanceKm: 5, phase: .climbing, squawk: squawk)
        }
        for squawk in ["7500", "7600", "7700"] {
            let emergency = observation(squawk).retainingAircraftDetails(from: observation("1200"))
            XCTAssertEqual(emergency.squawk, squawk)
            XCTAssertTrue(emergency.isEmergency)
            let cleared = observation("1200").retainingAircraftDetails(from: emergency)
            XCTAssertFalse(cleared.isEmergency)
            XCTAssertEqual(cleared.squawk, "1200")
        }
    }

    func testAircraftDetailsAreNeverBorrowedFromAnotherIdentity() {
        func flight(id: String, registration: String, type: String, category: String? = nil) -> Flight {
            Flight(id: id, callsign: "QLK1515", airline: "Unknown", aircraftType: type,
                   registration: registration, originCity: "Unknown", destinationCity: "Unknown",
                   altitudeFt: 4550, speedKt: 234, distanceKm: 20, phase: .climbing,
                   squawk: nil, hex: id, category: category)
        }
        let known = flight(id: "abc123", registration: "VH-ABC", type: "B738", category: "A3")
        let other = flight(id: "def456", registration: "Unknown", type: "Unknown")
        XCTAssertEqual(other.retainingAircraftDetails(from: known), other)
        let reassigned = flight(id: "abc123", registration: "VH-NEW", type: "Unknown")
        XCTAssertEqual(reassigned.retainingAircraftDetails(from: known), reassigned)
        let incomplete = flight(id: "abc123", registration: " unknown ", type: "")
        let merged = incomplete.retainingAircraftDetails(from: known)
        XCTAssertEqual(merged.aircraftType, "B738")
        XCTAssertEqual(merged.registration, "VH-ABC")
        XCTAssertEqual(merged.category, "A3")
    }

    func testIsInsideGeofenceTreatsBoundaryAsInside() {
        let flight = Flight(
            id: "1",
            callsign: "QFA1",
            airline: "Qantas",
            aircraftType: "B789",
            registration: "VH-ZNA",
            originCity: "Sydney",
            destinationCity: "Melbourne",
            altitudeFt: 36000,
            speedKt: 470,
            distanceKm: 5.0,
            phase: .cruising,
            squawk: nil
        )

        XCTAssertTrue(flight.isInsideGeofence(radiusKm: 5.0))
        XCTAssertFalse(flight.isInsideGeofence(radiusKm: 4.99))
    }

    func testMapHeadingDegreesOffsetsTheAirplaneSymbolToTrueNorth() {
        let flight = Flight(
            id: "1",
            callsign: "QFA1",
            airline: "Qantas",
            aircraftType: "B789",
            registration: "VH-ZNA",
            originCity: "Sydney",
            destinationCity: "Melbourne",
            altitudeFt: 36000,
            speedKt: 470,
            distanceKm: 5.0,
            phase: .cruising,
            squawk: nil,
            track: 0
        )

        XCTAssertEqual(flight.mapHeadingDegrees, -90)
    }

    func testBearingDegreesMatchesCardinalDirections() {
        XCTAssertEqual(
            Flight.bearingDegrees(
                fromLatitude: 0,
                longitude: 0,
                toLatitude: 1,
                longitude: 0
            ),
            0,
            accuracy: 0.0001
        )

        XCTAssertEqual(
            Flight.bearingDegrees(
                fromLatitude: 0,
                longitude: 0,
                toLatitude: 0,
                longitude: 1
            ),
            90,
            accuracy: 0.0001
        )
    }

    func testFlightPassengerCapacity() {
        let f1 = Flight(id: "1", callsign: "QFA1", airline: "Qantas", aircraftType: "A380", registration: "VH-ZNA", originCity: "SYD", destinationCity: "LHR", altitudeFt: 36000, speedKt: 470, distanceKm: 5.0, phase: .cruising, squawk: nil)
        XCTAssertEqual(f1.passengerCapacity, 850)

        let f2 = Flight(id: "2", callsign: "QFA2", airline: "Qantas", aircraftType: "B738", registration: "VH-ZNB", originCity: "SYD", destinationCity: "MEL", altitudeFt: 25000, speedKt: 380, distanceKm: 5.0, phase: .cruising, squawk: nil)
        XCTAssertEqual(f2.passengerCapacity, 180)

        let f3 = Flight(id: "3", callsign: "QFA3", airline: "Qantas", aircraftType: "C172", registration: "VH-ZNC", originCity: "SYD", destinationCity: "CNB", altitudeFt: 5000, speedKt: 110, distanceKm: 5.0, phase: .cruising, squawk: nil)
        XCTAssertEqual(f3.passengerCapacity, 20)
    }

    func testFlightDistanceKm() {
        // Distance between London (51.5074, -0.1278) and Paris (48.8566, 2.3522) is approx 344 km
        let dist = Flight.distanceKm(
            fromLatitude: 51.5074,
            longitude: -0.1278,
            toLatitude: 48.8566,
            longitude: 2.3522
        )
        XCTAssertEqual(dist, 344.0, accuracy: 2.0)
    }
}
