import AppKit
import ApplicationServices

/// Words on a web page, found through Accessibility, which knows where each
/// word stands. The mark keeps asking, so it follows the page as it scrolls.
final class TextMark: @unchecked Sendable {
    let id = UUID()
    let note: String?
    private let spans: [PageWords<AXNode>.Span]
    private let page: AXNode, pid: pid_t

    /// What to draw now, in Quartz global points.
    struct Shape: Equatable {
        /// One per line, also the ones scrolled out of view.
        var all: [CGRect]
        /// The text block the words stand in: notes go beside it.
        var column: CGRect
        var page: CGRect

        /// The lines in view.
        var lines: [CGRect] { all.map { $0.intersection(page) }.filter { !$0.isNull && $0.height > 3 && $0.width > 1 } }

        var hidden: Shape { Shape(all: [], column: column, page: page) }

        func moved(dx: CGFloat, dy: CGFloat) -> Shape {
            Shape(all: all.map { $0.offsetBy(dx: dx, dy: dy) }, column: column.offsetBy(dx: dx, dy: dy), page: page)
        }
    }

    init(spans: [PageWords<AXNode>.Span], page: AXNode, pid: pid_t, note: String?) {
        self.spans = spans
        self.page = page
        self.pid = pid
        self.note = note
    }

    /// Nil once the page or its words are gone.
    func shape() -> Shape? {
        guard let frame = page.frame, frame.width > 1 else { return nil }
        let lines = allLines()
        guard !lines.isEmpty else { return nil }
        // The paragraph around the words; a link or a bold word is only a part of it.
        let block = spans.reduce(CGRect.null) { out, s in out.union(s.piece.parent?.frame ?? .null) }
        let words = lines.reduce(CGRect.null) { $0.union($1) }
        let column = block.isNull || block.width > frame.width * 0.95 ? words : block.union(words)
        return Shape(all: lines, column: column, page: frame)
    }

    /// One quick question that tells whether anything moved.
    func anchor() -> CGRect? {
        spans.first.flatMap { $0.piece.bounds(of: NSRange(location: $0.range.lowerBound, length: 1)) }
    }

    /// Another tab can lie over a page that still answers.
    func isInFront(_ shape: Shape) -> Bool {
        guard let line = shape.lines.first, let hit = AXNode.application(pid: pid).element(at: CGPoint(x: line.midX, y: line.midY)) else { return true }
        guard let over = AXSearch.webArea(above: hit) else { return true }
        return CFEqual(over.element, page.element)
    }

    private func allLines() -> [CGRect] {
        TextLines.join(spans.flatMap { s in TextLines.words(of: s.text, in: s.range).flatMap { word(s.piece, $0) } })
    }

    /// A word broken over two lines has one tall rectangle: then its letters are asked.
    private func word(_ node: AXNode, _ r: NSRange) -> [CGRect] {
        guard let whole = node.bounds(of: r), whole.width > 0.5 else { return [] }
        guard r.length > 1, let one = node.bounds(of: NSRange(location: r.location, length: 1)), one.height > 1,
              whole.height > one.height * 1.6 else { return [whole] }
        return (0..<r.length).compactMap { node.bounds(of: NSRange(location: r.location + $0, length: 1)) }
    }

    func scrollIntoView() { _ = spans.first?.piece.perform("AXScrollToVisible") }
}

extension AXNode {
    /// Where characters of a text element stand, Quartz global points.
    func bounds(of r: NSRange) -> CGRect? {
        var range = CFRange(location: r.location, length: r.length)
        guard let v = AXValueCreate(.cfRange, &range) else { return nil }
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, v, &out) == .success,
              let out, CFGetTypeID(out) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        return AXValueGetValue(out as! AXValue, .cgRect, &rect) ? rect : nil
    }
}

extension AXSearch {
    /// Longest look at the pages of one window, seconds.
    static let wordsBudget = 3.0

    /// The pages in the front window of app `pid`, largest first, and their words.
    static func pageWords(pid: pid_t) -> [(page: AXNode, words: PageWords<AXNode>)] {
        wakeAccessibility(pid: pid)
        let app = AXNode.application(pid: pid)
        guard let front = app.node(kAXFocusedWindowAttribute) ?? app.allWindows.first else { return [] }
        let deadline = Date().addingTimeInterval(wordsBudget)
        return webAreas(in: front).map { ($0, PageWords(pieces(of: $0, until: deadline))) }
    }

    /// Every page a window shows: two in a split view.
    static func webAreas(in window: AXNode) -> [AXNode] {
        var stack = [window], seen = 0
        var out: [(node: AXNode, area: CGFloat)] = []
        while let n = stack.popLast(), seen < 3000 {
            seen += 1
            if n.role == "AXWebArea" {
                let area = n.frame.map { $0.width * $0.height } ?? 0
                if area > 1 { out.append((n, area)) }
            } else {
                stack.append(contentsOf: n.children)
            }
        }
        return out.sorted { $0.area > $1.area }.map(\.node)
    }

    private static func pieces(of page: AXNode, until deadline: Date) -> [(piece: AXNode, text: String)] {
        var out: [(AXNode, String)] = [], stack = [page]
        while let n = stack.popLast(), Date() < deadline {
            guard let v = n.attrs([kAXRoleAttribute, kAXSubroleAttribute, kAXChildrenAttribute]) else { continue }
            let role = v[kAXRoleAttribute] as? String ?? ""
            if isSecure(role: role, subrole: v[kAXSubroleAttribute] as? String ?? "") { continue }
            if role == "AXStaticText" {
                if let text = n.value, !text.isEmpty { out.append((n, text)) }
                continue
            }
            stack.append(contentsOf: (v[kAXChildrenAttribute] as? [AXUIElement] ?? []).map(AXNode.init).reversed())
        }
        return out
    }
}

/// Keeps marks on their words while the page moves. Asks the app off the main thread.
final class MarkFollower: @unchecked Sendable {
    static let interval = 1.0 / 30
    /// Every so many steps all words are asked again, and whether the page is still in front.
    private static let wholeEvery = 20
    /// The same when the quick question has no answer: a page that loads or reflows.
    private static let retryEvery = 5
    private let queue = DispatchQueue(label: "dev.skydrift.marks", qos: .userInteractive)
    private var marks: [TextMark] = []
    private var shown: [UUID: (shape: TextMark.Shape, anchor: CGRect?)] = [:]
    private var timer: DispatchSourceTimer?
    private var step = 0
    /// Marks whose words were not found last time. The second time in a row they go.
    private var missed: Set<UUID> = []

    deinit { timer?.cancel() }

    /// On the main thread: a mark's new place, or nil when it is gone.
    var onMove: ((UUID, TextMark.Shape?) -> Void)?

    func follow(_ mark: TextMark, from shape: TextMark.Shape) {
        queue.async { [self] in
            marks.append(mark)
            shown[mark.id] = (shape, mark.anchor())
            guard timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .milliseconds(5))
            t.setEventHandler { [weak self] in self?.look() }
            timer = t
            t.resume()
        }
    }

    /// Only these are still on screen.
    func keep(_ ids: Set<UUID>) { queue.async { [self] in drop { !ids.contains($0.id) } } }

    private func drop(_ gone: (TextMark) -> Bool) {
        marks.removeAll(where: gone)
        shown = shown.filter { s in marks.contains { $0.id == s.key } }
        missed = missed.filter { id in marks.contains { $0.id == id } }
        if marks.isEmpty {
            timer?.cancel()
            timer = nil
        }
    }

    private func look() {
        step += 1
        for mark in marks {
            guard let last = shown[mark.id] else { continue }
            let anchor = mark.anchor()
            let now: TextMark.Shape?
            if step % Self.wholeEvery != 0, !missed.contains(mark.id), let a = anchor, let b = last.anchor, a.size == b.size {
                now = last.shape.moved(dx: a.minX - b.minX, dy: a.minY - b.minY)
            } else if step % Self.retryEvery == 0 {
                // Hidden while another tab or window lies over it, and back afterwards.
                now = mark.shape().map { mark.isInFront($0) ? $0 : $0.hidden }
                if now == nil, missed.insert(mark.id).inserted { continue }
                if now != nil { missed.remove(mark.id) }
            } else {
                continue
            }
            guard now != last.shape else { continue }
            shown[mark.id] = now.map { ($0, anchor) }
            DispatchQueue.main.async { [weak self] in self?.onMove?(mark.id, now) }
            if now == nil { drop { $0.id == mark.id } }
        }
    }
}
