import CoreGraphics
import Foundation

/// Which display a window or a request belongs to. Pure, in Quartz global points.
public enum DisplayPicker {
    /// One on-screen window as the window server lists it.
    public struct Window: Equatable, Sendable {
        public var pid: Int32
        public var layer: Int
        public var alpha: Double
        public var frame: CGRect
        public init(pid: Int32, layer: Int, alpha: Double, frame: CGRect) {
            self.pid = pid
            self.layer = layer
            self.alpha = alpha
            self.frame = frame
        }
    }

    /// Smaller windows are tooltips, badges and helpers, not what the user works in.
    static let minSide = 80.0

    /// The display that shows most of `rect`. A tie goes to the first one in
    /// `displays` (the main display). Nil when no display shows any of it.
    public static func owner(of rect: CGRect, displays: [DisplayGeometry]) -> DisplayGeometry? {
        var best: (display: DisplayGeometry, area: Double)?
        for d in displays {
            let shown = rect.intersection(d.rect)
            guard !shown.isNull, shown.width > 0, shown.height > 0 else { continue }
            let area = Double(shown.width * shown.height)
            if area > best?.area ?? 0 { best = (d, area) }
        }
        return best?.display
    }

    /// The window of `pid` the user sees first. `windows` is front to back.
    public static func frontWindow(pid: Int32, windows: [Window]) -> Window? {
        let own = windows.filter { $0.pid == pid && $0.layer == 0 && $0.alpha > 0 }
        return own.first { $0.frame.width >= minSide && $0.frame.height >= minSide } ?? own.first
    }

    /// The display of the window, else the one under the pointer, else the main one.
    public static func target(window: CGRect?, pointer: CGPoint, displays: [DisplayGeometry]) -> DisplayGeometry? {
        window.flatMap { owner(of: $0, displays: displays) }
            ?? displays.first { $0.contains(pointer.x, pointer.y) }
            ?? displays.first
    }

    /// Where a scroll meant for `window` goes: the center of its part on
    /// `display`, else the center of one of that part's quarters, whichever is
    /// the first that `isTarget` accepts (no other app's window on top). The
    /// center when all are covered. Nil when `display` shows none of it.
    public static func scrollPoint(window: CGRect, on display: DisplayGeometry, isTarget: (CGPoint) -> Bool) -> CGPoint? {
        let r = window.intersection(display.rect)
        guard !r.isNull, r.width > 0, r.height > 0 else { return nil }
        func at(_ fx: Double, _ fy: Double) -> CGPoint { CGPoint(x: r.minX + r.width * fx, y: r.minY + r.height * fy) }
        let center = at(0.5, 0.5)
        return [center, at(0.25, 0.25), at(0.75, 0.25), at(0.25, 0.75), at(0.75, 0.75)].first(where: isTarget) ?? center
    }
}

extension DisplayGeometry {
    public var rect: CGRect { CGRect(x: x, y: y, width: widthPt, height: heightPt) }
}

/// Which display capture shows and which one it is moving to. The capturer
/// does what each call returns; nothing here touches ScreenCaptureKit.
public struct DisplaySwitch: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case none
        /// Start a stream for the pending display and report back with this generation.
        case start(generation: Int)
        /// Stop the pending stream; the current display stays.
        case cancel
    }

    private enum Phase { case starting, running, stopped }

    private var phase = Phase.starting
    /// The display whose frames are delivered; nil before the first stream
    /// and after the stream died.
    public private(set) var current: UInt32?
    public private(set) var pending: UInt32?
    /// The requested display `start()` already builds its stream for.
    private var taken: UInt32?
    public private(set) var generation = 0

    public init() {}

    public var isStarting: Bool { phase == .starting }
    public var isStopped: Bool { phase == .stopped }

    /// Move to display `id`. `force` starts over even when capture is already
    /// there, for a display whose geometry changed.
    public mutating func request(_ id: UInt32, force: Bool = false) -> Action {
        switch phase {
        case .stopped:
            return .none
        case .starting:
            pending = id  // start() reads it, or started() follows up
            return .none
        case .running:
            if !force {
                if id == pending || (pending == nil && id == current) { return .none }
                if id == current {
                    generation += 1
                    pending = nil
                    return .cancel
                }
            }
            generation += 1
            pending = id
            return .start(generation: generation)
        }
    }

    /// The display the first stream shows: the last one requested, else `fallback`.
    public mutating func takeStart(fallback: UInt32) -> UInt32 {
        taken = pending ?? fallback
        return taken!
    }

    /// The first stream runs on `id`. A display requested since `takeStart` still wins.
    public mutating func started(on id: UInt32) -> Action {
        guard phase == .starting else { return .none }
        phase = .running
        current = id
        let late = pending.flatMap { $0 == taken || $0 == id ? nil : $0 }
        pending = nil
        return late.map { request($0) } ?? .none
    }

    /// The pending stream delivered its first complete frame. False when that
    /// switch was replaced or cancelled meanwhile.
    public mutating func commit(_ g: Int) -> Bool {
        guard isPending(g) else { return false }
        current = pending
        pending = nil
        return true
    }

    /// The switch did not work out; the current display stays. False when it
    /// was no longer wanted anyway.
    public mutating func fail(_ g: Int) -> Bool {
        guard isPending(g) else { return false }
        pending = nil
        return true
    }

    public func isPending(_ g: Int) -> Bool { phase == .running && pending != nil && generation == g }

    /// The current stream died, so a request for the same display starts a new one.
    public mutating func lost() { current = nil }

    public mutating func stop() {
        phase = .stopped
        generation += 1
        pending = nil
    }
}

/// Notices that the target app's window moved to another display. Two checks
/// in a row must agree, so dragging a window across an edge does not flap.
public struct StrayCheck: Equatable, Sendable {
    private var last: UInt32?

    public init() {}

    /// `home` is the display of the app's front window (nil without one). The
    /// display to move to, or nil to stay.
    public mutating func feed(home: UInt32?, shown: UInt32) -> UInt32? {
        guard let home, home != shown else { last = nil; return nil }
        guard last == home else { last = home; return nil }
        last = nil
        return home
    }
}
