import Foundation

public enum MapSnapshotProjection {
    /// Project AppKit's bottom-left snapshot coordinates into a centered SwiftUI
    /// aspect-fill image, including the crop introduced by a resized viewport.
    public static func project(_ point: CGPoint, snapshotSize: CGSize, viewport: CGSize) -> CGPoint {
        guard [snapshotSize.width, snapshotSize.height, viewport.width, viewport.height]
            .allSatisfy({ $0.isFinite && $0 > 0 }) else { return .zero }
        let scale = max(viewport.width / snapshotSize.width, viewport.height / snapshotSize.height)
        return CGPoint(x: point.x * scale - (snapshotSize.width * scale - viewport.width) / 2,
                       y: (snapshotSize.height - point.y) * scale - (snapshotSize.height * scale - viewport.height) / 2)
    }
}
