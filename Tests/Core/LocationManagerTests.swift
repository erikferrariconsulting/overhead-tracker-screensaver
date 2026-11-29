import XCTest
import CoreLocation
@testable import AirAboveScreensaverCore

final class LocationManagerTests: XCTestCase {
    @MainActor func testTimeoutCompletesAllWaitersAndCancelsNativeRequestBeforeRetry() async {
        let driver = StubLocationManager()
        let location = LocationManager(manager: driver)
        let finished = expectation(description: "Both location callers time out")
        finished.expectedFulfillmentCount = 2
        var completions = 0
        for _ in 0..<2 {
            location.requestLocation { coordinate in
                XCTAssertNil(coordinate)
                XCTAssertEqual(driver.stops, 1, "Cancel the old request before notifying callers")
                completions += 1
                finished.fulfill()
            }
        }
        XCTAssertEqual(driver.requests, 1)
        await fulfillment(of: [finished], timeout: 17)
        XCTAssertEqual(completions, 2)
        location.locationManager(driver, didUpdateLocations: [CLLocation(latitude: 0, longitude: 0)])
        XCTAssertNil(location.currentLocation, "An unrequested late result must be ignored")
        XCTAssertEqual(completions, 2)
        location.requestLocation { _ in }
        XCTAssertEqual(driver.requests, 2)
        location.locationManager(driver, didFailWithError: CLError(.locationUnknown))
        XCTAssertEqual(driver.stops, 2)
    }

    @MainActor func testInvalidOnlyLocationBatchCompletesWaitersWithoutCoordinates() {
        let driver = StubLocationManager()
        let location = LocationManager(manager: driver)
        var count = 0
        for _ in 0..<2 {
            location.requestLocation { coordinate in
                XCTAssertNil(coordinate)
                count += 1
            }
        }
        let invalid = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 91, longitude: 0),
            altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date())
        location.locationManager(driver, didUpdateLocations: [invalid])
        XCTAssertEqual(count, 2)
        XCTAssertNil(location.currentLocation)
        location.locationManager(driver, didFailWithError: CLError(.locationUnknown))
        XCTAssertEqual(count, 2)
    }

    @MainActor func testRepeatedAuthorizationCallbacksDoNotDuplicatePendingRequest() {
        let driver = StubLocationManager()
        driver.status = .notDetermined
        let location = LocationManager(manager: driver)
        var coordinates: [Double?] = []
        location.requestLocation { coordinates.append($0?.latitude) }
        location.requestLocation { coordinates.append($0?.latitude) }
        XCTAssertEqual(driver.authorizationRequests, 1)
        XCTAssertEqual(driver.requests, 0)
        driver.status = .authorizedAlways
        location.locationManagerDidChangeAuthorization(driver)
        location.locationManagerDidChangeAuthorization(driver)
        XCTAssertEqual(driver.requests, 1, "One shared request must survive repeated authorization notifications")
        location.locationManager(driver, didUpdateLocations: [CLLocation(latitude: 0, longitude: 0)])
        XCTAssertEqual(coordinates.count, 2)
        XCTAssertEqual(coordinates.compactMap { $0 }, [0, 0])
        location.locationManagerDidChangeAuthorization(driver)
        XCTAssertEqual(driver.requests, 1, "Authorization without callers must not fetch")
        location.requestLocation { _ in }
        XCTAssertEqual(driver.requests, 2, "Completing a request must permit a new one")
        location.locationManager(driver, didFailWithError: CLError(.locationUnknown))
    }

    @MainActor func testInvalidCoordinatesDoNotReplaceValidResultInLocationBatch() {
        let driver = StubLocationManager()
        let location = LocationManager(manager: driver)
        let invalidCoordinates = [CLLocationCoordinate2D(latitude: 91, longitude: 0),
                                  CLLocationCoordinate2D(latitude: 0, longitude: 181),
                                  CLLocationCoordinate2D(latitude: .nan, longitude: 0),
                                  CLLocationCoordinate2D(latitude: 0, longitude: .infinity)]
        let invalidLocations = invalidCoordinates.map {
            CLLocation(coordinate: $0, altitude: 0, horizontalAccuracy: 5,
                       verticalAccuracy: 5, timestamp: Date())
        } + [-1, Double.nan, .infinity].map {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                       altitude: 0, horizontalAccuracy: $0, verticalAccuracy: 5, timestamp: Date())
        }
        for invalidLocation in invalidLocations {
            var result: CLLocationCoordinate2D?
            location.requestLocation { result = $0 }
            location.locationManager(driver, didUpdateLocations: [
                CLLocation(latitude: -33.8, longitude: 151.2), invalidLocation
            ])
            XCTAssertEqual(result?.latitude, -33.8)
            XCTAssertEqual(result?.longitude, 151.2)
            XCTAssertEqual(location.currentLocation?.latitude, -33.8)
        }
    }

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
    var authorizationRequests = 0
    var stops = 0
    override var authorizationStatus: CLAuthorizationStatus { status }
    override func requestLocation() { requests += 1 }
    override func requestWhenInUseAuthorization() { authorizationRequests += 1 }
    override func stopUpdatingLocation() { stops += 1 }
}
