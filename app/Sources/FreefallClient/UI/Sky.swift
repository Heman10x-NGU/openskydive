import AppKit
import SwiftUI

extension Color {
    /// One color per appearance, from two hex values.
    public init(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(hex: dark, alpha: darkAlpha) : NSColor(hex: light, alpha: lightAlpha)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

/// OpenSkydive's design tokens. Every color, font, radius, spring and timing
/// in the app and its overlays comes from here.
///
/// Verdigris (`live`) means on or in progress, brass (`decide`) means your
/// decision, red (`stop`) means stopped or destructive. Color never carries
/// state alone: the Line's shape and a word always change with it.
public enum Sky {
    public static let panel = Color(light: 0xF4F6F3, dark: 0x14191A)
    public static let ink = Color(light: 0x172021, dark: 0xEEF2EE)
    public static let ink2 = Color(light: 0x4E5A5A, dark: 0xA3B0AD)
    public static let live = Color(light: 0x0B6B5B, dark: 0x62CDB2)
    public static let decide = Color(light: 0x7A5600, dark: 0xE3B95B)
    public static let stop = Color(light: 0xB3261E, dark: 0xFF7A6E)
    /// Text on a `live`, `decide` or `stop` fill.
    public static let onFill = Color(light: 0xFFFFFF, dark: 0x0C1A17)

    /// Borders and dividers: `ink` at 14% / 18%, or 45% with Increase Contrast.
    public static func hairline(increasedContrast: Bool) -> Color {
        Color(light: 0x172021, dark: 0xEEF2EE, lightAlpha: increasedContrast ? 0.45 : 0.14,
              darkAlpha: increasedContrast ? 0.45 : 0.18)
    }

    /// Callouts sit on other apps, so their caption colors ignore the appearance.
    public static let captionPanel = Color(nsColor: NSColor(hex: 0x14191A))
    public static let captionInk = Color(nsColor: NSColor(hex: 0xEEF2EE))

    public static let body = Font.system(size: 13), strong = Font.system(size: 13, weight: .semibold)
    public static let small = Font.system(size: 11), title = Font.system(size: 20, weight: .semibold)
    /// Measured values only: `212 ms`, `64%`, `381 / 595 MB`.
    public static let data = Font.system(size: 11, weight: .medium, design: .monospaced).monospacedDigit()

    /// `body` and `strong` for measuring text before it is drawn.
    static let bodyMetrics = NSFont.systemFont(ofSize: 13)
    static let strongMetrics = NSFont.systemFont(ofSize: 13, weight: .semibold)

    /// How opaque `panel` is over the material.
    public static let panelTint = 0.88
    /// The Line's stroke.
    public static let lineWidth: CGFloat = 1.5

    public enum Radius {
        public static let panel: CGFloat = 10, control: CGFloat = 6
    }

    public enum Space {
        public static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24
    }

    public enum Motion {
        /// The pill changes width.
        public static let pill = Animation.spring(response: 0.28, dampingFraction: 0.86)
        /// Switches and selection.
        public static let control = Animation.spring(response: 0.18, dampingFraction: 0.9)
        /// Brackets close in on a target.
        public static let callout = Animation.easeOut(duration: 0.14)
        /// One pass of the acting sweep, seconds.
        public static let sweep = 1.1
        /// The pill's spring has settled after this many seconds.
        static let pillSettle = 0.4
        public static let waveformInterval = 1.0 / 30
        public static let reducedWaveformInterval = 0.25
        public static let pressedOpacity = 0.7

        public static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
        /// Callouts and answer cards leave with this.
        static func fade(reduced: Bool) -> Animation { .easeOut(duration: reduced ? 0.1 : 0.2) }
    }
}

/// Color presets for teaching callouts. Captions keep their own colors.
public enum OverlayColor: String, CaseIterable, Identifiable, Sendable {
    case cyan, emerald, amber, rose, highContrast

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .cyan: return "Cyan"
        case .emerald: return "Emerald"
        case .amber: return "Amber"
        case .rose: return "Rose"
        case .highContrast: return "High contrast"
        }
    }

    public var hex: UInt32 {
        switch self {
        case .cyan: return 0x4CC9E8
        case .emerald: return 0x3FCF8E
        case .amber: return 0xF0B83A
        case .rose: return 0xFF7C93
        case .highContrast: return 0xFFFFFF
        }
    }

    public var color: Color { Color(nsColor: NSColor(hex: hex)) }
    /// Bracket stroke, points.
    public var stroke: CGFloat { self == .highContrast ? 3 : 2 }
    /// The 1 pt outline around every stroke, so it reads on any app.
    var edge: Color { self == .highContrast ? .black : Sky.captionPanel.opacity(0.6) }
}

/// The material behind floating panels. SwiftUI's own version dims while the
/// window is inactive, and these panels never make the app active.
struct PanelMaterial: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.maskImage = Self.mask(radius) }

    /// Clipping a behind-window material needs a mask image; a layer clip leaves square corners.
    private static func mask(_ r: CGFloat) -> NSImage {
        let side = r * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        return image
    }
}

/// Material, then `panel` at 88%, then a 1 px hairline. Solid with Reduce Transparency.
struct SkySurface: ViewModifier {
    let radius: CGFloat
    let corners: RoundedCornerStyle
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: corners)
        content
            .background {
                if !solid { PanelMaterial(radius: radius) }
                shape.fill(Sky.panel.opacity(solid ? 1 : Sky.panelTint))
            }
            .overlay { shape.strokeBorder(Sky.hairline(increasedContrast: contrast == .increased), lineWidth: 1 / scale) }
    }
}

extension View {
    /// The surface of the pill, the popover and answer cards.
    /// Circular corners make a capsule.
    public func skySurface(radius: CGFloat = Sky.Radius.panel, corners: RoundedCornerStyle = .continuous) -> some View {
        modifier(SkySurface(radius: radius, corners: corners))
    }
}

/// A 1 px divider.
public struct Hairline: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var scale
    public init() {}
    public var body: some View {
        Rectangle().fill(Sky.hairline(increasedContrast: contrast == .increased))
            .frame(height: 1 / scale)
            .accessibilityHidden(true)
    }
}

/// A button with a state-colored fill, or a hairline border when `fill` is nil.
public struct SkyButton: ButtonStyle {
    var fill: Color?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    public init(fill: Color? = nil) { self.fill = fill }

    public func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Sky.Radius.control, style: .continuous)
        configuration.label
            .font(Sky.strong)
            .lineLimit(1)
            .foregroundStyle(fill == nil ? Sky.ink : Sky.onFill)
            .padding(.horizontal, Sky.Space.m)
            .frame(height: 24)
            .background { if let fill { shape.fill(fill) } }
            .overlay { if fill == nil { shape.strokeBorder(Sky.hairline(increasedContrast: contrast == .increased)) } }
            .contentShape(shape)
            .opacity(!enabled ? 0.5 : configuration.isPressed ? Sky.Motion.pressedOpacity : 1)
    }
}
