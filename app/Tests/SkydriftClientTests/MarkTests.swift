import CoreGraphics
import Foundation
import Testing
@testable import SkydriftClient
@testable import SkydriftCore

@Suite struct MarkTests {
    private let page = CGRect(x: 0, y: 100, width: 1200, height: 700)

    private func shape(_ y: CGFloat, lines: Int = 2, column: CGRect = CGRect(x: 200, y: 0, width: 700, height: 900), page: CGRect? = nil) -> TextMark.Shape {
        .init(all: (0..<lines).map { CGRect(x: 220, y: y + CGFloat($0) * 22, width: 500, height: 20) }, column: column, page: page ?? self.page)
    }

    @Test func notesStandInTheMarginAndNeverOnTheText() {
        let marks: [(text: String?, shape: TextMark.Shape)] = [
            ("Agents sleep between steps", shape(200)), (nil, shape(260)), ("Half the cost", shape(210)), ("A longer note that needs more than one line to say it", shape(215))]
        let notes = NoteLayout.place(marks)
        #expect(notes[1] == nil)
        let frames = notes.compactMap { $0?.frame }
        #expect(frames.count == 3)
        for (i, a) in frames.enumerated() {
            #expect(a.minX >= 900 && page.contains(a))
            for b in frames[(i + 1)...] { #expect(!a.intersects(b)) }
        }
    }

    @Test func withoutRoomOnTheRightTheNoteGoesLeftAndWithoutAnyItIsLeftOut() {
        let tight = CGRect(x: 0, y: 100, width: 920, height: 700)
        #expect(NoteLayout.place([("Note", shape(200, page: tight))])[0].map { $0.frame.maxX <= 200 } == true)
        #expect(NoteLayout.place([("Note", shape(200, column: CGRect(x: 20, y: 0, width: 880, height: 900), page: tight))])[0] == nil)
    }

    @Test func linesOutOfViewAreKeptButNotDrawn() {
        let s = shape(90)  // the first line starts above the page
        #expect(s.lines.count == 2 && s.lines[0].minY == 100)
        let away = s.moved(dx: 0, dy: -500)
        #expect(away.lines.isEmpty && away.all.count == 2 && away.moved(dx: 0, dy: 500) == s)
        #expect(NoteLayout.place([("Note", away)])[0] == nil)
    }

    @Test func marksFollowThePageAndLeaveWithTheirAppOnStopAndWithTime() {
        let m = BuddyModel()
        var kept: [Set<UUID>] = []
        m.onMarks = { kept.append($0) }
        m.frontApp = { 42 }
        let id = UUID()
        func fill() { m.mark(.init(id: id, note: "Note", shape: shape(200), until: BuddyModel.now + 100)) }
        fill()
        m.moveMark(id, to: shape(240))
        #expect(m.marks.first?.shape == shape(240) && m.pace == .ticks)
        m.appActivated(42, own: 1)
        #expect(m.marks.count == 1)
        m.appActivated(43, own: 1)
        #expect(m.marks.isEmpty && kept.last == [])
        fill()
        m.stopAll()
        #expect(m.marks.isEmpty)
        fill()
        m.moveMark(id, to: nil)
        #expect(m.marks.isEmpty)
        fill()
        m.advance(pointer: .zero, now: BuddyModel.now + 101)
        #expect(m.marks.isEmpty)
    }

    @Test func theCommandsParse() {
        func parse(_ verb: String, _ args: [String: JSONValue]) -> Command? {
            if case .command(let c)? = Command.parse(verb: verb, args: args) { return c } else { return nil }
        }
        #expect(parse("highlight", ["text": " half the cost ", "note": ""]) == .highlight(text: "half the cost", note: nil))
        #expect(parse("highlight", ["text": "half the cost", "note": "Result"]) == .highlight(text: "half the cost", note: "Result"))
        #expect(parse("highlight", ["text": "  "]) == nil)
        #expect(parse("open_beside", ["url": "https://excalidraw.com"]) == .openBeside(url: "https://excalidraw.com"))
        #expect(parse("open_beside", ["url": "file:///etc/passwd"]) == nil)
        #expect(CommandParser.parse("highlight \"x\"") == nil)  // only as a structured command
    }
}
