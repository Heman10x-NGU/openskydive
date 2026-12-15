import AppKit
import FreefallClient

/// The menu-bar icon: the Line inside a 14 pt ring, as a template image that
/// macOS tints. One still image per state.
enum StatusIcon {
    static let size: CGFloat = 18
    private static let ring: CGFloat = 14
    private static let stroke: CGFloat = 1.5

    static func image(_ icon: PillState.Icon) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            NSColor.black.set()
            let inset = (size - ring) / 2 + stroke / 2
            let circle = NSBezierPath(ovalIn: NSRect(x: inset, y: inset, width: ring - stroke, height: ring - stroke))
            circle.lineWidth = stroke
            circle.stroke()
            for line in lines(icon) {
                line.lineWidth = stroke
                line.lineCapStyle = icon == .on ? .round : .butt
                line.lineJoinStyle = .round
                line.stroke()
            }
            if icon == .stopped { NSRect(x: size / 2 - 2, y: size / 2 - 2, width: 4, height: 4).fill() }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func lines(_ icon: PillState.Icon) -> [NSBezierPath] {
        let middle = size / 2
        func path(_ points: [(CGFloat, CGFloat)]) -> NSBezierPath {
            let p = NSBezierPath()
            for (i, at) in points.enumerated() {
                let point = NSPoint(x: at.0, y: middle + at.1)
                if i == 0 { p.move(to: point) } else { p.line(to: point) }
            }
            return p
        }
        switch icon {
        case .off: return [path([(5, 0), (13, 0)])]
        case .on: return [path([(4.75, 0), (6, -2.5), (7.5, 2), (9, -3), (10.5, 2), (12, -2.5), (13.25, 0)])]
        case .confirming: return [path([(4.5, 0), (7.5, 0)]), path([(10.5, 0), (13.5, 0)])]
        case .stopped: return []
        }
    }
}
