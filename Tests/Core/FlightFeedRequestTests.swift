import XCTest
import Combine
@testable import AirAboveScreensaverCore

final class FlightFeedRequestTests: XCTestCase {
    @MainActor func testScreensaverRequiresExplicitCustomLocationInsteadOfGPSDefaults() throws {
        let suite = "AirAbove.Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsManager(defaults: defaults)
        XCTAssertEqual(settings.locationMode, .gps)
        XCTAssertNil(settings.screensaverQuery, "Default Sydney coordinates are not a chosen saver location")
        settings.latitude = 51.5
        settings.longitude = -0.1
        XCTAssertNil(settings.screensaverQuery, "Stale coordinates in legacy GPS mode must not be used")
        settings.locationMode = .custom
        let query = try XCTUnwrap(settings.screensaverQuery)
        XCTAssertEqual(query.latitude, 51.5)
        XCTAssertEqual(query.longitude, -0.1)
        settings.locationMode = .gps
        XCTAssertNil(settings.screensaverQuery)
    }

    func testDirectRequestContainsNoCredentials() throws {
        let query = try FlightQuery(latitude: -33.853, longitude: 151.141, radiusNm: 45)
        let request = FlightFeedRequest.request(for: query)
        XCTAssertEqual(request.url?.absoluteString, "https://api.adsb.lol/v2/point/-33.853/151.141/45")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "CF-Access-Client-Id"))
        XCTAssertNil(request.value(forHTTPHeaderField: "CF-Access-Client-Secret"))
    }

    func testRejectsInvalidQueriesAndAcceptsZeroCoordinates() throws {
        _ = try FlightQuery(latitude: 0, longitude: 0, radiusNm: 100)
        for latitude in [Double.nan, .infinity, -91, 91] {
            XCTAssertThrowsError(try FlightQuery(latitude: latitude, longitude: 0, radiusNm: 20))
        }
        XCTAssertThrowsError(try FlightQuery(latitude: 0, longitude: 181, radiusNm: 20))
        for radius in [0, -1, 101] {
            XCTAssertThrowsError(try FlightQuery(latitude: 0, longitude: 0, radiusNm: radius))
        }
    }

    @MainActor func testSettingsValidatePersistedAndEditedValuesWithoutDuplicateChanges() {
        let suite = "AirAbove.Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(91, forKey: "latitude")
        defaults.set(-181, forKey: "longitude")
        defaults.set(900, forKey: "radius")
        defaults.set(1, forKey: "refreshInterval")
        defaults.set(-10, forKey: "rotationInterval")
        let settings = SettingsManager(defaults: defaults)
        XCTAssertEqual(settings.latitude, -33.7749)
        XCTAssertEqual(settings.longitude, 151.28783)
        XCTAssertEqual(settings.radiusNm, 100)
        XCTAssertEqual(settings.refreshInterval, 15)
        XCTAssertEqual(settings.rotationInterval, 5)
        let configuration = settings.radarConfiguration
        var changes = 0
        let subscription = settings.objectWillChange.sink { changes += 1 }
        settings.latitude = .nan
        settings.longitude = .infinity
        XCTAssertEqual(changes, 0)
        settings.refreshInterval = 100
        XCTAssertEqual(settings.refreshInterval, 60)
        XCTAssertEqual(defaults.double(forKey: "refreshInterval"), 60)
        XCTAssertEqual(changes, 1)
        settings.refreshInterval = 100
        XCTAssertEqual(changes, 1)
        // Timer changes do not alter the query configuration observed by MainView.
        settings.rotationInterval = 20
        XCTAssertEqual(settings.radarConfiguration, configuration)
        settings.latitude = 0
        settings.longitude = 0
        XCTAssertEqual(defaults.double(forKey: "latitude"), 0)
        XCTAssertEqual(defaults.double(forKey: "longitude"), 0)
        withExtendedLifetime(subscription) {}
    }

    @MainActor func testLongLivedHostReloadsSettingsSavedByAnotherHost() {
        let suite = "AirAbove.Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let fullscreen = SettingsManager(defaults: defaults)
        let preview = SettingsManager(defaults: UserDefaults(suiteName: suite)!)
        preview.locationMode = .custom
        preview.latitude = -33.8
        preview.longitude = 151.2
        preview.refreshInterval = 20
        preview.mapStyle = .satellite
        XCTAssertEqual(fullscreen.locationMode, .gps)
        fullscreen.reloadPreferences()
        XCTAssertEqual(fullscreen.locationMode, .custom)
        XCTAssertEqual(fullscreen.latitude, -33.8)
        XCTAssertEqual(fullscreen.longitude, 151.2)
        XCTAssertEqual(fullscreen.refreshInterval, 20)
        XCTAssertEqual(fullscreen.mapStyle, .satellite)
    }

    @MainActor func testMigratesFastRefreshIntervals() {
        XCTAssertEqual(SettingsManager.validRefreshInterval(5), 15)
        XCTAssertEqual(SettingsManager.validRefreshInterval(.nan), 15)
        XCTAssertEqual(SettingsManager.validRefreshInterval(30), 30)
        XCTAssertEqual(SettingsManager.validRefreshInterval(100), 60)
    }
}
