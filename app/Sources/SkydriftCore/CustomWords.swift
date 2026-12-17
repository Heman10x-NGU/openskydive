import Foundation

/// User-defined speech corrections (`misheard = replacement` or `misheard -> replacement`).
/// Pure parsing and sanitization matching the `client.state.custom_words` wire contract:
/// at most 50 entries, non-empty keys and values of at most 80 characters each.
public enum CustomWords {
    public static let maxEntries = 50
    public static let maxLength = 80

    /// Parse multiline raw text into a bounded `[misheard: replacement]` map.
    /// Ignores blank lines, `#` comment lines, and lines without a separator or
    /// with an empty side. Supports `=` and `->` separators.
    public static func parse(_ raw: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let sep = separatorRange(in: trimmed) else { continue }
            let key = cap(String(trimmed[..<sep.lowerBound]))
            let val = cap(String(trimmed[sep.upperBound...]))
            guard !key.isEmpty, !val.isEmpty else { continue }
            if out[key] == nil, out.count >= maxEntries { break }
            out[key] = val
        }
        return out
    }

    /// Enforce wire bounds on an already-parsed dictionary.
    public static func sanitize(_ words: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for key in words.keys.sorted() {
            guard let rawVal = words[key] else { continue }
            let k = cap(key)
            let v = cap(rawVal)
            guard !k.isEmpty, !v.isEmpty else { continue }
            if out[k] == nil, out.count >= maxEntries { break }
            out[k] = v
        }
        return out
    }

    /// Format a dictionary back into deterministic `key = value` lines.
    public static func format(_ words: [String: String]) -> String {
        let clean = sanitize(words)
        return clean.keys.sorted().compactMap { k in clean[k].map { "\(k) = \($0)" } }.joined(separator: "\n")
    }

    private static func separatorRange(in line: String) -> Range<String.Index>? {
        let arrow = line.range(of: "->")
        let equals = line.range(of: "=")
        switch (arrow, equals) {
        case (let a?, let e?): return a.lowerBound <= e.lowerBound ? a : e
        case (let a?, nil): return a
        case (nil, let e?): return e
        case (nil, nil): return nil
        }
    }

    private static func cap(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxLength else { return trimmed }
        return String(trimmed.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
