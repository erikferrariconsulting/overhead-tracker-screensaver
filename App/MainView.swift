import SwiftUI
import Combine
import MapKit
import AirAboveScreensaverCore
import AirAboveUI

@MainActor
struct MainView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false
    @State private var isSleeping = false
    @State private var activeDataTask: Task<Void, Never>?
    @State private var lastQuery: FlightQuery?
    @State private var locationRequestSequence = 0
    @State private var locationReady = false
    @State private var referenceDataTask: Task<Void, Never>?
    @State private var viewportSize = CGSize(width: 1024, height: 768)
    @StateObject private var viewModel = ScreensaverViewModel()
    @StateObject private var locationManager = LocationManager()
    @State private var showingSettings = false
    @State private var showingAlert = false
    @State private var alertMessage = ""
    @State private var alertTitle = ""
    @State private var currentFlights: [Flight] = []
    private let flightFeedClient = FlightFeedClient()
    @State private var requestSequence = 0
    @State private var routeHydrationTask: Task<Void, Never>? = nil
    private static let routeHydrationController = RouteHydrationController.shared
    private let rotationController = RotationController(flights: [])
    
    // Settings and Timers
    @StateObject private var settings = SettingsManager.shared
    @State private var secondsSinceLastRefresh = 0.0
    @State private var secondsSinceLastRotation = 0.0
    @State private var settingsChangeTask: Task<Void, Never>?
    @State private var mapSnapshotter: MKMapSnapshotter?
    @State private var snapshotSequence = 0
    
    @State private var snapshotDebounceTask: Task<Void, Never>? = nil

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Re-use MapSnapshotView
                MapSnapshotView(viewModel: viewModel)
                    .ignoresSafeArea()
                
                // Re-use CardOverlayView
                CardOverlayView(viewModel: viewModel)
                FeedStatusView(viewModel: viewModel)
                
                // Session Stats Card Overlay
                if shouldShowStats, geometry.size.height >= 680 {
                    VStack {
                        HStack {
                            HStack(alignment: .top, spacing: 12) {
                                SessionStatsCardView(stats: viewModel.sessionStats, compact: geometry.size.height < 900)
                                AirportWeatherCardView(latitude: viewModel.homeLatitude,
                                    longitude: viewModel.homeLongitude, compact: geometry.size.height < 900)
                            }
                            .padding(.top, 40)
                            .padding(.leading, 40)
                            Spacer()
                        }
                        Spacer()
                    }
                }
                
                // Top Right Controls (Settings/Installer toggle)
                if !showingSettings {
                    VStack {
                        HStack {
                            Spacer()
                            Button(action: {
                                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                                    showingSettings = true
                                }
                            }) {
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(Color.black.opacity(0.6))
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Settings")
                            .padding([.top, .trailing], 20)
                        }
                        Spacer()
                    }
                    // Measure both insets from the window edge, including the hidden title bar.
                    .ignoresSafeArea(.container, edges: .top)
                }
                
                // Settings and Installer Drawer
                if showingSettings {
                    HStack {
                        Spacer()
                        installerSettingsPanel
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                    .background(Color.black.opacity(0.3).onTapGesture {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                            showingSettings = false
                        }
                    })
                }
            }
            .onChange(of: geometry.size) { oldValue, newValue in
                viewportSize = newValue
                debounceSnapshot(for: newValue)
            }
            .onChange(of: settings.radarConfiguration) { _, _ in
                stopFetching()
                locationReady = false
                settingsChangeTask?.cancel()
                settingsChangeTask = Task {
                    do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                    guard isVisible, scenePhase == .active, !isSleeping else { return }
                    setupInitialState(size: viewportSize)
                }
            }
            .onChange(of: settings.mapStyle) { _, _ in debounceSnapshot(for: viewportSize) }
            .onAppear {
                isVisible = true
                viewportSize = geometry.size
                setupInitialState(size: geometry.size)
            }
        }
        .frame(minWidth: 720, minHeight: 560)
        .onDisappear {
            isVisible = false
            stopFetching()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, isVisible, !isSleeping { setupInitialState(size: viewportSize) }
            else { stopFetching() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            isSleeping = true
            stopFetching()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            isSleeping = false
            if scenePhase == .active, isVisible { setupInitialState(size: viewportSize) }
        }
        .task(id: isVisible && scenePhase == .active && !isSleeping) {
            guard isVisible, scenePhase == .active, !isSleeping else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                secondsSinceLastRefresh += 1
                secondsSinceLastRotation += 1
                if secondsSinceLastRefresh >= settings.refreshInterval {
                    secondsSinceLastRefresh = 0
                    requestFlights()
                }
                if secondsSinceLastRotation >= settings.rotationInterval {
                    secondsSinceLastRotation = 0
                    advanceCard()
                }
            }
        }
        .onExitCommand { showingSettings = false }
        .alert(alertTitle, isPresented: $showingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage)
        }
    }
    
    private var shouldShowStats: Bool {
        switch viewModel.state {
        case .live, .noFlights:
            return true
        default:
            return false
        }
    }
    
    // Initial setup
    private func setupInitialState(size: CGSize) {
        referenceDataTask?.cancel()
        referenceDataTask = Task {
            await ReferenceData.prepare()
            guard !Task.isCancelled, isVisible, scenePhase == .active, !isSleeping else { return }
            configureLocation(size: size)
        }
    }

    private func configureLocation(size: CGSize) {
        locationReady = false
        locationRequestSequence += 1
        let locationID = locationRequestSequence
        if settings.locationMode == .gps {
            locationManager.requestLocation { coordinate in
                guard locationID == locationRequestSequence else { return }
                guard let coordinate else {
                    viewModel.resetFeed()
                    viewModel.state = .offline(message: "Location unavailable. Choose custom coordinates in Settings.")
                    return
                }
                let lat = coordinate.latitude
                let lon = coordinate.longitude
                self.locationReady = true
                self.viewModel.homeLatitude = lat
                self.viewModel.homeLongitude = lon
                self.viewModel.geofenceRadiusKm = Double(self.settings.radiusNm) * 1.852
                
                // Trigger initial loading and snapshots
                self.debounceSnapshot(for: size)
                self.requestFlights()
            }
        } else {
            reloadRadarAndMap(size: size)
        }
    }
    
    private func reloadRadarAndMap(size: CGSize) {
        locationReady = true
        viewModel.homeLatitude = settings.latitude
        viewModel.homeLongitude = settings.longitude
        viewModel.geofenceRadiusKm = Double(settings.radiusNm) * 1.852
        
        debounceSnapshot(for: size)
        requestFlights()
    }
    
    // Map snapshot drawing
    private func debounceSnapshot(for size: CGSize) {
        guard size.width > 100 && size.height > 100 else { return }
        
        // Cancel existing task if user is still resizing
        snapshotDebounceTask?.cancel()
        
        if viewModel.backgroundImage == nil {
            // First load: trigger immediately
            triggerMapSnapshot(size: size)
        } else {
            // Subsequent resizes: debounce by 300ms to avoid overloading MapKit
            snapshotDebounceTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if Task.isCancelled { return }
                await MainActor.run {
                    triggerMapSnapshot(size: size)
                }
            }
        }
    }
    
    private func triggerMapSnapshot(size: CGSize) {
        guard size.width > 0, size.height > 0, locationReady else { return }
        snapshotSequence += 1
        let snapshotID = snapshotSequence
        mapSnapshotter?.cancel()
        let options = MKMapSnapshotter.Options()
        let center = CLLocationCoordinate2D(
            latitude: viewModel.homeLatitude, // Dynamic homeLatitude
            longitude: viewModel.homeLongitude // Dynamic homeLongitude
        )
        let spanDelta = (Double(settings.radiusNm) * 2.4) / 60.0
        options.region = MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: spanDelta, longitudeDelta: spanDelta)
        )
        options.size = size // Dynamic size matching the window bounds
        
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
        
        let snapshotter = MKMapSnapshotter(options: options)
        mapSnapshotter = snapshotter
        snapshotter.start { snapshot, error in
            DispatchQueue.main.async {
                guard snapshotID == snapshotSequence, error == nil, let snapshot else { return }
                viewModel.mapSnapshot = snapshot
                let bounds = NSRect(origin: .zero, size: snapshot.image.size)
                let annotatedImage = MapSnapshotRenderer.drawAirports(on: snapshot, bounds: bounds)
                viewModel.backgroundImage = annotatedImage
            }
        }
    }
    
    private func stopFetching() {
        settingsChangeTask?.cancel()
        referenceDataTask?.cancel()
        snapshotDebounceTask?.cancel()
        snapshotSequence += 1
        mapSnapshotter?.cancel()
        requestSequence += 1
        locationRequestSequence += 1
        activeDataTask?.cancel()
        activeDataTask = nil
        routeHydrationTask?.cancel()
        routeHydrationTask = nil
    }

    private func requestFlights() {
        guard isVisible, scenePhase == .active, !isSleeping, locationReady else { return }
        let query: FlightQuery
        do {
            query = try FlightQuery(latitude: viewModel.homeLatitude, longitude: viewModel.homeLongitude,
                                    radiusNm: settings.radiusNm)
        } catch {
            stopFetching()
            lastQuery = nil
            viewModel.resetFeed()
            viewModel.state = .offline(message: error.localizedDescription)
            return
        }
        if query != lastQuery {
            currentFlights = []
            rotationController.update(flights: [])
            viewModel.resetFeed()
            lastQuery = query
        }
        activeDataTask?.cancel()
        routeHydrationTask?.cancel()
        requestSequence += 1
        let requestID = requestSequence
        secondsSinceLastRefresh = 0
        activeDataTask = Task {
            do {
                let snapshot = try await flightFeedClient.fetchFlights(latitude: query.latitude,
                    longitude: query.longitude, radiusNm: query.radiusNm)
                guard !Task.isCancelled, requestSequence == requestID else { return }
                let flights = await Self.routeHydrationController.restoringCachedRoutes(in: snapshot.flights)
                guard !Task.isCancelled, requestSequence == requestID else { return }
                viewModel.accept(snapshot)
                currentFlights = flights
                rotationController.update(flights: flights)
                updateState(with: flights, shouldHydrateRoutes: !snapshot.isStale)
                viewModel.updateStats(with: flights)
            } catch {
                guard !Task.isCancelled, requestSequence == requestID else { return }
                viewModel.feedFailed(message: error.localizedDescription)
            }
        }
    }

    private func updateState(with flights: [Flight], shouldHydrateRoutes: Bool = true, updateTrails: Bool = true) {
        guard viewModel.canPresentFlights else { return }
        let flights = flights.filter { $0.hasUsablePosition(at: Date()) }
        rotationController.update(flights: flights)
        if updateTrails { viewModel.updateTrails(with: flights) }
        
        guard let currentFlight = rotationController.currentFlight else {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
                viewModel.state = .noFlights
            }
            return
        }
        
        let maxDistanceKm = Double(self.settings.radiusNm) * 1.852
        let activeFlights = FlightOrderer.closestFirst(flights.filter { $0.isInsideGeofence(radiusKm: maxDistanceKm) })
        
        guard let index = activeFlights.firstIndex(where: { $0.id == currentFlight.id }) else {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
                viewModel.state = .noFlights
            }
            return
        }
        
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) {
            viewModel.state = .live(activeFlights, index: index)
        }

        if shouldHydrateRoutes, !viewModel.isFeedStale {
            scheduleRouteHydration(flights: activeFlights, focusIndex: index)
        }
    }

    private func advanceCard() {
        guard viewModel.canPresentFlights else { return }
        let maxDistanceKm = Double(self.settings.radiusNm) * 1.852
        let insideCircleCount = self.currentFlights.filter { $0.distanceKm <= maxDistanceKm }.count
        guard insideCircleCount > 1 else { return }
        
        self.rotationController.advance()
        self.updateState(with: self.currentFlights, shouldHydrateRoutes: self.rotationController.currentFlight?.routeState != .available, updateTrails: false)
    }

    private func scheduleRouteHydration(flights: [Flight], focusIndex: Int) {
        routeHydrationTask?.cancel()
        let requestID = requestSequence

        routeHydrationTask = Task {
            _ = await Self.routeHydrationController.hydrate(flights: flights, focusIndex: focusIndex) { hydrated in
                guard !Task.isCancelled else { return }
                await MainActor.run {
                guard self.requestSequence == requestID else { return }

                self.currentFlights = hydrated
                let maxDistanceKm = Double(self.settings.radiusNm) * 1.852
                let insideCircleFlights = hydrated.filter { $0.isInsideGeofence(radiusKm: maxDistanceKm) }
                self.rotationController.update(flights: insideCircleFlights)
                self.viewModel.updateStats(with: hydrated)
                self.updateState(with: hydrated, shouldHydrateRoutes: false, updateTrails: false)
                }
            }
        }
    }
    
    // Installer Settings Drawer View
    @State private var settingsTab: SettingsTab = .config
    
    enum SettingsTab {
        case config
        case install
    }
    
    private var installerSettingsPanel: some View {
        VStack(spacing: 0) {
            // Header: Custom Segmented Control + Close Button
            HStack(spacing: 12) {
                Picker("Panel", selection: $settingsTab) {
                    Text("Settings").tag(SettingsTab.config)
                    Text("Install").tag(SettingsTab.install)
                }
                .pickerStyle(.segmented)

                // Drawer Close Button
                Button(action: {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                        showingSettings = false
                    }
                }) {
                    Image(systemName: "xmark").accessibilityLabel("Close settings")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.15), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 12)
            
            if settingsTab == .config {
                SettingsView(onDismiss: {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                        showingSettings = false
                    }
                })
                .frame(maxHeight: .infinity)
            } else {
                installerSettingsPanelContent
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: 340)
        .background(
            Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.98)
        )
        .overlay(
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 1),
            alignment: .leading
        )
    }
    
    private var installerSettingsPanelContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("AirAbove")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(.orange)
                .tracking(2.0)
            
            Text("Screen Saver Companion")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            
            Text("Enjoy real-time aircraft tracking directly on your desktop or install it as your system screensaver.")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
            
            Divider()
                .background(Color.white.opacity(0.15))
            
            // Installation Steps (Instruction panel similar to FlipClock UI)
            VStack(alignment: .leading, spacing: 14) {
                Text("INSTALLATION INSTRUCTIONS")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                    .tracking(1.5)
                
                HStack(alignment: .top, spacing: 10) {
                    Text("1")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(width: 18, height: 18)
                        .background(Color.orange)
                        .clipShape(Circle())
                    
                    Text("Click the **Install Screensaver** button below. The screensaver bundle will be exported to your **Downloads** directory.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                }
                
                HStack(alignment: .top, spacing: 10) {
                    Text("2")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(width: 18, height: 18)
                        .background(Color.orange)
                        .clipShape(Circle())
                    
                    Text("Double-click `AirAbove.saver` inside your Downloads folder to install it. Choose **\"Install for all users on this computer\"** when prompted to ensure the icon displays correctly in System Settings.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(16)
            .background(Color.white.opacity(0.05))
            .clipShape(.rect(cornerRadius: 12))
            
            Spacer()
            
            // Install Button
            Button(action: {
                do {
                    try ScreensaverInstaller.install()
                    alertTitle = "Success!"
                    alertMessage = "The screensaver has been copied to your Downloads folder and the installer has been launched."
                    showingAlert = true
                } catch {
                    alertTitle = "Installation Failed"
                    alertMessage = error.localizedDescription
                    showingAlert = true
                }
            }) {
                HStack {
                    Spacer()
                    Image(systemName: "square.and.arrow.down.fill")
                    Text("Install Screensaver")
                        .fontWeight(.semibold)
                    Spacer()
                }
                .padding(.vertical, 14)
                .background(Color.orange)
                .foregroundStyle(.black)
                .clipShape(.rect(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
        .padding(24)
    }
}
