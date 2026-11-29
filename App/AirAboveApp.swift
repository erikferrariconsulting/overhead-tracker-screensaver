import SwiftUI
import AirAboveScreensaverCore

@main
struct AirAboveApp: App {
    var body: some Scene {
        WindowGroup {
            MainView()
                .frame(minWidth: 720, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
    }
}
