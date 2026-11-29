import AppKit
import SwiftUI
import MapKit
import Combine
import AirAboveScreensaverCore

@MainActor
public final class ScreensaverViewModel: ObservableObject {
    public init() {}

    public struct SessionStats {
        var uniqueAircraftHexes: Set<String> = []
        var maxCapacity: Int = 0
        var largestAircraftType: String = "None"
        var maxAltitudeFt: Int = 0
        var maxSpeedKt: Int = 0
        var maxDistanceOriginName: String = "None"
        var maxDistanceOriginKm: Double = 0.0
    }

    @Published public var lastUpdated: Date?
    @Published public var isFeedStale = false
    @Published public var isPreviewData = false
    private var freshnessTask: Task<Void, Never>?

    public var canPresentFlights: Bool {
        isPreviewData || lastUpdated.map { (0..<FlightFeedSnapshot.maximumAge).contains(Date().timeIntervalSince($0)) } == true
    }

    public func resetFeed() {
        freshnessTask?.cancel()
        freshnessTask = nil
        lastUpdated = nil
        isFeedStale = false
        isPreviewData = false
        flightTrails = [:]
        state = .loading
    }

    @Published public var feedSource = "ADSB.lol"

    public func accept(_ snapshot: FlightFeedSnapshot) {
        feedSource = snapshot.source
        freshnessTask?.cancel()
        lastUpdated = snapshot.generatedAt
        isFeedStale = snapshot.isStale
        isPreviewData = false
        let timestamp = snapshot.generatedAt
        freshnessTask = Task { [weak self] in
            do {
                let staleAt = timestamp.addingTimeInterval(FlightFeedSnapshot.refreshInterval)
                let expiresAt = timestamp.addingTimeInterval(FlightFeedSnapshot.maximumAge)
                let deadlines = Set(snapshot.flights.compactMap(\.positionUpdatedAt)
                    .map { $0.addingTimeInterval(FlightFeedSnapshot.maximumAge) } + [staleAt, expiresAt]).sorted()
                for deadline in deadlines {
                    try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                    try Task.checkCancellation()
                    guard let self, self.lastUpdated == timestamp else { return }
                    let now = Date()
                    if now >= staleAt { self.isFeedStale = true }
                    if now >= expiresAt {
                        self.flightTrails = [:]
                        self.state = .offline(message: "Current aircraft positions are unavailable. Retrying automatically.")
                        return
                    }
                    if case let .live(flights, index) = self.state {
                        let selectedID = flights.indices.contains(index) ? flights[index].id : nil
                        let remaining = flights.filter { $0.hasUsablePosition(at: now) }
                        let ids = Set(remaining.map(\.id))
                        self.flightTrails = self.flightTrails.filter { ids.contains($0.key) }
                        if remaining.count != flights.count {
                            self.state = remaining.isEmpty ? .noFlights : .live(remaining,
                                index: remaining.firstIndex { $0.id == selectedID } ?? 0)
                        }
                    }
                }
            } catch { /* A newer response or a stopped host superseded this deadline. */ }
        }
    }

    public func feedFailed(message: String) {
        isFeedStale = true
        if !canPresentFlights {
            flightTrails = [:]
            state = .offline(message: message)
        }
    }

    @Published public var state: ScreensaverState = .loading
    @Published public var backgroundImage: NSImage? = nil
    @Published public var mapSnapshot: MKMapSnapshotter.Snapshot? = nil
    @Published public var flightTrails: [String: [CLLocationCoordinate2D]] = [:]
    @Published public var sessionStats = SessionStats()
    public var homeLatitude: Double = FlightFeedClient.defaultHomeLatitude
    public var homeLongitude: Double = FlightFeedClient.defaultHomeLongitude
    public var geofenceRadiusKm: Double = Double(FlightFeedClient.defaultRadiusNm) * 1.852

    public func updateStats(with flights: [Flight]) {
        var stats = sessionStats
        let maxDistanceCircleKm = geofenceRadiusKm

        for flight in flights {
            guard flight.isInsideGeofence(radiusKm: maxDistanceCircleKm) else { continue }

            let hex = flight.hex ?? flight.callsign
            stats.uniqueAircraftHexes.insert(hex)

            let capacity = flight.passengerCapacity
            if capacity > stats.maxCapacity {
                stats.maxCapacity = capacity
                stats.largestAircraftType = flight.aircraftType
            }

            if flight.altitudeFt > stats.maxAltitudeFt {
                stats.maxAltitudeFt = flight.altitudeFt
            }

            if flight.speedKt > stats.maxSpeedKt {
                stats.maxSpeedKt = flight.speedKt
            }

            // Route labels are municipality names; the airport database is keyed
            // by ICAO/IATA codes. Retain the legacy code-in-city fallback.
            let originKey = flight.originAirportLookupKey
            if !originKey.isEmpty {
                if let originCoords = AirportDatabase.shared.airportCoordinates(for: originKey) {
                    let distance = Flight.distanceKm(
                        fromLatitude: homeLatitude,
                        longitude: homeLongitude,
                        toLatitude: originCoords.latitude,
                        longitude: originCoords.longitude
                    )
                    if distance > stats.maxDistanceOriginKm {
                        stats.maxDistanceOriginKm = distance
                        stats.maxDistanceOriginName = AirportDatabase.shared.airportName(for: originKey) ?? flight.originCity
                    }
                }
            }
        }
        self.sessionStats = stats
    }

    public func updateTrails(with flights: [Flight]) {
        var newTrails: [String: [CLLocationCoordinate2D]] = [:]
        for flight in flights {
            guard let lat = flight.latitude, let lon = flight.longitude else { continue }
            let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)

            var existing = flightTrails[flight.id] ?? []
            if let last = existing.last, last.latitude == lat, last.longitude == lon {
                // No-op to avoid duplicates
            } else {
                existing.append(coord)
            }

            if existing.count > 30 {
                existing.removeFirst(existing.count - 30)
            }
            newTrails[flight.id] = existing
        }
        self.flightTrails = newTrails
    }

    public func mapHeadingDegrees(for flight: Flight) -> Double {
        let heading: Double = {
            if let track = flight.track {
                return track
            }

            guard let trail = flightTrails[flight.id], trail.count >= 2,
                  let previous = trail.dropLast().last,
                  let current = trail.last else {
                return 0.0
            }

            return Flight.bearingDegrees(
                fromLatitude: previous.latitude,
                longitude: previous.longitude,
                toLatitude: current.latitude,
                longitude: current.longitude
            )
        }()

        return heading - 90
    }
}

@MainActor
public struct CardOverlayView: View {
    @ObservedObject var viewModel: ScreensaverViewModel
    public init(viewModel: ScreensaverViewModel) { self.viewModel = viewModel }

    public var body: some View {
        switch viewModel.state {
        case .loading:
            LoadingStatusView()
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
        case .locationRequired:
            StatusView(title: "CHOOSE A LOCATION",
                detail: "Open Screen Saver Options to search for a location or enter coordinates. Automatic location is available in the AirAbove app.")
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
        case .noFlights:
            NoFlightsStatusView()
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
        case .offline(let message):
            OfflineStatusView(message: message)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
        case .live(let flights, let index):
            if flights.indices.contains(index) {
                let flight = flights[index]
                let alignToRight = (flight.longitude ?? 0.0) < viewModel.homeLongitude

                GeometryReader { geometry in
                    let layout = FlightCardLayout(windowWidth: geometry.size.width, windowHeight: geometry.size.height)
                    FlightCardView(
                        flight: flight,
                        positionText: "\(index + 1) / \(flights.count)",
                        layout: layout
                    )
                    .scaleEffect(layout.scale)
                    .id(flight.id)
                    .transition(.opacity)
                    .position(x: layout.anchorX(alignedRight: alignToRight, windowWidth: geometry.size.width),
                              y: geometry.size.height / 2)
                }
            } else {
                NoFlightsStatusView()
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
        }
    }
}

public struct MapSnapshotView: View {
    @ObservedObject var viewModel: ScreensaverViewModel
    public init(viewModel: ScreensaverViewModel) { self.viewModel = viewModel }

    public var body: some View {
        GeometryReader { geometry in
            let minDimension = min(geometry.size.width, geometry.size.height)
            ZStack {
                if let bgImage = viewModel.backgroundImage {
                    Image(nsImage: bgImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                } else {
                    Color.black
                }

                // Draw circular geofence ring in the center of the screen
                Circle()
                    .stroke(Color.orange.opacity(0.35), lineWidth: 2)
                    .frame(width: minDimension * 0.72, height: minDimension * 0.72)

                if let mapSnapshot = viewModel.mapSnapshot {
                    let activeId: String? = {
                        if case .live(let flights, let index) = viewModel.state, flights.indices.contains(index) {
                            return flights[index].id
                        }
                        return nil
                    }()

                    // 1. Match the whole trail to the current phase, fading towards its tail.
                    ForEach(Array(viewModel.flightTrails.keys), id: \.self) { flightId in
                         if let trail = viewModel.flightTrails[flightId], trail.count > 1,
                            case .live(let flights, _) = viewModel.state,
                            let flight = flights.first(where: { $0.id == flightId }) {
                             let points = trail.map { coord -> CGPoint in
                                 let pt = mapSnapshot.point(for: coord)
                                 return MapSnapshotProjection.project(pt, snapshotSize: mapSnapshot.image.size, viewport: geometry.size)
                             }

                             let tail = points.first ?? .zero
                             let nose = points.last ?? .zero

                             let startPoint = UnitPoint(
                                 x: geometry.size.width > 0 ? tail.x / geometry.size.width : 0.5,
                                 y: geometry.size.height > 0 ? tail.y / geometry.size.height : 0.5
                             )
                             let endPoint = UnitPoint(
                                 x: geometry.size.width > 0 ? nose.x / geometry.size.width : 0.5,
                                 y: geometry.size.height > 0 ? nose.y / geometry.size.height : 0.5
                             )

                             Path { path in
                                 path.move(to: tail)
                                 // Round only the local corners. Unlike an unconstrained
                                 // spline, these curves stay inside each three-point hull
                                 // and cannot overshoot sparse or uneven position reports.
                                 for index in points.indices.dropFirst().dropLast() {
                                     let previous = points[index - 1]
                                     let corner = points[index]
                                     let next = points[index + 1]
                                     let incoming = hypot(corner.x - previous.x, corner.y - previous.y)
                                     let outgoing = hypot(next.x - corner.x, next.y - corner.y)
                                     guard incoming > 0, outgoing > 0 else { continue }
                                     let radius = min(12, min(incoming, outgoing) * 0.25)
                                     let entry = CGPoint(
                                         x: corner.x + (previous.x - corner.x) * radius / incoming,
                                         y: corner.y + (previous.y - corner.y) * radius / incoming
                                     )
                                     let exit = CGPoint(
                                         x: corner.x + (next.x - corner.x) * radius / outgoing,
                                         y: corner.y + (next.y - corner.y) * radius / outgoing
                                     )
                                     path.addLine(to: entry)
                                     path.addQuadCurve(to: exit, control: corner)
                                 }
                                 // Keep the trail attached to the actual aircraft position.
                                 path.addLine(to: nose)
                             }
                             .stroke(
                                 LinearGradient(
                                     colors: [flight.phaseColor.opacity(0.0), flight.phaseColor.opacity(0.75)],
                                     startPoint: startPoint,
                                     endPoint: endPoint
                                 ),
                                 style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                             )
                         }
                    }

                    // 2. Draw anchor line from the featured plane to the card position (in black/grey).
                    if case .live(let flights, _) = viewModel.state,
                       let activeFlight = flights.first(where: {
                           $0.id == activeId && $0.isInsideGeofence(radiusKm: viewModel.geofenceRadiusKm)
                       }),
                       let lat = activeFlight.latitude, let lon = activeFlight.longitude {
                        let rawPoint = mapSnapshot.point(for: CLLocationCoordinate2D(latitude: lat, longitude: lon))
                        let pt = MapSnapshotProjection.project(rawPoint, snapshotSize: mapSnapshot.image.size, viewport: geometry.size)
                        let projectedY = pt.y
                        let alignToRight = (activeFlight.longitude ?? 0.0) < viewModel.homeLongitude
                        let layout = FlightCardLayout(windowWidth: geometry.size.width, windowHeight: geometry.size.height)
                        let cardAnchorX = layout.anchorX(alignedRight: alignToRight, windowWidth: geometry.size.width)
                        let cardAnchor = CGPoint(x: cardAnchorX, y: geometry.size.height / 2)

                        Path { path in
                            path.move(to: CGPoint(x: pt.x, y: projectedY))
                            path.addLine(to: cardAnchor)
                        }
                        .stroke(
                            Color.black.opacity(0.65),
                            style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                        )
                    }

                    // Draw plane icons oriented to their actual motion when history exists.
                    if case .live(let flights, _) = viewModel.state {
                        ForEach(flights, id: \.id) { flight in
                            if let lat = flight.latitude, let lon = flight.longitude {
                                let rawPoint = mapSnapshot.point(for: CLLocationCoordinate2D(latitude: lat, longitude: lon))
                                let pt = MapSnapshotProjection.project(rawPoint, snapshotSize: mapSnapshot.image.size, viewport: geometry.size)
                                let projectedY = pt.y
                                let isActive = flight.id == activeId && flight.isInsideGeofence(radiusKm: viewModel.geofenceRadiusKm)

                                ZStack {
                                    if isActive {
                                        Circle()
                                            .fill(flight.phaseColor.opacity(0.3))
                                            .frame(width: 32, height: 32)
                                    }

                                    Group {
                                        if flight.isHelicopter {
                                            // Top-down silhouette, nose pointing right like the airplane symbol.
                                            Canvas { context, size in
                                                context.scaleBy(x: size.width / 24, y: size.height / 24)
                                                var body = Path()
                                                body.addEllipse(in: CGRect(x: 10, y: 8, width: 12, height: 8))
                                                body.addRect(CGRect(x: 2, y: 11, width: 11, height: 2))
                                                context.fill(body, with: .color(flight.phaseColor))
                                                var rotors = Path()
                                                rotors.move(to: CGPoint(x: 14, y: 2))
                                                rotors.addLine(to: CGPoint(x: 14, y: 22))
                                                rotors.move(to: CGPoint(x: 5, y: 4))
                                                rotors.addLine(to: CGPoint(x: 23, y: 20))
                                                rotors.move(to: CGPoint(x: 3, y: 8))
                                                rotors.addLine(to: CGPoint(x: 3, y: 16))
                                                context.stroke(rotors, with: .color(flight.phaseColor),
                                                               style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                                            }
                                        } else {
                                            Image(systemName: "airplane")
                                                .resizable()
                                                .scaledToFit()
                                        }
                                    }
                                        .accessibilityLabel(flight.isHelicopter ? "Helicopter" : "Aircraft")
                                        .frame(width: isActive ? 24 : 18, height: isActive ? 24 : 18)
                                        .foregroundStyle(flight.phaseColor)
                                        .rotationEffect(.degrees(viewModel.mapHeadingDegrees(for: flight)))
                                        .shadow(color: .black.opacity(0.5), radius: 2, x: 0, y: 1)

                                    Text(flight.callsign)
                                        .font(.system(size: 10, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(Color.black.opacity(0.65))
                                        .clipShape(.rect(cornerRadius: 3))
                                        .offset(y: isActive ? -22 : -18)
                                }
                                .position(x: pt.x, y: projectedY)
                            }
                        }
                    }
                }

                // Home marker pin in the center (Standard Apple user location blue/white dot)
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.18))
                        .frame(width: 32, height: 32)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 20, height: 20)
                        .shadow(color: Color.black.opacity(0.25), radius: 3, x: 0, y: 1)
                    Circle()
                        .fill(Color.blue)
                        .frame(width: 12, height: 12)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

@MainActor
public struct AirAboveScreensaverRootView: View {
    @ObservedObject var viewModel: ScreensaverViewModel
    public init(viewModel: ScreensaverViewModel) { self.viewModel = viewModel }

    public var body: some View {
        GeometryReader { geometry in
        ZStack {
            MapSnapshotView(viewModel: viewModel)
                .ignoresSafeArea()

            CardOverlayView(viewModel: viewModel)
            FeedStatusView(viewModel: viewModel)

            if shouldShowStats, geometry.size.height >= 680, geometry.size.width >= 720 {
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
        }
        .background(Color.clear)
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
}

public struct SessionStatsCardView: View {
    let stats: ScreensaverViewModel.SessionStats
    var compact = false

    public init(stats: ScreensaverViewModel.SessionStats, compact: Bool = false) {
        self.stats = stats
        self.compact = compact
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("WHILE YOU WERE AWAY")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.orange)
                .tracking(1.5)

            Text("\(stats.uniqueAircraftHexes.count) Aircraft")
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.bottom, 2)

            if !compact {
                Divider()
                    .background(Color.white.opacity(0.15))
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Largest:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: 55, alignment: .leading)
                        Text(stats.largestAircraftType != "None" ? stats.largestAircraftType : "—")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    HStack(spacing: 8) {
                        Text("Highest:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: 55, alignment: .leading)
                        Text(stats.maxAltitudeFt > 0 ? "\(stats.maxAltitudeFt.formatted()) ft" : "—")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    HStack(spacing: 8) {
                        Text("Fastest:")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: 55, alignment: .leading)
                        Text(stats.maxSpeedKt > 0 ? "\(stats.maxSpeedKt) kts" : "—")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    HStack(spacing: 8) {
                        Text("Furthest:")
                            .help("Most distant departure airport among aircraft seen within your radar range this session")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: 55, alignment: .leading)
                        Text(stats.maxDistanceOriginName != "None" ? "\(stats.maxDistanceOriginName)" : "—")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(width: 210)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.35), radius: 10, x: 0, y: 5)
    }
}

extension NSImage {
    public func tinted(with color: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }
}
