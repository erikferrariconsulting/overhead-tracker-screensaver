import Foundation

/// Geometry shared by the card and its map connector. Dimensions are points.
public struct FlightCardLayout: Equatable, Sendable {
    public let scale: Double
    public let width: Double
    public let margin: Double
    public let compact: Bool
    public let padding: Double
    public let photoWidth: Double
    public let titleSize: Double

    public init(windowWidth: Double, windowHeight: Double) {
        let availableWidth = max(0, windowWidth.isFinite ? windowWidth : 0)
        let availableHeight = max(0, windowHeight.isFinite ? windowHeight : 0)
        // Tiny System Settings previews use the same design scaled as a unit.
        scale = min(1, min(availableWidth / 720, availableHeight / 560))
        let logicalWidth = availableWidth / max(scale, 0.001)
        let logicalHeight = availableHeight / max(scale, 0.001)
        margin = logicalWidth < 800 ? 20 : 32
        compact = logicalWidth < 1200 || logicalHeight < 760
        let preferredWidth = compact ? min(560, logicalWidth * 0.62) : min(760, logicalWidth * 0.48)
        width = min(max(0, logicalWidth - 2 * margin), max(420, preferredWidth))
        padding = compact ? 20 : 28
        photoWidth = compact ? 156 : 200
        titleSize = compact ? 34 : 48
    }

    public func anchorX(alignedRight: Bool, windowWidth: Double) -> Double {
        alignedRight ? windowWidth - scale * (margin + width / 2) : scale * (margin + width / 2)
    }
}
