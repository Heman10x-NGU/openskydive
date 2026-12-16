import AVFoundation
import AppKit
import FreefallCore

/// Answers `ax.query`: the actionable elements of the target app (or, only
/// in a session without a target, the frontmost app) with their frames in
/// screenshot pixels. The brain matches spoken targets ("the search field",
/// "the second result") against these before it pays for a grounding model.
public enum AXSearch {
    static let roles: Set<String> = AXNode.textRoles.union(AXNode.pressRoles).union([
        "AXStaticText", "AXCell", "AXRow", "AXImage", "AXLink", "AXDisclosureTriangle",
    ])

    /// The app AX may read. With a target set, only that target: the process
    /// instance the capture is bound to (pid plus start time) when there is
    /// one, else the target by name, bundle id or pid; nil when it is not
    /// running. Never another app then, not even the frontmost one. Only a
    /// session without a target falls back to the frontmost app (the last one
    /// that was not OpenSkydive).
    public static func app(target: String?, bound: ProcessIdentity? = nil) -> NSRunningApplication? {
        if let t = target {
            if let b = bound {
                guard ProcessIdentity.stillBound(b, current: ProcessIdentity.of(b.pid)) else { return nil }
                return NSRunningApplication(processIdentifier: b.pid)
            }
            return ScreenCapturer.targetProcess(t)
        }
        return Apps.lastNonSelfFrontmostApp.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
    }

    /// Password fields (NSSecureTextField reports role AXTextField with
    /// subrole AXSecureTextField) are never listed, so their values never leave.
    public static func isSecure(role: String, subrole: String) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }

    public static func elements(of a: NSRunningApplication?, mapping: Mapping?) -> (String?, [AXElementInfo]) {
        let s = snapshot(of: a, mapping: mapping)
        return (s.app, s.elements)
    }

    public struct Snapshot: Sendable {
        public var app: String?
        public var elements: [AXElementInfo] = []
        /// Elements are missing: the caps were hit or the app stopped answering.
        public var truncated = false
    }

    public static let elementLimit = 300
    static let nodeLimit = 4000
    /// Total time for one snapshot, seconds.
    static let timeBudget = 1.5

    public static func snapshot(of a: NSRunningApplication?, mapping: Mapping?) -> Snapshot {
        guard let a, let m = mapping else { return Snapshot() }
        wakeAccessibility(pid: a.processIdentifier)
        let deadline = Date().addingTimeInterval(timeBudget)
        let out = collect(roots: AXNode.application(pid: a.processIdentifier).allWindows, mapping: m,
                          read: Self.read, value: { $0.value }, expired: { Date() >= deadline })
        return Snapshot(app: a.localizedName, elements: out.elements, truncated: out.truncated)
    }

    /// Chrome and Electron build their accessibility tree only once a client
    /// asks for it. Done once per process instance.
    static func wakeAccessibility(pid: pid_t) {
        guard let id = ProcessIdentity.of(pid) else { return }
        wakeLock.lock()
        let known = woken.contains(id)
        wakeLock.unlock()
        guard !known else { return }
        // An app that did not answer in time is asked again next time.
        guard AXNode.application(pid: pid).set("AXManualAccessibility", kCFBooleanTrue) != .cannotComplete else { return }
        wakeLock.lock()
        woken.append(id)
        if woken.count > 64 { woken.removeFirst() }
        wakeLock.unlock()
    }
    private static let wakeLock = NSLock()
    nonisolated(unsafe) private static var woken: [ProcessIdentity] = []

    /// What one element reports, without its value: the value is read only
    /// after the secure-field check.
    struct Read<Node> {
        var role = "", subrole = "", title = "", label = "", id = "", placeholder = ""
        var frame: CGRect?
        var children: [Node] = []
    }

    static func read(_ n: AXNode) -> Read<AXNode>? {
        guard let v = n.attrs([kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute,
                               kAXPlaceholderValueAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute]) else { return nil }
        func s(_ k: String) -> String { v[k] as? String ?? "" }
        var r = Read<AXNode>(role: s(kAXRoleAttribute), subrole: s(kAXSubroleAttribute), title: s(kAXTitleAttribute),
                             label: s(kAXDescriptionAttribute), id: s(kAXIdentifierAttribute), placeholder: s(kAXPlaceholderValueAttribute))
        if let p = v[kAXPositionAttribute], let size = v[kAXSizeAttribute] { r.frame = AXNode.rect(position: p, size: size) }
        r.children = (v[kAXChildrenAttribute] as? [AXUIElement] ?? []).map(AXNode.init)
        return r
    }

    /// The walk itself, over any tree, so the caps and the secure-field rule
    /// are testable. `read` returns nil for an element that did not answer.
    static func collect<Node>(roots: [Node], mapping m: Mapping, limit: Int = elementLimit, maxNodes: Int = nodeLimit,
                              read: (Node) -> Read<Node>?, value: (Node) -> String?, expired: () -> Bool = { false })
        -> (elements: [AXElementInfo], truncated: Bool)
    {
        var out: [AXElementInfo] = []
        var truncated = false
        var stack = roots
        var seen = 0
        while let n = stack.last {
            if seen >= maxNodes || out.count >= limit || expired() { return (out, true) }
            stack.removeLast()
            seen += 1
            guard let r = read(n) else { truncated = true; continue }
            if isSecure(role: r.role, subrole: r.subrole) { continue }  // and nothing under it
            if roles.contains(r.role), let f = r.frame, f.width > 1, f.height > 1,
               let p0 = m.toShot(f.minX, f.minY), let p1 = m.toShot(min(f.maxX, m.display.x + m.display.widthPt - 0.5),
                                                                     min(f.maxY, m.display.y + m.display.heightPt - 0.5))
            {
                let text = String((value(n) ?? "").prefix(120))
                if !(r.title.isEmpty && r.label.isEmpty && r.id.isEmpty && r.placeholder.isEmpty && text.isEmpty) {
                    out.append(AXElementInfo(role: r.role, title: r.title.nilIfEmpty, label: r.label.nilIfEmpty, placeholder: r.placeholder.nilIfEmpty,
                                             id: r.id.nilIfEmpty, value: text.nilIfEmpty,
                                             x: p0.x, y: p0.y, w: max(1, p1.x - p0.x), h: max(1, p1.y - p0.y)))
                }
            }
            // Text fields and buttons rarely hold more actionable children.
            if !AXNode.textRoles.contains(r.role) { stack.append(contentsOf: r.children.reversed()) }
        }
        return (out, truncated)
    }

    public static let selectedTextLimit = 400

    /// Clean and cap selected text to `selectedTextLimit` characters; nil when empty.
    public static func cleanSelectedText(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.count > selectedTextLimit else { return trimmed }
        let capped = String(trimmed.prefix(selectedTextLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
        return capped.isEmpty ? nil : capped
    }

    static func focusedSnapshot(role: String, subrole: String, names: [String], identifier: String = "",
                                appName: String = "", readSelectedText: () -> String?) -> FocusedElement {
        let selected = isSecure(role: role, subrole: subrole) ? nil : readSelectedText()
        return FocusedElement(role: role, subrole: subrole, names: names, identifier: identifier,
                              appName: appName, selectedText: selected)
    }

    /// The element with keyboard focus in app `pid`. Blocks on that app for
    /// up to a few `AXNode.messagingTimeout`s: call it off the main thread.
    public static func focusedTextFieldSnapshot(for pid: pid_t) -> FocusedElement {
        wakeAccessibility(pid: pid)
        guard let f = AXNode.application(pid: pid).focused,
              let v = f.attrs([kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                               kAXPlaceholderValueAttribute, kAXIdentifierAttribute])
        else { return .none }
        func s(_ k: String) -> String { v[k] as? String ?? "" }
        let appName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
        return focusedSnapshot(role: s(kAXRoleAttribute), subrole: s(kAXSubroleAttribute),
                               names: [s(kAXTitleAttribute), s(kAXDescriptionAttribute), s(kAXPlaceholderValueAttribute)],
                               identifier: s(kAXIdentifierAttribute), appName: appName,
                               readSelectedText: { f.string(kAXSelectedTextAttribute) })
    }

    /// The app's on-screen window rectangles in frame pixels (the same
    /// rectangles the capture mask keeps), so the brain can check that a
    /// frame shows nothing outside them.
    public static func windowRects(of a: NSRunningApplication?, mapping: Mapping?) -> [[Int]] {
        guard let a, let m = mapping else { return [] }
        return CaptureSource.maskRects(windows: ScreenCapturer.windowBounds(pid: a.processIdentifier), mapping: m)
    }
}

/// What had keyboard focus when an utterance began.
public struct FocusedElement: Equatable, Sendable {
    public var isTextField: Bool
    public var isAddressBar: Bool
    public var role: String
    public var title: String
    public var selectedText: String? = nil
    public static let none = FocusedElement(isTextField: false, isAddressBar: false, role: "", title: "")

    public init(isTextField: Bool, isAddressBar: Bool = false, role: String, title: String, selectedText: String? = nil) {
        self.isTextField = isTextField
        self.isAddressBar = isAddressBar
        self.role = role
        self.title = title
        self.selectedText = selectedText
    }

    private static let omniboxPhrases = [
        "address and search",
        "search or enter website",
        "search or enter address",
        "search or type a url",
        "location bar",
        "url bar",
        "omnibox",
        "smart search field",
    ]

    private static let exactOmniboxLabels: Set<String> = [
        "url",
        "address bar",
        "web address",
    ]

    private static let formFieldExclusions = [
        "email",
        "shipping",
        "billing",
        "street",
        "home",
        "mailing",
        "postal",
        "zip",
        "ip address",
        "mac address",
    ]

    static func detectAddressBar(role: String, subrole: String, names: [String], identifier: String, appName: String) -> Bool {
        if role == "AXSearchField" || subrole == "AXSearchField" { return true }
        guard BrowserApps.isBrowser(appName), role == "AXTextField" || role == "AXComboBox" else { return false }
        let metadata = (names + [identifier]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        // Unlabelled single-line toolbar fields in browsers (e.g. Safari/Dia omnibox)
        // count as address bars, whereas labelled web <input type="text"> fields
        // (e.g. GitHub PR "Title" or form "Email address") remain normal text inputs.
        if metadata.allSatisfy(\.isEmpty) { return true }
        let nonEmpty = metadata.filter { !$0.isEmpty }
        if nonEmpty.contains(where: { field in formFieldExclusions.contains(where: { field.contains($0) }) }) {
            return false
        }
        return nonEmpty.contains { field in
            exactOmniboxLabels.contains(field) || omniboxPhrases.contains(where: { field.contains($0) })
        }
    }

    /// `names` in order of preference; the first non-empty one is the title.
    /// A password field says so in its role, so the brain never treats it as prose.
    init(role: String, subrole: String, names: [String], identifier: String = "", appName: String = "", selectedText: String? = nil) {
        let secure = AXSearch.isSecure(role: role, subrole: subrole)
        let isText = AXNode.textRoles.contains(role) && !secure
        let addressBar = !secure && Self.detectAddressBar(role: role, subrole: subrole, names: names,
                                                          identifier: identifier, appName: appName)
        let cleanedSelection = secure ? nil : AXSearch.cleanSelectedText(selectedText)
        self.init(isTextField: isText, isAddressBar: addressBar, role: secure ? "AXSecureTextField" : role,
                  title: names.first { !$0.isEmpty } ?? "", selectedText: cleanedSelection)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Plays the live agent's voice (PCM16 24 kHz mono chunks) as it streams in.
public final class VoicePlayer {
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)!
    var started = false
    public var onLevel: ((Double) -> Void)?

    public init() {}

    public func play(_ pcm: Data) {
        let n = pcm.count / 2
        guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return }
        buf.frameLength = AVAudioFrameCount(n)
        var samples = [Int16](repeating: 0, count: n)
        _ = samples.withUnsafeMutableBytes { pcm.copyBytes(to: $0) }
        let dst = buf.floatChannelData![0]
        for i in 0..<n { dst[i] = Float(Int16(littleEndian: samples[i])) / 32768 }
        onLevel?(AudioLevel.level(samples))
        if !started {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            do { try engine.start() } catch { return }
            node.play()
            started = true
        }
        node.scheduleBuffer(buf)
    }

    /// Barge-in: drop whatever is still queued.
    public func flush() {
        guard started else { return }
        node.stop()
        node.play()
    }

    public func stop() {
        guard started else { return }
        node.stop()
        engine.stop()
        started = false
    }
}
