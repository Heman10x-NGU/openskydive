import CoreGraphics
import Foundation
import Testing
@testable import SkydriftClient

@Suite struct PageWordsTests {
    private func said(_ pieces: [String], _ phrase: String) -> [String] {
        PageWords(pieces.enumerated().map { ($0.offset, $0.element) }).places(of: phrase).map { place in
            place.map { s in String((s.text as NSString).substring(with: NSRange(location: s.range.lowerBound, length: s.range.count))) }.joined(separator: "|")
        }
    }

    @Test func wordsAreFoundAcrossLinksAndLineBreaks() {
        let page = ["We show that ", "always-on agents", " save\n  most of the cost. See ", "[4]", "."]
        #expect(said(page, "always‑on agents save most of the cost") == ["always-on agents|save\n  most of the cost."])
        #expect(said(page, "Show that Always on") == ["show that|always-on"])
    }

    @Test func everyPlaceIsFoundInOrder() {
        #expect(said(["Agents wait. ", "Then agents wait again."], "agents wait").count == 2)
    }

    @Test func ligaturesAndAccentsCount() {
        #expect(said(["An eﬃcient café"], "efficient café") == ["eﬃcient café"])
    }

    @Test func aSlipInTheMiddleOfALongPhraseIsForgiven() {
        let text = "The scheduler batches background work across sessions and cuts the total cost by half in our tests"
        #expect(said([text], "The scheduler batches background work over all sessions and cuts the total cost by half in our tests") == [text])
        #expect(said([text], "The scheduler batches something else").isEmpty)
    }

    @Test func wordsThatAreNotThereAreNotFound() {
        #expect(said(["Nothing here"], "cost").isEmpty && said(["abc"], "ab").isEmpty && said([], "cost").isEmpty)
    }

    @Test func wordsBecomeOneRectanglePerLine() {
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: 20) }
        #expect(TextLines.join([r(500, 10, 40), r(545, 10, 60), r(100, 32, 30), r(135, 32, 50)]) == [r(500, 10, 105), r(100, 32, 85)])
        #expect(TextLines.join([r(0, 0, 0), r(10, 10, 20)]) == [r(10, 10, 20)])  // nothing to see has no size
        #expect(TextLines.join([r(100, 10, 40), r(600, 10, 40)]).count == 2)  // the next column
        let tight = TextLines.join([r(100, 10, 40), r(100, 28, 40)])
        #expect(tight[0].maxY == tight[1].minY)
    }

    @Test func wordsOfAPiece() {
        #expect(TextLines.words(of: "one two  three", in: 4..<14).map(\.location) == [4, 9])
    }
}
