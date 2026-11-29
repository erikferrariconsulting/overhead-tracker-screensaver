import Foundation
import AppKit

public struct ScreensaverInstaller {
    public enum InstallError: LocalizedError {
        case bundleNotFound
        case copyFailed(Error)
        case openFailed
        
        public var errorDescription: String? {
            switch self {
            case .bundleNotFound:
                return "Could not locate the embedded screensaver bundle in the app resources."
            case .copyFailed(let error):
                return "Failed to copy screensaver to Downloads: \(error.localizedDescription)"
            case .openFailed:
                return "Failed to open screensaver installer in System Settings."
            }
        }
    }

    public static func install() throws {
        // 1. Locate the embedded .saver bundle
        guard let sourceURL = Bundle.main.url(forResource: "AirAbove", withExtension: "saver") else {
            throw InstallError.bundleNotFound
        }
        
        // 2. Target the user's Downloads directory
        let fileManager = FileManager.default
        guard let downloadsURL = fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            throw InstallError.copyFailed(NSError(domain: "ScreensaverInstaller", code: 1, userInfo: [NSLocalizedDescriptionKey: "Downloads directory not available."]))
        }
        
        // Use a new directory so installation never deletes a user's existing download.
        let stagingURL = downloadsURL.appendingPathComponent("AirAbove-Install-\(UUID().uuidString)", isDirectory: true)
        let destinationURL = stagingURL.appendingPathComponent("AirAbove.saver")
        var handedToInstaller = false
        defer {
            if !handedToInstaller { try? fileManager.removeItem(at: stagingURL) }
        }
        do {
            try fileManager.createDirectory(at: stagingURL, withIntermediateDirectories: false)
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            throw InstallError.copyFailed(error)
        }

        // Preserve signing and quarantine metadata. Public releases must be notarized.
        // 5. Open it to launch macOS system installation
        if !NSWorkspace.shared.open(destinationURL) {
            throw InstallError.openFailed
        }
        handedToInstaller = true
    }

}
