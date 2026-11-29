import Foundation
#if canImport(ScreenSaver)
import ScreenSaver
#endif

public enum LocationMode: String, Codable {
    case gps
    case custom
}

public enum RadarMapStyle: String, Codable, CaseIterable, Identifiable {
    case standard = "Standard"
    case satellite = "Satellite"
    case hybrid = "Hybrid"
    
    public var id: String { self.rawValue }
}

public struct RadarConfiguration: Equatable {
    public let locationMode: LocationMode
    public let latitude: Double
    public let longitude: Double
    public let radiusNm: Int
}

@MainActor
public final class SettingsManager: ObservableObject {
    public static let screensaverBundleIdentifier = "com.airabove.screensaver"
    public static let shared = SettingsManager(defaults: hostDefaults())
    private let defaults: UserDefaults

    /// ScreenSaverDefaults buffers writes inside the legacy host. Flush once
    /// when its configuration sheet closes so the next host reads the changes.
    public func synchronizeScreensaverPreferences() {
        #if canImport(ScreenSaver)
        if let saverDefaults = defaults as? ScreenSaverDefaults {
            saverDefaults.synchronize()
        }
        #endif
    }

    private static func hostDefaults() -> UserDefaults {
        // XCTest loads the framework in a host whose bundle ID is not the app ID.
        // Never let that fallback reach the user's real screensaver preferences.
        if NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return UserDefaults(suiteName: "AirAbove.Tests.\(UUID().uuidString)")!
        }
        if Bundle.main.bundleIdentifier == "com.erikferrari.airabove.app" { return .standard }
        #if canImport(ScreenSaver)
        let current = ScreenSaverDefaults(forModuleWithName: screensaverBundleIdentifier) ?? .standard
        if let legacy = ScreenSaverDefaults(forModuleWithName: "com.erikferrari.airabove.screensaver") {
            for key in ["locationMode", "latitude", "longitude", "radius", "refreshInterval", "rotationInterval", "mapStyle"] {
                if current.object(forKey: key) == nil, let value = legacy.object(forKey: key) {
                    current.set(value, forKey: key)
                }
            }
        }
        return current
        #else
        return .standard
        #endif
    }

    @Published public var locationMode: LocationMode = .gps {
        didSet { if oldValue != locationMode { defaults.set(locationMode.rawValue, forKey: "locationMode") } }
    }
    @Published public var mapStyle: RadarMapStyle = .standard {
        didSet { if oldValue != mapStyle { defaults.set(mapStyle.rawValue, forKey: "mapStyle") } }
    }
    @Published private var storedLatitude: Double = -33.7749
    @Published private var storedLongitude: Double = 151.28783
    @Published private var storedRadius: Int = 20
    @Published private var storedRefresh: Double = 15
    @Published private var storedRotation: Double = 10

    public var latitude: Double {
        get { storedLatitude }
        set {
            guard Self.validLatitude(newValue), newValue != storedLatitude else { return }
            storedLatitude = newValue
            defaults.set(newValue, forKey: "latitude")
        }
    }
    public var longitude: Double {
        get { storedLongitude }
        set {
            guard Self.validLongitude(newValue), newValue != storedLongitude else { return }
            storedLongitude = newValue
            defaults.set(newValue, forKey: "longitude")
        }
    }
    public var radiusNm: Int {
        get { storedRadius }
        set {
            let value = min(100, max(1, newValue))
            guard value != storedRadius else { return }
            storedRadius = value
            defaults.set(value, forKey: "radius")
        }
    }
    public var refreshInterval: Double {
        get { storedRefresh }
        set {
            let value = Self.validRefreshInterval(newValue)
            guard value != storedRefresh else { return }
            storedRefresh = value
            defaults.set(value, forKey: "refreshInterval")
        }
    }
    public var rotationInterval: Double {
        get { storedRotation }
        set {
            let value = newValue.isFinite ? min(30, max(5, newValue)) : 10
            guard value != storedRotation else { return }
            storedRotation = value
            defaults.set(value, forKey: "rotationInterval")
        }
    }
    public var radarConfiguration: RadarConfiguration {
        RadarConfiguration(locationMode: locationMode, latitude: latitude, longitude: longitude, radiusNm: radiusNm)
    }

    /// Apple's saver host cannot inherit the companion app's location permission.
    /// A legacy GPS setting must not turn into a request at default coordinates.
    public var screensaverQuery: FlightQuery? {
        guard locationMode == .custom else { return nil }
        return try? FlightQuery(latitude: latitude, longitude: longitude, radiusNm: radiusNm)
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        reloadPreferences()
    }

    /// The preview and full-screen engines are separate, long-lived processes.
    public func reloadPreferences() {
        synchronizeScreensaverPreferences()
        if let raw = defaults.string(forKey: "locationMode"), let mode = LocationMode(rawValue: raw) { locationMode = mode }
        if let raw = defaults.string(forKey: "mapStyle"), let style = RadarMapStyle(rawValue: raw) { mapStyle = style }
        if defaults.object(forKey: "latitude") != nil { latitude = defaults.double(forKey: "latitude") }
        if defaults.object(forKey: "longitude") != nil { longitude = defaults.double(forKey: "longitude") }
        if defaults.object(forKey: "radius") != nil { radiusNm = defaults.integer(forKey: "radius") }
        refreshInterval = Self.validRefreshInterval(defaults.double(forKey: "refreshInterval"))
        if defaults.object(forKey: "rotationInterval") != nil { rotationInterval = defaults.double(forKey: "rotationInterval") }
    }

    public static func validLatitude(_ value: Double) -> Bool { value.isFinite && (-90...90).contains(value) }
    public static func validLongitude(_ value: Double) -> Bool { value.isFinite && (-180...180).contains(value) }
    public static func validRefreshInterval(_ value: Double) -> Double {
        value.isFinite ? min(60, max(15, value)) : 15
    }
}
