import AppKit
import SkydriftClient

/// The menu-bar icon: the dotted mark, as a template image that macOS tints.
/// One still image per state: the pointer alone is off, its wings are on.
enum StatusIcon {
    static let size = CGSize(width: 22, height: 18)
    private static let pitch: CGFloat = 1.6, dot: CGFloat = 1.35

    static func image(_ icon: PillState.Icon) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor.black.set()
            let left = (size.width - CGFloat(DotMark.columns) * pitch) / 2, top = (size.height - CGFloat(DotMark.rows) * pitch) / 2
            for column in 0..<DotMark.columns {
                for row in 0..<DotMark.rows where lit(icon, column, row) {
                    NSBezierPath(ovalIn: NSRect(x: left + (CGFloat(column) + 0.5) * pitch - dot / 2,
                                                y: top + (CGFloat(row) + 0.5) * pitch - dot / 2, width: dot, height: dot)).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func lit(_ icon: PillState.Icon, _ column: Int, _ row: Int) -> Bool {
        let x = abs(column - DotMark.columns / 2)
        switch icon {
        case .off: return x < 3 && DotMark.isLit(column: column, row: row)
        case .on: return DotMark.isLit(column: column, row: row)
        case .confirming: return (3...5).contains(row) && [0, 1, 4, 5].contains(x) && !(x == 1 && row != 4)  // three dots: your turn
        case .stopped: return x <= 2 && (2...6).contains(row)
        }
    }
}
