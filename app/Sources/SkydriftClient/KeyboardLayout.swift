import Carbon
import Foundation
import SkydriftCore

/// Maps characters to virtual key codes for the user's current keyboard
/// layout. Virtual key codes are positions, not letters: on AZERTY, code 0 is
/// "q", so `press cmd+a` must not send code 0 blindly (that would be cmd+q).
///
/// Carbon's input-source calls (`TIS*`, `LMGetKbdType`) trap off the main
/// thread, so only `refresh()` makes them, on main. Lookups from other threads
/// read the cached table. Nothing here may use `DispatchQueue.main.sync`:
/// `Executor.postAll` looks keys up while it holds a lock that main also takes.
public final class KeyboardLayout: NSObject, @unchecked Sendable {
    /// What macOS reports, copied out of the input sources.
    struct Reading {
        var id = ""
        var keys: [String: UInt16] = [:]
        /// Latin keys for a layout without them. Cyrillic, Greek and Hebrew
        /// layouts have no "a", but `cmd+a` still has to work there.
        var asciiKeys: [String: UInt16] = [:]
    }

    public static let shared = KeyboardLayout(read: KeyboardLayout.readCurrent)

    private let read: () -> Reading
    private let lock = NSLock()
    // Guarded by `lock`.
    private var cache: [String: UInt16] = [:]
    private var layoutID = ""
    private var refreshRequested = false
    /// Main thread only.
    private var observing = false

    /// `read` is called on the main thread only.
    init(read: @escaping () -> Reading) {
        self.read = read
        super.init()
    }

    /// Key code that types `char` (lowercase, no modifiers) on the current
    /// layout, or nil when no single key does. The US codes stand in only while
    /// no layout is known: next to a known layout they could name another key.
    public func keyCode(for char: String) -> UInt16? {
        let c = char.lowercased()
        let table = current().keys
        return table.isEmpty ? Keys.codes[c] : table[c]
    }

    /// Resolve a grammar key name: character keys go through the layout,
    /// named keys (return, tab, arrows, F-keys, modifiers) keep their fixed codes.
    public func resolve(_ key: String) -> UInt16? {
        if key.count == 1 { return keyCode(for: key) }
        return Keys.codes[key]
    }

    /// Empty until the layout has been read.
    public var currentLayoutID: String { current().id }

    /// Follow layout changes from now on. Safe to call more than once.
    public func startObserving() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.startObserving() }
            return
        }
        if !observing {
            observing = true
            // AppKit holds distributed notifications back while an app is
            // inactive, and a menu-bar app nearly always is.
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(layoutChanged),
                name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                object: nil, suspensionBehavior: .deliverImmediately)
        }
        refresh()
    }

    @objc private func layoutChanged() { refresh() }

    /// Read the layout again. Off main this only asks main to do it.
    public func refresh() {
        guard Thread.isMainThread else {
            let requested = lock.withLock {
                defer { refreshRequested = true }
                return refreshRequested
            }
            if !requested { DispatchQueue.main.async { self.refresh() } }
            return
        }
        lock.withLock { refreshRequested = false }
        let now = read()  // without the lock, so lookups never wait for Carbon
        let table = now.keys.merging(now.asciiKeys) { own, _ in own }
        lock.withLock { (cache, layoutID) = (table, now.id) }
    }

    /// The cached layout. When there is none, main reads it first and any
    /// other thread asks for it without waiting.
    private func current() -> (keys: [String: UInt16], id: String) {
        let known = lock.withLock { (keys: cache, id: layoutID) }
        guard known.keys.isEmpty else { return known }
        refresh()
        return lock.withLock { (cache, layoutID) }
    }

    // MARK: - Carbon, main thread only

    private static func readCurrent() -> Reading {
        reading(of: TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
                ascii: TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue())
    }

    /// `ascii` is the Latin layout used last, or `source` itself when that is Latin.
    static func reading(of source: TISInputSource?, ascii: TISInputSource?) -> Reading {
        var out = Reading(id: source.map(id(of:)) ?? "", keys: source.map { table(for: $0) } ?? [:])
        guard let ascii, id(of: ascii) != out.id else { return out }
        // With command held, a non-Latin layout types Latin letters in places of
        // its own. They come first: Russian next to AZERTY has cmd+q where
        // AZERTY has "a".
        let own = source.map { table(for: $0, modifiers: UInt32(cmdKey >> 8)) } ?? [:]
        out.asciiKeys = own.merging(table(for: ascii)) { own, _ in own }
        return out
    }

    private static func id(of source: TISInputSource) -> String {
        TISGetInputSourceProperty(source, kTISPropertyInputSourceID).map {
            Unmanaged<CFString>.fromOpaque($0).takeUnretainedValue() as String
        } ?? ""
    }

    private static func table(for source: TISInputSource, modifiers: UInt32 = 0) -> [String: UInt16] {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var out: [String: UInt16] = [:]
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            guard let layout = buf.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for code in UInt16(0)..<UInt16(128) {
                var dead: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var len = 0
                let err = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()),
                                         OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, chars.count, &len, &chars)
                guard err == noErr, len == 1 else { continue }
                let s = String(utf16CodeUnits: chars, count: len).lowercased()
                // Keep the first (lowest) code for a character; skip control chars.
                if out[s] == nil, let u = s.unicodeScalars.first, u.value >= 0x20 { out[s] = code }
            }
        }
        return out
    }
}
