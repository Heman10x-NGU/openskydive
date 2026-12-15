import AppKit
import Foundation

/// Freefall's own windows as the drive-mode click check sees them. AppKit
/// state lives on the main thread, but commands run on the input queue. The
/// overlay publishes here and the check reads a copy without waiting for main.
public enum OwnWindows {
    private static let lock = NSLock()
    private static var clickThrough: Set<Int> = []
    private static var takingClicks: [String: [CGRect]] = [:]

    /// Record whether window `number` ignores mouse events right now.
    public static func set(_ number: Int, ignoresMouseEvents: Bool) {
        guard number > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        if ignoresMouseEvents { clickThrough.insert(number) } else { clickThrough.remove(number) }
    }

    /// Parts of click-through windows that still take clicks (Quartz global
    /// points), e.g. the overlay's pill, which turns mouse events on as soon
    /// as the pointer reaches it. Each surface registers its own buttons
    /// (Stop, Confirm) under its own `owner` name; an empty list removes them.
    public static func setTakingClicks(_ rects: [CGRect], owner: String = "overlay") {
        lock.lock()
        defer { lock.unlock() }
        takingClicks[owner] = rects.isEmpty ? nil : rects
    }

    /// Give up keyboard focus before the agent types with real key events.
    /// A non-activating panel that is key receives them even though another
    /// app is active, so it is taken off screen and put straight back, which
    /// hands the keyboard back to that app. Returns once that is done.
    public static func resignKeyFocus() {
        onMain {
            guard let app = NSApp, let w = app.keyWindow else { return }
            w.makeFirstResponder(nil)
            if w.styleMask.contains(.nonactivatingPanel) {
                w.orderOut(nil)
                w.orderFrontRegardless()
            }
        }
    }

    public static func snapshot() -> (clickThrough: Set<Int>, takingClicks: [CGRect]) {
        lock.lock()
        defer { lock.unlock() }
        return (clickThrough, takingClicks.values.flatMap { $0 })
    }
}

/// Run `body` on the main thread and wait. Safe from the input queue because
/// nothing on main waits for that queue.
func onMain<T>(_ body: () -> T) -> T {
    Thread.isMainThread ? body() : DispatchQueue.main.sync(execute: body)
}
