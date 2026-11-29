import SwiftUI
import MapKit
import Combine
import AirAboveScreensaverCore

@MainActor
struct SettingsDraft {
    private(set) var requiresCoordinateEntry: Bool
    var locationMode: LocationMode
    var latitude: Double
    var longitude: Double
    var radiusNm: Int
    var refreshInterval: Double
    var rotationInterval: Double
    var mapStyle: RadarMapStyle

    init(settings: SettingsManager, allowsAutomaticLocation: Bool = true) {
        requiresCoordinateEntry = !allowsAutomaticLocation && settings.locationMode != .custom
        locationMode = allowsAutomaticLocation ? settings.locationMode : .custom
        latitude = settings.latitude
        longitude = settings.longitude
        radiusNm = settings.radiusNm
        refreshInterval = settings.refreshInterval
        rotationInterval = settings.rotationInterval
        mapStyle = settings.mapStyle
    }

    @discardableResult
    mutating func acceptCoordinates(latitude: Double, longitude: Double) -> Bool {
        guard SettingsManager.validLatitude(latitude), SettingsManager.validLongitude(longitude) else { return false }
        self.latitude = latitude
        self.longitude = longitude
        requiresCoordinateEntry = false
        return true
    }

    @discardableResult
    func apply(to settings: SettingsManager) -> Bool {
        guard !requiresCoordinateEntry else { return false }
        settings.locationMode = locationMode
        settings.latitude = latitude
        settings.longitude = longitude
        settings.radiusNm = radiusNm
        settings.refreshInterval = refreshInterval
        settings.rotationInterval = rotationInterval
        settings.mapStyle = mapStyle
        return true
    }
}

@MainActor
public final class LocationSearchViewModel: NSObject, ObservableObject, @preconcurrency MKLocalSearchCompleterDelegate {
    private let completer = MKLocalSearchCompleter()
    
    @Published public var searchQuery = ""
    @Published public var completions: [MKLocalSearchCompletion] = []
    
    private var cancellables = Set<AnyCancellable>()
    
    public override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        
        $searchQuery
            .debounce(for: .seconds(0.3), scheduler: RunLoop.main)
            .sink { [weak self] query in
                guard let self = self else { return }
                if query.isEmpty {
                    self.completions = []
                } else {
                    self.completer.queryFragment = query
                }
            }
            .store(in: &cancellables)
    }
    
    public func selectCompletion(_ completion: MKLocalSearchCompletion, completionHandler: @escaping (CLLocationCoordinate2D?) -> Void) {
        let searchRequest = MKLocalSearch.Request(completion: completion)
        let search = MKLocalSearch(request: searchRequest)
        search.start { response, error in
            guard error == nil, let coordinate = response?.mapItems.first?.placemark.coordinate else {
                completionHandler(nil)
                return
            }
            completionHandler(coordinate)
        }
    }
    
    // MARK: - MKLocalSearchCompleterDelegate
    
    public func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        completions = completer.results
    }
    
    public func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        print("Local search completer failed: \(error.localizedDescription)")
    }
}

public struct SettingsView: View {
    @State private var artworkCacheBytes = 0
    @State private var clearingArtwork = false
    @ObservedObject var settings = SettingsManager.shared
    @StateObject private var searchViewModel = LocationSearchViewModel()
    @State private var draft: SettingsDraft
    @FocusState private var searchFieldFocused: Bool
    
    @State private var latText = ""
    @State private var lonText = ""
    @State private var showSearchList = false
    
    private let presentAsDraftSheet: Bool
    private let allowsAutomaticLocation: Bool
    var onDismiss: (() -> Void)? = nil

    public init(presentAsDraftSheet: Bool = false, allowsAutomaticLocation: Bool = true, onDismiss: (() -> Void)? = nil) {
        self.presentAsDraftSheet = presentAsDraftSheet
        self.allowsAutomaticLocation = allowsAutomaticLocation
        self.onDismiss = onDismiss
        _draft = State(initialValue: SettingsDraft(settings: SettingsManager.shared, allowsAutomaticLocation: allowsAutomaticLocation))
    }

    private var locationModeBinding: Binding<LocationMode> {
        if presentAsDraftSheet {
            return $draft.locationMode
        }
        return $settings.locationMode
    }

    private var latitudeBinding: Binding<Double> {
        if presentAsDraftSheet {
            return $draft.latitude
        }
        return $settings.latitude
    }

    private var longitudeBinding: Binding<Double> {
        if presentAsDraftSheet {
            return $draft.longitude
        }
        return $settings.longitude
    }

    private var radiusBinding: Binding<Int> {
        if presentAsDraftSheet {
            return $draft.radiusNm
        }
        return $settings.radiusNm
    }

    private var refreshIntervalBinding: Binding<Double> {
        if presentAsDraftSheet {
            return $draft.refreshInterval
        }
        return $settings.refreshInterval
    }

    private var rotationIntervalBinding: Binding<Double> {
        if presentAsDraftSheet {
            return $draft.rotationInterval
        }
        return $settings.rotationInterval
    }

    private var mapStyleBinding: Binding<RadarMapStyle> {
        if presentAsDraftSheet {
            return $draft.mapStyle
        }
        return $settings.mapStyle
    }
    
    public var body: some View {
        Group {
            if presentAsDraftSheet {
                nativeSheetBody
            } else {
                customSettingsBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if presentAsDraftSheet {
                draft = SettingsDraft(settings: settings, allowsAutomaticLocation: allowsAutomaticLocation)
            }
            let needsEntry = presentAsDraftSheet && draft.requiresCoordinateEntry
            latText = needsEntry ? "" : String(format: "%.5f", presentAsDraftSheet ? draft.latitude : settings.latitude)
            lonText = needsEntry ? "" : String(format: "%.5f", presentAsDraftSheet ? draft.longitude : settings.longitude)
            searchFieldFocused = presentAsDraftSheet && locationModeBinding.wrappedValue == .custom
        }
        .onChange(of: locationModeBinding.wrappedValue) { _, newValue in
            if presentAsDraftSheet {
                searchFieldFocused = newValue == .custom
            }
        }
        .onDisappear { if !presentAsDraftSheet { commitCoordinates() } }
        .onExitCommand {
            if presentAsDraftSheet {
                onDismiss?()
            }
        }
    }

    private var coordinatesAreValid: Bool {
        guard let latitude = Double(latText), let longitude = Double(lonText) else { return false }
        return SettingsManager.validLatitude(latitude) && SettingsManager.validLongitude(longitude)
    }

    private func commitCoordinates() {
        guard coordinatesAreValid, let latitude = Double(latText), let longitude = Double(lonText) else { return }
        if presentAsDraftSheet {
            draft.acceptCoordinates(latitude: latitude, longitude: longitude)
        } else {
            latitudeBinding.wrappedValue = latitude
            longitudeBinding.wrappedValue = longitude
        }
    }

    @ViewBuilder
    private var locationModeControl: some View {
        if allowsAutomaticLocation {
            Picker("Location Mode", selection: locationModeBinding) {
                Text("Automatic (GPS)").tag(LocationMode.gps)
                Text("Custom Coords").tag(LocationMode.custom)
            }
            .pickerStyle(.segmented)
        } else {
            Text("Choose a fixed location for your screen saver. Automatic location is available in the AirAbove app.")
                .font(.caption)
        }
    }

    private var nativeSheetBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Radar Configuration")
                .font(.title3.weight(.semibold))

            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Radar Location")
                            .font(.headline)

                        locationModeControl

                        if locationModeBinding.wrappedValue == .custom {
                            VStack(alignment: .leading, spacing: 10) {
                                TextField("Search Location", text: $searchViewModel.searchQuery, onEditingChanged: { isEditing in
                                    showSearchList = isEditing || !searchViewModel.searchQuery.isEmpty
                                })
                                .textFieldStyle(.roundedBorder)
                                .focused($searchFieldFocused)

                                if showSearchList && !searchViewModel.completions.isEmpty {
                                    VStack(alignment: .leading, spacing: 0) {
                                        ForEach(searchViewModel.completions.prefix(5), id: \.self) { completion in
                                            Button(action: { selectCompletion(completion) }) {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(completion.title)
                                                        .font(.system(size: 13, weight: .semibold))
                                                    Text(completion.subtitle)
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(.secondary)
                                                }
                                                .padding(.vertical, 6)
                                                .padding(.horizontal, 8)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)

                                            if completion != searchViewModel.completions.prefix(5).last {
                                                Divider()
                                            }
                                        }
                                    }
                                    .background(Color(nsColor: .controlBackgroundColor))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: .separatorColor), lineWidth: 1))
                                }

                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Latitude")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        TextField("−90…90", text: $latText)
                                            .textFieldStyle(.roundedBorder)
                                            .onSubmit { commitCoordinates() }
                                    }

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Longitude")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        TextField("−180…180", text: $lonText)
                                            .textFieldStyle(.roundedBorder)
                                            .onSubmit { commitCoordinates() }
                                    }
                                }
                            }

                            .transition(.opacity)
                            if !coordinatesAreValid {
                                Text("Enter latitude −90…90 and longitude −180…180.")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            if !presentAsDraftSheet {
                                Button("Apply coordinates") { commitCoordinates() }
                                    .disabled(!coordinatesAreValid)
                            }
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Radar Settings")
                            .font(.headline)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Radar Range")
                                Spacer()
                                Text("\(radiusBinding.wrappedValue) NM")
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: Binding(
                                get: { Double(radiusBinding.wrappedValue) },
                                set: { radiusBinding.wrappedValue = Int($0) }
                            ), in: 10...100, step: 5)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Telemetry Update Frequency")
                                Spacer()
                                Text("\(Int(refreshIntervalBinding.wrappedValue)) seconds")
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: refreshIntervalBinding, in: 15...60, step: 5)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Flight Card Rotation Time")
                                Spacer()
                                Text("\(Int(rotationIntervalBinding.wrappedValue)) seconds")
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: rotationIntervalBinding, in: 5...30, step: 1)
                        }
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Map Style")
                            .font(.headline)

                        Picker("Style", selection: mapStyleBinding) {
                            ForEach(RadarMapStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    Divider()
                    HStack {
                        LegalDocumentButton(title: "Privacy", resource: "Privacy")
                        LegalDocumentButton(title: "Licences & credits", resource: "ThirdPartyNotices")
                    }
                    downloadedImageControls
                }
                .padding(.top, 2)
                .padding(.trailing, 2)
                .padding(.bottom, 4)
            }

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    onDismiss?()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)

                Button("OK") {
                    commitCoordinates()
                    draft.apply(to: settings)
                    onDismiss?()
                }
                .disabled(locationModeBinding.wrappedValue == .custom && !coordinatesAreValid)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var downloadedImageControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Downloaded images: \(ByteCountFormatter.string(fromByteCount: Int64(artworkCacheBytes), countStyle: .file)) of 100 MB")
            Button(clearingArtwork ? "Clearing…" : "Clear downloaded images") {
                clearingArtwork = true
                Task {
                    await ArtworkCacheControls.clear()
                    artworkCacheBytes = await BoundedDiskCache.artwork.usageBytes()
                    clearingArtwork = false
                }
            }
            .disabled(clearingArtwork)
            Text("Photos reload as needed. Bundled logos and your settings are kept.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task { artworkCacheBytes = await BoundedDiskCache.artwork.usageBytes() }
    }

    private var customSettingsBody: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack {
                Text("Radar Configurations")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                if !presentAsDraftSheet, let onDismiss = onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark").accessibilityLabel("Close settings")
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 20) {
                    // Section 1: Location settings
                    VStack(alignment: .leading, spacing: 10) {
                        Text("RADAR LOCATION")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.orange.opacity(0.8))
                            .tracking(1.5)
                        
                        locationModeControl

                        if locationModeBinding.wrappedValue == .custom {
                            VStack(alignment: .leading, spacing: 10) {
                                // Search Completer
                                Text("Search Location")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white.opacity(0.7))
                                
                                HStack {
                                    Image(systemName: "magnifyingglass")
                                        .foregroundStyle(.white.opacity(0.5))
                                    TextField("e.g. Heathrow Airport", text: $searchViewModel.searchQuery, onEditingChanged: { isEditing in
                                        showSearchList = isEditing || !searchViewModel.searchQuery.isEmpty
                                    })
                                    .textFieldStyle(.plain)
                                    .foregroundStyle(.white)
                                    .focused($searchFieldFocused)
                                    
                                    if !searchViewModel.searchQuery.isEmpty {
                                        Button(action: {
                                            searchViewModel.searchQuery = ""
                                            showSearchList = false
                                        }) {
                                            Image(systemName: "xmark.circle.fill").accessibilityLabel("Clear location search")
                                                .foregroundStyle(.white.opacity(0.5))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(8)
                                .background(Color.white.opacity(0.08))
                                .clipShape(.rect(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.15), lineWidth: 1))
                                
                                // Autocomplete dropdown results list
                                if showSearchList && !searchViewModel.completions.isEmpty {
                                    VStack(alignment: .leading, spacing: 0) {
                                        ForEach(searchViewModel.completions.prefix(5), id: \.self) { completion in
                                            Button(action: {
                                                selectCompletion(completion)
                                            }) {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(completion.title)
                                                        .font(.system(size: 11, weight: .bold))
                                                        .foregroundStyle(.white)
                                                    Text(completion.subtitle)
                                                        .font(.system(size: 9))
                                                        .foregroundStyle(.white.opacity(0.6))
                                                }
                                                .padding(.vertical, 6)
                                                .padding(.horizontal, 8)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            Divider()
                                                .background(Color.white.opacity(0.1))
                                        }
                                    }
                                    .background(Color(red: 0.12, green: 0.13, blue: 0.16))
                                    .clipShape(.rect(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.1), lineWidth: 1))
                                }
                                
                                // Lat Long TextFields
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Latitude")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white.opacity(0.6))
                                            TextField("−90…90", text: $latText)
                                                .textFieldStyle(.roundedBorder)
                                                .onSubmit { commitCoordinates() }
                                    }
                                    
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Longitude")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white.opacity(0.6))
                                            TextField("−180…180", text: $lonText)
                                                .textFieldStyle(.roundedBorder)
                                                .onSubmit { commitCoordinates() }
                                    }
                                }
                            }
                            .padding(.leading, 4)

                            .transition(.opacity)
                            if !coordinatesAreValid {
                                Text("Enter latitude −90…90 and longitude −180…180.")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            if !presentAsDraftSheet {
                                Button("Apply coordinates") { commitCoordinates() }
                                    .disabled(!coordinatesAreValid)
                            }
                        }
                    }
                    
                    Divider()
                        .background(Color.white.opacity(0.15))
                    
                    // Section 2: Range & Speed configurations
                    VStack(alignment: .leading, spacing: 14) {
                        Text("RADAR SETTINGS")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.orange.opacity(0.8))
                            .tracking(1.5)
                        
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Radar Range")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.8))
                                Spacer()
                                Text("\(radiusBinding.wrappedValue) NM")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.orange)
                            }
                            Slider(value: Binding(
                                get: { Double(radiusBinding.wrappedValue) },
                                set: { radiusBinding.wrappedValue = Int($0) }
                            ), in: 10...100, step: 5)
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Telemetry Update Frequency")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.8))
                                Spacer()
                                Text("\(Int(refreshIntervalBinding.wrappedValue)) seconds")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.orange)
                            }
                            Slider(value: refreshIntervalBinding, in: 15...60, step: 5)
                        }
                        
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Flight Card Rotation Time")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.8))
                                Spacer()
                                Text("\(Int(rotationIntervalBinding.wrappedValue)) seconds")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.orange)
                            }
                            Slider(value: rotationIntervalBinding, in: 5...30, step: 1)
                        }
                    }
                    
                    Divider()
                        .background(Color.white.opacity(0.15))
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Free to use. No account required.")
                        HStack {
                            LegalDocumentButton(title: "Privacy", resource: "Privacy")
                            LegalDocumentButton(title: "Licences & credits", resource: "ThirdPartyNotices")
                        }
                        Text("Flight data downloads directly from ADSB.lol, with adsb.fi as fallback for personal, non-commercial use. Routes come from adsbdb. Photos come from Planespotters.net or Wikimedia Commons. Providers receive your IP address and the requested location, callsign, or aircraft identifier.")
                        HStack {
                            Link("adsb.fi", destination: URL(string: "https://adsb.fi")!)
                            Link("ADSB.lol data", destination: URL(string: "https://www.adsb.lol/docs/open-data/api/")!)
                            Link("ODbL 1.0", destination: URL(string: "https://opendatacommons.org/licenses/odbl/1-0/")!)
                            Link("adsbdb", destination: URL(string: "https://www.adsbdb.com/")!)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    downloadedImageControls

                    // Section 3: Map Style configuration
                    VStack(alignment: .leading, spacing: 10) {
                        Text("MAP STYLE")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.orange.opacity(0.8))
                            .tracking(1.5)
                        
                        Picker("Style", selection: mapStyleBinding) {
                            ForEach(RadarMapStyle.allCases) { style in
                                Text(style.rawValue).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
                .padding(.trailing, 8)
            }

            if presentAsDraftSheet {
                Divider()
                    .background(Color.white.opacity(0.15))
                    .padding(.top, 2)

                HStack(spacing: 10) {
                    Spacer()
                    Button("Cancel") {
                        onDismiss?()
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.white.opacity(0.14))
                    .foregroundStyle(.white)
                    .keyboardShortcut(.cancelAction)

                    Button("OK") {
                        commitCoordinates()
                    draft.apply(to: settings)
                        onDismiss?()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(locationModeBinding.wrappedValue == .custom && !coordinatesAreValid)
                .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .background(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.98))
        .colorScheme(.dark)
    }
    
    private func selectCompletion(_ completion: MKLocalSearchCompletion) {
        searchViewModel.selectCompletion(completion) { coordinate in
            guard let coordinate = coordinate else { return }
            DispatchQueue.main.async {
                if presentAsDraftSheet {
                    draft.locationMode = .custom
                    draft.acceptCoordinates(latitude: coordinate.latitude, longitude: coordinate.longitude)
                } else {
                    settings.locationMode = .custom
                    settings.latitude = coordinate.latitude
                    settings.longitude = coordinate.longitude
                }
                latText = String(format: "%.5f", coordinate.latitude)
                lonText = String(format: "%.5f", coordinate.longitude)
                searchViewModel.searchQuery = ""
                showSearchList = false
            }
        }
    }
}

@MainActor
private struct LegalDocumentButton: View {
    let title: String
    let resource: String
    @State private var isPresented = false

    public var body: some View {
        Button(title) { isPresented = true }
            .sheet(isPresented: $isPresented) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(title).font(.title2.bold())
                    ScrollView {
                        Text(contents).frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    HStack {
                        Spacer()
                        Button("Done") { isPresented = false }.keyboardShortcut(.defaultAction)
                    }
                }
                .padding(24)
                .frame(width: 600, height: 500)
            }
    }

    private var contents: String {
        let bundle = Bundle(for: LocationSearchViewModel.self)
        guard let url = bundle.url(forResource: resource, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "This document could not be loaded."
        }
        return text
    }
}
