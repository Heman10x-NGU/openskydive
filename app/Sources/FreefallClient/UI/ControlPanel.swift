import AppKit

/// A floating panel of ours with controls on it: the pill and the popover. It
/// never activates the app. It tells `OwnWindows` where it is, so the agent
/// never presses its own Stop button, and can let one agent click through.
open class ControlPanel: NSPanel {
    let owner: String
    private var yielding = false

    /// `owner` names this surface in `OwnWindows`.
    public init(owner: String, level: NSWindow.Level) {
        self.owner = owner
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        sharingType = .none
        allowsToolTipsWhenApplicationIsInactive = true
    }

    /// Where the controls are, AppKit coordinates. The pill's window is wider
    /// than the pill while it changes size.
    open var controlFrame: CGRect { frame }

    open override var canBecomeMain: Bool { false }

    /// Call after every move, resize, show and hide.
    public func publish() {
        OwnWindows.set(windowNumber, ignoresMouseEvents: isVisible && yielding)
        OwnWindows.setTakingClicks(isVisible && !yielding ? [Displays.toQuartz(controlFrame)] : [], owner: owner)
    }

    func setYielding(_ on: Bool) {
        yielding = on
        ignoresMouseEvents = on
        publish()
    }

    open override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        publish()
    }

    open override func orderFrontRegardless() {
        super.orderFrontRegardless()
        publish()
    }

    open override func setFrame(_ r: NSRect, display: Bool) {
        super.setFrame(r, display: display)
        publish()
    }
}

extension Displays {
    /// AppKit global (bottom-left of the main screen) -> Quartz global (top-left).
    public static func toQuartz(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: CGDisplayBounds(CGMainDisplayID()).height - r.maxY, width: r.width, height: r.height)
    }

    /// Quartz global -> AppKit global. The same flip.
    static func toAppKit(_ r: CGRect) -> CGRect { toQuartz(r) }

    /// The CoreGraphics id of a screen.
    static func id(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }
}
