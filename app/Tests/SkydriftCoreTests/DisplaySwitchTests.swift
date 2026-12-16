import CoreGraphics
import Foundation
import Testing
@testable import SkydriftCore

/// The three displays of the Mac this was built on: the Retina main one, one
/// above it at 1x, and one up and to the left at 1x.
enum ThreeDisplays {
    static let d1 = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1710, heightPt: 1112, scale: 2)
    static let d2 = DisplayGeometry(id: 2, x: 807, y: -1080, widthPt: 1920, heightPt: 1080, scale: 1)
    static let d3 = DisplayGeometry(id: 3, x: -1753, y: -1440, widthPt: 2560, heightPt: 1440, scale: 1)
    static let all = [d1, d2, d3]
}

@Suite struct DisplaySwitchTests {
    let d1 = ThreeDisplays.d1, d2 = ThreeDisplays.d2, d3 = ThreeDisplays.d3, all = ThreeDisplays.all

    // MARK: Picking a display

    @Test func theDisplayShowingMostOfTheWindowOwnsIt() {
        func owner(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> UInt32? {
            DisplayPicker.owner(of: CGRect(x: x, y: y, width: w, height: h), displays: all)?.id
        }
        #expect(owner(100, 100, 800, 600) == 1)
        #expect(owner(1000, -900, 800, 600) == 2)
        #expect(owner(-1700, -1400, 1280, 1400) == 3)
        // Across the edge between D1 and D2: the larger part decides, wherever the center or origin is.
        #expect(owner(900, -100, 600, 500) == 1)
        #expect(owner(900, -400, 600, 500) == 2)
        // D3 ends at x = 807, where D2 begins.
        #expect(owner(700, -900, 400, 300) == 2)
        #expect(owner(500, -900, 400, 300) == 3)
        #expect(owner(5000, 5000, 400, 300) == nil)
        #expect(owner(100, 100, 0, 0) == nil)
        #expect(owner(1710, 0, 400, 300) == nil)  // touches D1's edge only
        // An exact tie goes to the first, the main one.
        #expect(owner(900, -200, 400, 400) == 1)
        #expect(DisplayPicker.owner(of: CGRect(x: 0, y: 0, width: 10, height: 10), displays: []) == nil)
    }

    @Test func theFrontWindowIsTheFirstRealOneOfTheApp() {
        func w(_ pid: Int32, _ layer: Int, _ alpha: Double, _ side: Double, _ x: Double) -> DisplayPicker.Window {
            .init(pid: pid, layer: layer, alpha: alpha, frame: CGRect(x: x, y: 0, width: side, height: side))
        }
        let stack = [w(9, 0, 1, 500, 1), w(7, 3, 1, 500, 2), w(7, 0, 0, 500, 3), w(7, 0, 1, 40, 4), w(7, 0, 1, 80, 5), w(7, 0, 1, 900, 6)]
        #expect(DisplayPicker.frontWindow(pid: 7, windows: stack)?.frame.minX == 5)
        #expect(DisplayPicker.frontWindow(pid: 9, windows: stack)?.frame.minX == 1)
        #expect(DisplayPicker.frontWindow(pid: 8, windows: stack) == nil)
        // Only a small one: better than none.
        #expect(DisplayPicker.frontWindow(pid: 7, windows: Array(stack.prefix(4)))?.frame.minX == 4)
        #expect(DisplayPicker.frontWindow(pid: 7, windows: Array(stack.prefix(3))) == nil)
    }

    @Test func withoutAWindowThePointerThenTheMainDisplayDecides() {
        let onD3 = CGRect(x: -1000, y: -1000, width: 500, height: 400)
        let overD2 = CGPoint(x: 1000, y: -500), nowhere = CGPoint(x: 9000, y: 9000)
        #expect(DisplayPicker.target(window: onD3, pointer: overD2, displays: all)?.id == 3)
        #expect(DisplayPicker.target(window: nil, pointer: overD2, displays: all)?.id == 2)
        #expect(DisplayPicker.target(window: CGRect(x: 9000, y: 0, width: 5, height: 5), pointer: overD2, displays: all)?.id == 2)
        #expect(DisplayPicker.target(window: nil, pointer: nowhere, displays: all)?.id == 1)
        #expect(DisplayPicker.target(window: nil, pointer: nowhere, displays: []) == nil)
    }

    @Test func aScrollAimsAtAVisiblePartOfTheWindow() {
        let leftHalf = CGRect(x: -1753, y: -1440, width: 1280, height: 1440)
        #expect(DisplayPicker.scrollPoint(window: leftHalf, on: d3) { _ in true } == CGPoint(x: -1113, y: -720))
        // Its center is covered: the first free quarter, here the top right one.
        let free = DisplayPicker.scrollPoint(window: leftHalf, on: d3) { $0.x > -900 && $0.y < -800 }
        #expect(free == CGPoint(x: -793, y: -1080))
        #expect(DisplayPicker.scrollPoint(window: leftHalf, on: d3) { _ in false } == CGPoint(x: -1113, y: -720))
        // Only the part on the display counts.
        #expect(DisplayPicker.scrollPoint(window: CGRect(x: 1510, y: 100, width: 1000, height: 200), on: d1) { _ in true } == CGPoint(x: 1610, y: 200))
        #expect(DisplayPicker.scrollPoint(window: leftHalf, on: d1) { _ in true } == nil)
    }

    @Test func mappingsRoundTripOnEveryDisplay() {
        for d in all {
            let (w, h) = Mapping.frameSize(widthPt: d.widthPt, heightPt: d.heightPt, scale: d.scale)
            let m = Mapping(shotW: w, shotH: h, display: d)
            for (fx, fy) in [(0.0, 0.0), (0.25, 0.6), (0.5, 0.5), (0.999, 0.999)] {
                let x = d.x + d.widthPt * fx, y = d.y + d.heightPt * fy
                guard let s = m.toShot(x, y) else { Issue.record("\(x),\(y) is not on display \(d.id)"); continue }
                let g = m.toGlobal(Double(s.x), Double(s.y))
                let pixel = d.widthPt / Double(w)  // one frame pixel in points: 2 on D3
                #expect(abs(g.x - x) <= max(1, pixel / 2 + 0.1) && abs(g.y - y) <= max(1, pixel / 2 + 0.1))
                #expect(d.contains(g.x, g.y))
            }
        }
        // D2 and D3 have the same frame size, so the size alone cannot tell them apart.
        #expect(Mapping.frameSize(widthPt: d2.widthPt, heightPt: d2.heightPt, scale: 1) == Mapping.frameSize(widthPt: d3.widthPt, heightPt: d3.heightPt, scale: 1))
    }

    // MARK: Switching

    private func running(on id: UInt32) -> DisplaySwitch {
        var s = DisplaySwitch()
        _ = s.takeStart(fallback: id)
        _ = s.started(on: id)
        return s
    }

    @Test func aRequestIsPendingUntilItsFirstFrame() {
        var s = running(on: 1)
        #expect(s.request(1) == .none)
        #expect(s.request(2) == .start(generation: 1) && s.current == 1 && s.pending == 2)
        #expect(s.request(2) == .none)  // already on its way
        #expect(s.commit(1) && s.current == 2 && s.pending == nil)
        #expect(!s.commit(1) && !s.fail(1))  // once
        #expect(s.request(2) == .none)
    }

    @Test func aFailedSwitchKeepsTheOldDisplay() {
        var s = running(on: 1)
        _ = s.request(2)
        #expect(s.fail(1) && s.current == 1 && s.pending == nil && !s.commit(1))
        #expect(s.request(2) == .start(generation: 2))  // may be tried again
    }

    @Test func theLastOfSeveralRequestsWins() {
        var s = running(on: 1)
        #expect(s.request(2) == .start(generation: 1))
        #expect(s.request(3) == .start(generation: 2))
        #expect(s.request(2) == .start(generation: 3))
        #expect(!s.commit(1) && !s.commit(2) && !s.fail(1) && s.current == 1)
        #expect(s.commit(3) && s.current == 2)
    }

    @Test func goingBackCancelsThePendingSwitch() {
        var s = running(on: 1)
        _ = s.request(2)
        #expect(s.request(1) == .cancel && s.pending == nil)
        #expect(!s.commit(1) && s.current == 1)
        #expect(s.request(1) == .none)
    }

    @Test func forceStartsOverOnTheSameDisplay() {
        var s = running(on: 1)
        #expect(s.request(1, force: true) == .start(generation: 1))
        #expect(s.request(1, force: true) == .start(generation: 2))
        #expect(!s.commit(1) && s.commit(2) && s.current == 1)
    }

    @Test func stopEndsAPendingSwitch() {
        var s = running(on: 1)
        _ = s.request(2)
        s.stop()
        #expect(s.isStopped && !s.isPending(1) && !s.commit(1) && !s.fail(1) && s.request(3, force: true) == .none)
        var early = DisplaySwitch()
        early.stop()
        #expect(early.started(on: 1) == .none && early.isStopped)
    }

    @Test func aRequestDuringTheStartWins() {
        // Before start() picks its display: it starts there at once.
        var s = DisplaySwitch()
        #expect(s.isStarting && s.request(2) == .none && s.request(3) == .none)
        #expect(s.takeStart(fallback: 1) == 3 && s.started(on: 3) == .none && s.current == 3 && s.pending == nil)
        // Afterwards: a second stream follows.
        var t = DisplaySwitch()
        #expect(t.takeStart(fallback: 1) == 1 && t.request(2) == .none)
        #expect(t.started(on: 1) == .start(generation: 1) && t.current == 1 && t.pending == 2)
        #expect(t.commit(1) && t.current == 2)
        // There and back: nothing left to do.
        var u = DisplaySwitch()
        _ = u.takeStart(fallback: 1)
        _ = u.request(2)
        _ = u.request(1)
        #expect(u.started(on: 1) == .none && u.pending == nil)
    }

    @Test func aDeadStreamCanBeStartedAgainOnItsDisplay() {
        var s = running(on: 1)
        s.lost()
        #expect(s.current == nil && s.request(1) == .start(generation: 1) && s.commit(1) && s.current == 1)
    }

    @Test func aWindowMustStayOnAnotherDisplayForTwoChecks() {
        var c = StrayCheck()
        #expect(c.feed(home: 2, shown: 1) == nil)
        #expect(c.feed(home: 2, shown: 1) == 2)
        #expect(c.feed(home: 2, shown: 1) == nil)  // counts anew
        // Dragged across and back, or closed in between: no switch.
        #expect(c.feed(home: 1, shown: 1) == nil)
        #expect(c.feed(home: 2, shown: 1) == nil)
        #expect(c.feed(home: nil, shown: 1) == nil)
        #expect(c.feed(home: 2, shown: 1) == nil)
        #expect(c.feed(home: 3, shown: 1) == nil)  // not the same display twice
        #expect(c.feed(home: 3, shown: 1) == 3)
    }

    // MARK: Wire

    @Test func theNewFieldsAreOptionalOnTheWire() throws {
        let old = try JSONDecoder().decode(CommandsEvent.self, from: Data(#"{"cmds":[{"cmd_id":"a","line":"scroll 1 2 0 3"}]}"#.utf8))
        #expect(old.cmds[0].anchor == nil)
        let new = try JSONDecoder().decode(CommandsEvent.self, from: Data(#"{"cmds":[{"cmd_id":"a","line":"scroll 1 2 0 3","anchor":"window"}]}"#.utf8))
        #expect(new.cmds[0].anchor == "window")
        let ink = try JSONDecoder().decode(InkDraw.self, from: Data(#"{"shape":"box","params":{},"frame_seq":7}"#.utf8))
        #expect(ink.frame_seq == 7)
        #expect(try JSONDecoder().decode(InkDraw.self, from: Data(#"{"shape":"box","params":{}}"#.utf8)).frame_seq == nil)

        let ax = AXResult(queryID: "q", app: nil, elements: [], display: 3)
        #expect(try JSONValue.from(ax)["display"]?.double == 3)
        #expect(try JSONDecoder().decode(AXResult.self, from: JSONEncoder().encode(ax)) == ax)
        #expect(try JSONDecoder().decode(AXResult.self, from: Data(#"{"query_id":"q","elements":[]}"#.utf8)).display == nil)
        let text = InputTextFinal(text: "hi", focusedIsText: false, focusedRole: "", appName: "Dia", display: 3)
        #expect(try JSONValue.from(text)["display"]?.double == 3)
    }
}
