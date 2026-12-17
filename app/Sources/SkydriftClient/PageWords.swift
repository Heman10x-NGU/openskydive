import CoreGraphics
import Foundation

/// The readable text of a page as a row of pieces, searchable by what it says.
/// Only letters and digits count: a model copies words well, and spaces, quotes,
/// dashes and line breaks badly.
struct PageWords<Piece> {
    struct Span {
        var piece: Piece
        /// UTF-16 places in the piece's text.
        var range: Range<Int>
        var text: String
    }

    static var shortest: Int { 4 }
    /// A phrase with a slip in its middle is still found by its two ends.
    private static var end: Int { 18 }

    private let pieces: [(piece: Piece, text: String)]
    private let letters: NSString
    /// For each UTF-16 unit of `letters`: its piece, and where it came from.
    private let source: [(piece: Int, from: Int, to: Int)]

    init(_ pieces: [(piece: Piece, text: String)]) {
        var units: [UInt16] = [], source: [(Int, Int, Int)] = []
        for (i, p) in pieces.enumerated() {
            Self.eachLetter(of: p.text) { unit, from, to in
                units.append(unit)
                source.append((i, from, to))
            }
        }
        self.pieces = pieces
        letters = NSString(characters: units, length: units.count)
        self.source = source
    }

    private static func eachLetter(of text: String, _ body: (UInt16, Int, Int) -> Void) {
        var at = 0
        for scalar in text.unicodeScalars {
            let next = at + scalar.utf16.count
            defer { at = next }
            if scalar.isASCII {
                let v = UInt16(scalar.value)
                if (48...57).contains(v) || (97...122).contains(v) { body(v, at, next) } else if (65...90).contains(v) { body(v + 32, at, next) }
            } else if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                // "ﬁ" counts as "fi", an accented letter as itself.
                for u in String(scalar).precomposedStringWithCompatibilityMapping.lowercased().utf16 { body(u, at, next) }
            }
        }
    }

    /// Every place that says `phrase`, in reading order.
    func places(of phrase: String) -> [[Span]] {
        var units: [UInt16] = []
        Self.eachLetter(of: phrase) { u, _, _ in units.append(u) }
        guard units.count >= Self.shortest else { return [] }
        let exact = all(NSString(characters: units, length: units.count))
        if !exact.isEmpty { return exact.map(spans) }
        guard units.count >= Self.end * 2 + 8 else { return [] }
        let head = NSString(characters: units, length: Self.end), tail = NSString(characters: Array(units.suffix(Self.end)), length: Self.end)
        return all(head).compactMap { h in
            let from = NSMaxRange(h), length = min(letters.length - from, units.count * 13 / 10)
            let t = letters.range(of: tail as String, options: .literal, range: NSRange(location: from, length: length))
            return t.location == NSNotFound ? nil : spans(NSRange(location: h.location, length: NSMaxRange(t) - h.location))
        }
    }

    private func all(_ needle: NSString) -> [NSRange] {
        var out: [NSRange] = [], from = 0
        while from < letters.length {
            let r = letters.range(of: needle as String, options: .literal, range: NSRange(location: from, length: letters.length - from))
            if r.location == NSNotFound { break }
            out.append(r)
            from = NSMaxRange(r)
        }
        return out
    }

    private func spans(_ r: NSRange) -> [Span] {
        var out: [(Int, Range<Int>)] = []
        for s in source[r.location..<NSMaxRange(r)] {
            if let last = out.last, last.0 == s.piece { out[out.count - 1].1 = last.1.lowerBound..<s.to } else { out.append((s.piece, s.from..<s.to)) }
        }
        return out.map { i, range in
            // A closing dot or bracket belongs to the words.
            let text = pieces[i].text as NSString
            var end = range.upperBound
            while end < text.length, ".,;:!?)]%”\"".utf16.contains(text.character(at: end)) { end += 1 }
            return Span(piece: pieces[i].piece, range: range.lowerBound..<end, text: pieces[i].text)
        }
    }
}

/// One rectangle per line of text, from the rectangles of its words.
enum TextLines {
    /// UTF-16 ranges of the words of `text` inside `range`.
    static func words(of text: String, in range: Range<Int>) -> [NSRange] {
        let s = text as NSString, end = min(range.upperBound, s.length)
        var out: [NSRange] = [], start: Int?
        for i in range.lowerBound..<max(end, range.lowerBound) {
            let space = UnicodeScalar(s.character(at: i)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
            if space, let from = start { out.append(NSRange(location: from, length: i - from)); start = nil }
            if !space, start == nil { start = i }
        }
        if let from = start { out.append(NSRange(location: from, length: end - from)) }
        return out
    }

    static func join(_ words: [CGRect]) -> [CGRect] {
        var lines: [CGRect] = []
        for w in words where w.width > 0.5 && w.height > 0.5 {
            if let last = lines.last {
                let shared = min(last.maxY, w.maxY) - max(last.minY, w.minY)
                let gap = w.minX - last.maxX
                // The same line unless the text jumped back or to another column.
                if shared >= min(last.height, w.height) / 2, gap > -w.height, gap < max(last.height, w.height) * 3 {
                    lines[lines.count - 1] = last.union(w)
                    continue
                }
            }
            lines.append(w)
        }
        // Line boxes of tight text overlap by a point or two, which would show as a darker strip.
        for i in lines.indices.dropFirst() {
            let over = lines[i - 1].maxY - lines[i].minY
            if over > 0, over < lines[i].height / 2, lines[i].minY > lines[i - 1].minY { lines[i - 1].size.height -= over }
        }
        return lines
    }
}
