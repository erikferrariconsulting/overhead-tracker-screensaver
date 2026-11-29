import XCTest
import CoreLocation
@testable import AirAboveScreensaverCore

final class LocationManagerTests: XCTestCase {
    @MainActor func testOverlappingRequestsCoalesceAndReentrantRequestIsNotCleared() {
        let driver = StubLocationManager()
        let location = LocationManager(manager: driver)
        location.locationManagerDidChangeAuthorization(driver)
        XCTAssertEqual(driver.requests, 0, "Authorization alone must not start a request")
        var results: [Double?] = []
        location.requestLocation { coordinate in
            results.append(coordinate?.latitude)
            location.requestLocation { results.append($0?.latitude) }
        }
        location.requestLocation { results.append($0?.latitude) }
        XCTAssertEqual(driver.requests, 1)
        location.locationManager(driver, didUpdateLocations: [CLLocation(latitude: 0, longitude: 0)])
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.compactMap { $0 }, [0, 0])
        XCTAssertEqual(driver.requests, 2)
        location.locationManager(driver, didFailWithError: CLError(.locationUnknown))
        XCTAssertEqual(results.count, 3)
        XCTAssertNil(results[2])
        location.locationManager(driver, didFailWithError: CLError(.locationUnknown))
        XCTAssertEqual(results.count, 3)
    }

    @MainActor func testDeniedAuthorizationCompletesOnceWithoutRequestingLocation() {
        let driver = StubLocationManager()
        driver.status = .denied
        let location = LocationManager(manager: driver)
        var results = 0
        location.requestLocation { coordinate in
            results += 1
            XCTAssertNil(coordinate)
        }
        location.locationManagerDidChangeAuthorization(driver)
        XCTAssertEqual(results, 1)
        XCTAssertEqual(driver.requests, 0)
    }
}

private final class StubLocationManager: CLLocationManager {
    var status: CLAuthorizationStatus = .authorizedAlways
    var requests = 0
    override var authorizationStatus: CLAuthorizationStatus { status }
    override func requestLocation() { requests += 1 }
    override func requestWhenInUseAuthorization() {}
}
