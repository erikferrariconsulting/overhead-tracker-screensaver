import AppKit
import MapKit

public enum MapSnapshotRenderer {
    public static func drawAirports(on snapshot: MKMapSnapshotter.Snapshot, bounds: NSRect) -> NSImage {
        let baseImage = snapshot.image
        let activeAirports = AirportDatabase.shared.projectedAirports(in: snapshot, bounds: bounds)
        return NSImage(size: baseImage.size, flipped: false) { _ in
            baseImage.draw(in: NSRect(origin: .zero, size: baseImage.size))

            for airport in activeAirports {
                let drawPoint = airport.point

                // Draw marker circle
                let markerSize: CGFloat = 20.0
                let markerRect = NSRect(
                    x: drawPoint.x - markerSize / 2,
                    y: drawPoint.y - markerSize / 2,
                    width: markerSize,
                    height: markerSize
                )

                let path = NSBezierPath(ovalIn: markerRect)
                // Premium light blue airport color
                NSColor(red: 0.18, green: 0.58, blue: 0.95, alpha: 0.9).setFill()
                path.fill()

                // Draw a subtle border
                NSColor.white.withAlphaComponent(0.8).setStroke()
                path.lineWidth = 1.5
                path.stroke()

                // Draw airplane symbol inside
                if let airplane = NSImage(systemSymbolName: "airplane", accessibilityDescription: nil) {
                    let tintedAirplane = airplane.tinted(with: .white)
                    let iconSize: CGFloat = 12.0
                    let iconRect = NSRect(
                        x: drawPoint.x - iconSize / 2,
                        y: drawPoint.y - iconSize / 2,
                        width: iconSize,
                        height: iconSize
                    )
                    tintedAirplane.draw(in: iconRect)
                }

                // Draw airport name and code (e.g. "Sydney (YSSY)")
                let text = "\(airport.name) (\(airport.code))"
                let font = NSFont.systemFont(ofSize: 11, weight: .bold)
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor.white,
                    .shadow: {
                        let s = NSShadow()
                        s.shadowColor = NSColor.black
                        s.shadowOffset = NSSize(width: 0, height: -1)
                        s.shadowBlurRadius = 2.0
                        return s
                    }()
                ]

                let size = text.size(withAttributes: attributes)
                let textPoint = NSPoint(
                    x: drawPoint.x - size.width / 2,
                    y: drawPoint.y - markerSize / 2 - size.height - 4
                )

                // Draw a tiny dark background capsule for the text to ensure legibility over any map terrain
                let bgRect = NSRect(
                    x: textPoint.x - 4,
                    y: textPoint.y - 2,
                    width: size.width + 8,
                    height: size.height + 4
                )
                let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 4, yRadius: 4)
                NSColor.black.withAlphaComponent(0.6).setFill()
                bgPath.fill()

                text.draw(at: textPoint, withAttributes: attributes)
            }

            return true
        }
    }

}
