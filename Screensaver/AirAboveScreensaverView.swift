import AppKit
import Combine
import ScreenSaver
import AirAboveScreensaverCore
import AirAboveUI
import os
import SwiftUI
import MapKit

private let screensaverLogger = Logger(subsystem: "com.airabove.screensaver", category: "screensaver")

@MainActor
class TransparentHostingView<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool {
        return false
    }

    override func layout() {
        super.layout()
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.isOpaque = false
    }
}

@objc(AirAboveScreensaverView)
@MainActor
public final class AirAboveScreensaverView: ScreenSaverView, NSWindowDelegate {
    private let routeHydrationController = RouteHydrationController.shared
    private let rotationController = RotationController(flights: [])
    private let viewModel: ScreensaverViewModel
    private let hostingView: TransparentHostingView<AirAboveScreensaverRootView>
    private var refreshTimer: Timer?
    private var rotationTimer: Timer?
    private var activeDataTask: Task<Void, Never>?
    private var routeHydrationTask: Task<Void, Never>?
    private var isSleeping = false
    private var lifecycleObservers = Set<AnyCancellable>()
    private var requestSequence = 0
    private var currentFlights: [Flight] = []
    private let locationManager = LocationManager()
    private var locationReady = false
    private var resolvingLocation = false
    private var referenceReady = false
    private var preparingReferences = false
    private var referenceDataTask: Task<Void, Never>?
    private var mapSnapshotter: MKMapSnapshotter?
    private var snapshotSequence = 0
    private var resizeTask: Task<Void, Never>?

    private var configSheetWindow: NSWindow?
    private let previewMode: Bool

    public override init?(frame: NSRect, isPreview: Bool) {
        previewMode = isPreview
        let viewModel = ScreensaverViewModel()
        let settings = SettingsManager.shared
        viewModel.homeLatitude = settings.latitude
        viewModel.homeLongitude = settings.longitude
        viewModel.geofenceRadiusKm = Double(settings.radiusNm) * 1.852
        self.viewModel = viewModel
        hostingView = TransparentHostingView(rootView: AirAboveScreensaverRootView(viewModel: viewModel))
        super.init(frame: frame, isPreview: isPreview)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        animationTimeInterval = 1.0 / 30.0

        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        addSubview(hostingView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.isOpaque = false

        screensaverLogger.info("init preview=\(isPreview, privacy: .public)")
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.isSleeping = true
                    self?.stopRefreshLoop()
                }
            }.store(in: &lifecycleObservers)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.isSleeping = false
                    self?.startRefreshLoopIfNeeded()
                }
            }.store(in: &lifecycleObservers)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func startAnimation() {
        screensaverLogger.info("startAnimation")
        SettingsManager.shared.reloadPreferences()
        super.startAnimation()
        startRefreshLoopIfNeeded()
    }

    public override func stopAnimation() {
        screensaverLogger.info("stopAnimation")
        stopRefreshLoop()
        super.stopAnimation()
    }

    private func stopRefreshLoop() {
        requestSequence += 1
        resolvingLocation = false
        locationReady = false
        referenceDataTask?.cancel()
        preparingReferences = false
        snapshotSequence += 1
        mapSnapshotter?.cancel()
        resizeTask?.cancel()
        refreshTimer?.invalidate()
        refreshTimer = nil
        rotationTimer?.invalidate()
        rotationTimer = nil
        activeDataTask?.cancel()
        activeDataTask = nil
        routeHydrationTask?.cancel()
        routeHydrationTask = nil
        viewModel.resetFeed()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        screensaverLogger.info("viewDidMoveToWindow window=\(self.window != nil, privacy: .public)")
        if window == nil { stopRefreshLoop(); return }
        startRefreshLoopIfNeeded()

        triggerMapSnapshot(width: bounds.width, height: bounds.height)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard window != nil else { return }
        resizeTask?.cancel()
        resizeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self else { return }
            triggerMapSnapshot(width: bounds.width, height: bounds.height)
        }
    }

    private func triggerMapSnapshot(width: CGFloat, height: CGFloat) {
        guard width > 0, height > 0, referenceReady, previewMode || locationReady else { return }
        snapshotSequence += 1
        let snapshotID = snapshotSequence
        mapSnapshotter?.cancel()
        let settings = SettingsManager.shared
        let options = MKMapSnapshotter.Options()
        let center = CLLocationCoordinate2D(
            latitude: viewModel.homeLatitude,
            longitude: viewModel.homeLongitude
        )
        let spanDelta = (Double(settings.radiusNm) * 2.4) / 60.0
        options.region = MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: spanDelta, longitudeDelta: spanDelta)
        )
        options.size = NSSize(width: width, height: height)

        if #available(macOS 13.0, *) {
            switch settings.mapStyle {
            case .standard:
                let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
                configuration.pointOfInterestFilter = .excludingAll
                configuration.showsTraffic = false
                options.preferredConfiguration = configuration
            case .satellite:
                let configuration = MKImageryMapConfiguration(elevationStyle: .flat)
                options.preferredConfiguration = configuration
            case .hybrid:
                let configuration = MKHybridMapConfiguration(elevationStyle: .flat)
                configuration.pointOfInterestFilter = .excludingAll
                configuration.showsTraffic = false
                options.preferredConfiguration = configuration
            }
        } else {
            switch settings.mapStyle {
            case .standard:
                options.mapType = .mutedStandard
            case .satellite:
                options.mapType = .satellite
            case .hybrid:
                options.mapType = .hybrid
            }
        }

        // macOS chooses its display scale automatically; Options.scale is iOS-only.
        let snapshotter = MKMapSnapshotter(options: options)
        mapSnapshotter = snapshotter
        snapshotter.start { [weak self] snapshot, error in
            DispatchQueue.main.async {
                guard let self, snapshotID == self.snapshotSequence else { return }
                if let error = error {
                    screensaverLogger.error("Map snapshot failed: \(error.localizedDescription)")
                    return
                }
                if let snapshot = snapshot {
                    screensaverLogger.info("Map snapshot succeeded")
                    self.viewModel.mapSnapshot = snapshot
                    let bounds = NSRect(origin: .zero, size: snapshot.image.size)
                    let annotatedImage = MapSnapshotRenderer.drawAirports(on: snapshot, bounds: bounds)
                    self.viewModel.backgroundImage = annotatedImage
                }
            }
        }
    }

    public func render(state: ScreensaverState) {
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
            viewModel.state = state
        }
    }

    public override func draw(_ rect: NSRect) {
        // No-op: Drawing is handled entirely by layer-backed subviews
    }

    public override func animateOneFrame() {
        // No-op: Disable legacy animation tick redrawing, letting SwiftUI and MapKit manage frames
    }

    // Map delegation and renderer now handled natively by SwiftUI BackgroundMapView coordinator

    // MARK: - Screensaver Configuration Sheet
    
    public override var hasConfigureSheet: Bool {
        return true
    }
    
    public override var configureSheet: NSWindow? {
        if let existingWindow = configSheetWindow {
            return existingWindow
        }

        weak let weakSelf = self
        
        let settingsView = SettingsView(presentAsDraftSheet: true) {
            weakSelf?.dismissConfigureSheet()
        }
        .frame(width: 380, height: 520)
        
        let hostingController = NSHostingController(rootView: settingsView)
        
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 520),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = hostingController
        window.delegate = self
        window.isReleasedWhenClosed = false
        self.configSheetWindow = window
        
        return window
    }

    public func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window == configSheetWindow else { return }
        configSheetWindow = nil
        reloadSettingsAndSnapshot()
    }

    private func dismissConfigureSheet() {
        guard let window = configSheetWindow else { return }
        SettingsManager.shared.synchronizeScreensaverPreferences()
        configSheetWindow = nil
        if let parent = window.sheetParent { parent.endSheet(window) }
        window.orderOut(nil)
        window.close()
        reloadSettingsAndSnapshot()
    }
    
    private func reloadSettingsAndSnapshot() {
        stopRefreshLoop()
        locationReady = false
        currentFlights = []
        viewModel.mapSnapshot = nil
        viewModel.backgroundImage = nil
        rotationController.update(flights: [])
        startRefreshLoopIfNeeded()
    }

    private func startRefreshLoopIfNeeded() {
        screensaverLogger.info("startup window=\(self.window != nil) sleeping=\(self.isSleeping) animating=\(self.isAnimating) references=\(self.referenceReady) preparing=\(self.preparingReferences)")
        guard window != nil, !isSleeping, isAnimating || previewMode else { return }
        guard rotationTimer == nil, !resolvingLocation else { return }
        if !referenceReady {
            guard !preparingReferences else { return }
            preparingReferences = true
            referenceDataTask = Task { [weak self] in
                screensaverLogger.info("reference preparation started")
                await ReferenceData.prepare()
                screensaverLogger.info("reference preparation finished")
                guard let self, !Task.isCancelled else { return }
                self.referenceReady = true
                self.preparingReferences = false
                self.startRefreshLoopIfNeeded()
            }
            return
        }
        let settings = SettingsManager.shared
        viewModel.geofenceRadiusKm = Double(settings.radiusNm) * 1.852
        if !previewMode, settings.locationMode == .gps, !locationReady {
            resolvingLocation = true
            let locationID = requestSequence
            locationManager.requestLocation { [weak self] coordinate in
                guard let self, self.requestSequence == locationID else { return }
                self.resolvingLocation = false
                guard let coordinate else {
                    self.viewModel.state = .offline(message: "Location unavailable. Choose custom coordinates in Screen Saver Options.")
                    return
                }
                self.viewModel.homeLatitude = coordinate.latitude
                self.viewModel.homeLongitude = coordinate.longitude
                self.locationReady = true
                self.startRefreshLoopIfNeeded()
            }
            return
        }
        if previewMode || settings.locationMode == .custom {
            viewModel.homeLatitude = settings.latitude
            viewModel.homeLongitude = settings.longitude
            locationReady = true
        }
        triggerMapSnapshot(width: bounds.width, height: bounds.height)

        if previewMode {
            screensaverLogger.info("showing preview data")
            showPreviewData()
        } else {
            screensaverLogger.info("requesting flights immediately")
            requestFlights()
            
            let refreshInterval = SettingsManager.shared.refreshInterval
            let timer = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.requestFlights() }
            }
            RunLoop.main.add(timer, forMode: .common)
            refreshTimer = timer
        }

        if rotationTimer == nil {
            let rotationInterval = SettingsManager.shared.rotationInterval
            let timer = Timer(timeInterval: rotationInterval, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.advanceCard() }
            }
            RunLoop.main.add(timer, forMode: .common)
            rotationTimer = timer
        }
    }

    private func requestFlights() {
        guard window != nil, !isSleeping else { return }
        requestSequence += 1
        let requestID = requestSequence
        activeDataTask?.cancel()
        routeHydrationTask?.cancel()
        let settings = SettingsManager.shared
        let latitude = viewModel.homeLatitude
        let longitude = viewModel.homeLongitude
        let radiusNm = settings.radiusNm
        activeDataTask = Task { [weak self] in
            do {
                let snapshot = try await FlightFeedClient().fetchFlights(latitude: latitude,
                    longitude: longitude, radiusNm: radiusNm)
                guard let self, !Task.isCancelled, self.requestSequence == requestID else { return }
                let flights = await self.routeHydrationController.restoringCachedRoutes(in: snapshot.flights)
                guard !Task.isCancelled, self.requestSequence == requestID else { return }
                self.viewModel.accept(snapshot)
                self.currentFlights = flights
                self.rotationController.update(flights: flights)
                self.updateState(with: flights, shouldHydrateRoutes: !snapshot.isStale)
                self.viewModel.updateStats(with: flights)
            } catch {
                guard let self, !Task.isCancelled, self.requestSequence == requestID else { return }
                self.viewModel.feedFailed(message: error.localizedDescription)
            }
        }
    }

    private func updateState(with flights: [Flight], shouldHydrateRoutes: Bool = true, updateTrails: Bool = true) {
        guard viewModel.canPresentFlights else { return }
        let flights = flights.filter { $0.hasUsablePosition(at: Date()) }
        rotationController.update(flights: flights)
        if updateTrails { viewModel.updateTrails(with: flights) }

        guard let currentFlight = rotationController.currentFlight else {
            screensaverLogger.info("updateState no current flight total=\(flights.count, privacy: .public)")
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
                viewModel.state = .noFlights
            }
            return
        }

        let maxDistanceKm = Double(SettingsManager.shared.radiusNm) * 1.852
        let activeFlights = FlightOrderer.closestFirst(flights.filter { $0.isInsideGeofence(radiusKm: maxDistanceKm) })

        guard let index = activeFlights.firstIndex(where: { $0.id == currentFlight.id }) else {
            screensaverLogger.info(
                "updateState current flight missing id=\(currentFlight.id, privacy: .public) total=\(flights.count, privacy: .public)"
            )
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
                viewModel.state = .noFlights
            }
            return
        }

        screensaverLogger.info(
            "updateState showing card=\(index + 1, privacy: .public)/\(activeFlights.count, privacy: .public) callsign=\(currentFlight.callsign, privacy: .public)"
        )
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
            viewModel.state = .live(activeFlights, index: index)
        }

        if shouldHydrateRoutes, !viewModel.isFeedStale {
            scheduleRouteHydration(flights: activeFlights, focusIndex: index)
        }
    }

    private func advanceCard() {
        guard viewModel.canPresentFlights else { return }
        let maxDistanceKm = Double(SettingsManager.shared.radiusNm) * 1.852
        let insideCircleCount = self.currentFlights.filter { $0.distanceKm <= maxDistanceKm }.count
        guard insideCircleCount > 1 else {
            screensaverLogger.info("advanceCard skipped insideCircleCount=\(insideCircleCount, privacy: .public)")
            return
        }

        let previousFlight = self.rotationController.currentFlight
        self.rotationController.advance()
        if let currentFlight = self.rotationController.currentFlight {
            screensaverLogger.info(
                "advanceCard previous=\(previousFlight?.callsign ?? "nil", privacy: .public) current=\(currentFlight.callsign, privacy: .public) total=\(self.currentFlights.count, privacy: .public)"
            )
        } else {
            screensaverLogger.info("advanceCard current flight became nil total=\(self.currentFlights.count, privacy: .public)")
        }
        self.updateState(with: self.currentFlights, shouldHydrateRoutes: self.rotationController.currentFlight?.routeState != .available, updateTrails: false)
    }

    private func scheduleRouteHydration(flights: [Flight], focusIndex: Int) {
        guard !previewMode else { return }

        routeHydrationTask?.cancel()
        let requestID = requestSequence

        routeHydrationTask = Task { [weak self] in
            guard let self else { return }
            _ = await self.routeHydrationController.hydrate(flights: flights, focusIndex: focusIndex) { hydrated in
                guard !Task.isCancelled else { return }
                await MainActor.run {
                guard self.requestSequence == requestID else { return }

                self.currentFlights = hydrated
                let maxDistanceKm = Double(SettingsManager.shared.radiusNm) * 1.852
                let insideCircleFlights = hydrated.filter { $0.isInsideGeofence(radiusKm: maxDistanceKm) }
                self.rotationController.update(flights: insideCircleFlights)
                self.viewModel.updateStats(with: hydrated)
                self.updateState(with: hydrated, shouldHydrateRoutes: false, updateTrails: false)
                }
            }
        }
    }

    private func showPreviewData() {
        viewModel.isPreviewData = true
        let flights = [
            Flight(
                id: "preview-1",
                callsign: "QFA1",
                airline: "Qantas",
                aircraftType: "A332",
                registration: "VH-EBL",
                originCity: "Sydney",
                destinationCity: "Perth",
                altitudeFt: 36000,
                speedKt: 480,
                distanceKm: 2.4,
                phase: .cruising,
                squawk: nil
            ),
            Flight(
                id: "preview-2",
                callsign: "JQ42",
                airline: "Jetstar",
                aircraftType: "A320",
                registration: "VH-VQF",
                originCity: "Melbourne",
                destinationCity: "Gold Coast",
                altitudeFt: 12400,
                speedKt: 305,
                distanceKm: 4.8,
                phase: .descending,
                squawk: nil
            )
        ]

        let maxDistanceKm = Double(SettingsManager.shared.radiusNm) * 1.852
        let insideCircleFlights = flights.filter { $0.distanceKm <= maxDistanceKm }
        rotationController.update(flights: insideCircleFlights)
        currentFlights = flights
        viewModel.updateStats(with: flights)
        updateState(with: flights, shouldHydrateRoutes: false)
    }
}
