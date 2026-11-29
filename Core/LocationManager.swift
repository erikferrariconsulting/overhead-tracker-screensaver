import Foundation
import CoreLocation
import Combine

/// CLLocationManager is created and consumed on the main actor. Concurrent callers
/// share one request and each receive exactly one completion.
@MainActor
public final class LocationManager: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    private let manager: CLLocationManager
    @Published public private(set) var currentLocation: CLLocationCoordinate2D?
    @Published public private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    private var timeout: Task<Void, Never>?
    private var requestStarted = false
    private var completions: [(CLLocationCoordinate2D?) -> Void] = []

    public override convenience init() { self.init(manager: CLLocationManager()) }

    public init(manager: CLLocationManager) {
        self.manager = manager
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        authorizationStatus = manager.authorizationStatus
    }

    public func requestLocation(completion: @escaping (CLLocationCoordinate2D?) -> Void) {
        completions.append(completion)
        guard completions.count == 1 else { return }
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.finish(nil)
        }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: finish(nil)
        default: startLocationRequestIfNeeded()
        }
    }

    public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        guard !completions.isEmpty else { return }
        switch authorizationStatus {
        case .notDetermined: break
        case .denied, .restricted: finish(nil)
        default: startLocationRequestIfNeeded()
        }
    }

    private func startLocationRequestIfNeeded() {
        guard !requestStarted, !completions.isEmpty else { return }
        requestStarted = true
        manager.requestLocation()
    }

    public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard !completions.isEmpty else { return }
        let coordinate = locations.last(where: {
            $0.horizontalAccuracy.isFinite && $0.horizontalAccuracy >= 0 &&
            CLLocationCoordinate2DIsValid($0.coordinate)
        })?.coordinate
        currentLocation = coordinate
        finish(coordinate)
    }

    public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish(nil) }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        timeout?.cancel()
        timeout = nil
        // Cancel the native one-shot request too, especially after our timeout.
        // Do this before callbacks, which may synchronously start a new request.
        if requestStarted {
            requestStarted = false
            manager.stopUpdatingLocation()
        }
        let waiters = completions
        completions.removeAll()
        for completion in waiters { completion(coordinate) }
    }
}
