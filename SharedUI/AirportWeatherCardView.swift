import SwiftUI
import AirAboveScreensaverCore

public struct AirportWeatherCardView: View {
    let latitude: Double
    let longitude: Double
    var compact = false
    public init(latitude: Double, longitude: Double, compact: Bool = false) {
        self.latitude = latitude
        self.longitude = longitude
        self.compact = compact
    }
    @State private var report: AirportWeather?
    @State private var failed = false
    @State private var loading = true
    @Environment(\.scenePhase) private var scenePhase

    public var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let stale = report.map { context.date.timeIntervalSince($0.observedAt) > 5400 } ?? false
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("AIRPORT WEATHER").tracking(1.5)
                    Spacer(minLength: 4)
                    Image(systemName: "cloud.sun")
                }
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(.orange)
                if let report {
                    Text(report.temperature)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    if !compact {
                    Text(report.conditions).font(.system(size: 11, weight: .medium))
                    Divider().overlay(.white.opacity(0.15))
                    Group {
                        HStack { Text("Wind").foregroundStyle(.white.opacity(0.6)); Spacer(); Text(report.wind) }
                        HStack { Text("Visibility").foregroundStyle(.white.opacity(0.6)); Spacer(); Text(report.visibility) }
                    }
                    }
                    Text("\(report.icaoId) · \(report.observedAt.formatted(date: .omitted, time: .shortened))\(stale ? " · Stale" : "")")
                        .foregroundStyle(stale ? .orange : .white.opacity(0.65))
                    Text(failed ? "Update unavailable · NOAA/AWC" : "NOAA / Aviation Weather Center")
                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
                } else {
                    Text(loading ? "Loading weather…" : "Weather unavailable")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Nearby airport observations")
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(width: 250, alignment: .leading)
            .background(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.85), in: .rect(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 5)
        }
        .task(id: "\(latitude)|\(longitude)|\(scenePhase == .background)") {
            guard Bundle.main.bundleIdentifier != "com.erikferrari.airabove.app" || scenePhase != .background else { return }
            report = nil
            loading = true
            let stations = AirportDatabase.shared.weatherStations(latitude: latitude, longitude: longitude)
            repeat {
                do {
                    let result = try await AirportWeatherClient.shared.fetch(stations: stations, latitude: latitude, longitude: longitude)
                    guard !Task.isCancelled else { return }
                    report = result
                    failed = false
                } catch {
                    guard !Task.isCancelled else { return }
                    failed = true
                    if let old = report, Date().timeIntervalSince(old.observedAt) > 10800 { report = nil }
                }
                loading = false
                do { try await Task.sleep(for: .seconds(600)) } catch { return }
            } while !Task.isCancelled
        }
    }
}
