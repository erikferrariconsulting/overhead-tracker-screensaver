import AppKit
import ScreenSaver
import XCTest
import AirAboveScreensaverCore
import AirAboveUI

private func pump(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

private func capture(_ view: NSView, to url: URL) throws {
    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        fatalError("Cannot allocate a bitmap for the hosted view")
    }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Cannot encode the hosted view")
    }
    try png.write(to: url)
}

try MainActor.assumeIsolated {
    _ = XCTestCase.self
    // Loading XCTest selects SettingsManager's isolated test preference suite.
    precondition(NSClassFromString("XCTestCase") != nil)
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let unconfigured = ProcessInfo.processInfo.environment["AIRABOVE_SMOKE_UNCONFIGURED"] == "1"
    SettingsManager.shared.locationMode = unconfigured ? .gps : .custom
    SettingsManager.shared.latitude = -33.8
    SettingsManager.shared.longitude = 151.2
    if let radius = ProcessInfo.processInfo.environment["AIRABOVE_SMOKE_RADIUS_NM"].flatMap(Int.init) {
        SettingsManager.shared.radiusNm = radius
    }
    let products = URL(fileURLWithPath: CommandLine.arguments[1])
    let output = URL(fileURLWithPath: CommandLine.arguments[2])
    guard let bundle = Bundle(url: products.appendingPathComponent("AirAbove.saver")) else {
        fatalError("Missing standalone screensaver")
    }
    try bundle.loadAndReturnError()
    guard let saver = AirAboveCreateSaver(NSRect(x: 0, y: 0, width: 1000, height: 700), !unconfigured) else {
        fatalError("Cannot instantiate the screensaver")
    }
    let window = NSWindow(contentRect: saver.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = saver
    window.orderFront(nil)
    saver.startAnimation()
    pump(2)
    try capture(saver, to: output.appendingPathComponent("preview.png"))

    guard let first = saver.configureSheet else { fatalError("Missing configuration sheet") }
    precondition(saver.configureSheet === first, "The active sheet should be reused")
    window.beginSheet(first)
    pump(0.5)
    guard let content = first.contentView else { fatalError("Missing settings content") }
    try capture(content, to: output.appendingPathComponent("settings.png"))
    window.endSheet(first)
    first.close()
    pump(0.2)
    guard let second = saver.configureSheet, second !== first else {
        fatalError("The closed configuration sheet was not recreated")
    }
    second.close()
    saver.setFrameSize(NSSize(width: 400, height: 240))
    pump(1)
    try capture(saver, to: output.appendingPathComponent("small-preview.png"))
    saver.stopAnimation()
    saver.startAnimation()
    pump(0.3)
    saver.stopAnimation()
    window.close()
    print("Standalone saver loaded; preview and resize rendered; configuration sheet recreated; stop/restart succeeded")
    print("Screenshots: \(output.path)")
}
