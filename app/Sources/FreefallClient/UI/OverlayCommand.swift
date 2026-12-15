import Foundation

extension OverlayColor {
    /// The color a short request such as "make the overlay emerald" asks for.
    /// The whole utterance has to be that request; anything else is nil and
    /// goes to the brain.
    public static func requested(in text: String) -> OverlayColor? {
        let words = text.lowercased().split { !$0.isLetter }.joined(separator: " ")
        let colors = (allCases.map { $0.name.lowercased() } + ["cyan"]).joined(separator: "|")
        let pattern = "^(?:please )?(?:(?:make|set|change|switch|turn) )?(?:(?:the|my) )?overlay(?: colou?r)?(?: to)? (\(colors))(?: please)?$"
        guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: words, range: NSRange(words.startIndex..., in: words)),
              let range = Range(match.range(at: 1), in: words) else { return nil }
        return words[range] == "cyan" ? .cyan : allCases.first { $0.name.lowercased() == words[range] }
    }
}
