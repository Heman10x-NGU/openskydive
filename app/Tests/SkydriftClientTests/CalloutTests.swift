import AppKit
import Testing
@testable import SkydriftClient
@testable import SkydriftCore

/// Where captions go, and when callouts leave.
@Suite struct CalloutTests {
    let screen = CGRect(x: 0, y: 25, width: 1000, height: 700)
    let size = CGSize(width: 200, height: 30)

    private func place(_ target: CGRect, others: [CGRect] = []) -> CalloutLayout.Caption {
        CalloutLayout.place(size, at: target, visible: screen, others: others)
    }

    @Test func aCaptionGoesAboveThenBelowThenRightThenLeft() {
        #expect(place(CGRect(x: 400, y: 300, width: 80, height: 20)).side == .above)
        #expect(place(CGRect(x: 400, y: 40, width: 80, height: 20)).side == .below)
        // As tall as the screen: no room above or below.
        #expect(place(CGRect(x: 100, y: 30, width: 80, height: 690)).side == .right)
        #expect(place(CGRect(x: 820, y: 30, width: 150, height: 690)).side == .left)
    }

    @Test func theLeaderRunsFromTheCaptionToTheTarget() {
        let t = CGRect(x: 400, y: 300, width: 80, height: 20)
        let c = place(t)
        #expect(c.target == CGPoint(x: 440, y: 300) && c.start == CGPoint(x: 440, y: c.frame.maxY))
        #expect(c.target.y - c.start.y == CalloutLayout.leader)
    }

    @Test func captionsKeepEightPointsFromTheEdges() {
        let area = screen.insetBy(dx: 8, dy: 8)
        for x in stride(from: CGFloat(0), through: 1000, by: 50) {
            for y in stride(from: CGFloat(25), through: 725, by: 50) {
                #expect(area.contains(place(CGRect(x: x, y: y, width: 0, height: 0)).frame))
            }
        }
        // Exactly 8 pt above fits; one point less does not.
        let y = screen.minY + 8 + size.height + CalloutLayout.leader
        #expect(place(CGRect(x: 400, y: y, width: 80, height: 20)).side == .above)
        #expect(place(CGRect(x: 400, y: y - 1, width: 80, height: 20)).side == .below)
    }

    @Test func captionsNeverOverlapEachOther() {
        let target = CGRect(x: 400, y: 300, width: 80, height: 20)
        let all = CalloutLayout.captions(Array(repeating: (size, target), count: 4), visible: screen)
        #expect(all.map(\.side) == [.above, .below, .right, .left])
        for (i, a) in all.enumerated() { for b in all[(i + 1)...] { #expect(!a.frame.intersects(b.frame)) } }
    }

    @Test func captionsKeepOffTheOtherTargets() {
        let lines = (0..<3).map { CGRect(x: 100, y: 200 + CGFloat($0) * 40, width: 300, height: 30) }
        let all = CalloutLayout.captions(lines.map { (size, $0) }, visible: screen)
        for c in all { for t in lines { #expect(!c.frame.intersects(t)) } }
    }

    @Test func aTargetThatFillsTheScreenStillGetsItsCaption() {
        #expect(screen.insetBy(dx: 8, dy: 8).contains(place(screen).frame))
    }

    @Test func longCaptionsWrapToTwoLinesAt260Points() {
        let one = CalloutLayout.size(of: "Save"), long = CalloutLayout.size(of: String(repeating: "word ", count: 60))
        let two = CalloutLayout.size(of: "This caption is long enough to need a second line")
        #expect(one.width < 60 && long.width <= 260 && two.width <= 260)
        #expect(two.height > one.height && long.height == two.height)
    }

    @Test func bracketsShrinkOnSmallTargets() {
        let p = CornerBrackets().path(in: CGRect(x: 0, y: 0, width: 12, height: 12))
        #expect(p.boundingRect == CGRect(x: 0, y: 0, width: 12, height: 12))
        #expect(!p.contains(CGPoint(x: 6, y: 0)))
        #expect(CornerBrackets(spread: 6).path(in: CGRect(x: 0, y: 0, width: 100, height: 50)).boundingRect == CGRect(x: -6, y: -6, width: 112, height: 62))
    }

    @Test func theAnswerCardHangsFromThePillOrStandsOnIt() {
        let top = AnswerCard.area(pill: CGRect(x: 464, y: 31, width: 72, height: 32), visible: screen)
        #expect(top.below && top.rect.minY == 71 && top.rect.midX == 500 && top.rect.maxY == screen.maxY - 8)
        let low = AnswerCard.area(pill: CGRect(x: 900, y: 600, width: 72, height: 32), visible: screen)
        #expect(!low.below && low.rect.maxY == 592 && low.rect.maxX == screen.maxX - 8)
    }

    // MARK: Leaving

    private func ink(_ shape: String = "box", until: Double = .infinity) -> BuddyModel.Ink {
        .init(shape: shape, rect: CGRect(x: 110, y: 110, width: 40, height: 20), until: until)
    }

    @Test func calloutsLeaveWhenTheirWindowMovesOrCloses() {
        let i = ink()
        var targets = CalloutTargets()
        let window = CalloutTargets.Window(number: 7, bounds: CGRect(x: 100, y: 100, width: 500, height: 400))
        let behind = CalloutTargets.Window(number: 8, bounds: CGRect(x: 0, y: 0, width: 900, height: 700))
        #expect(targets.lost([i], now: 0) { [window, behind] }.isEmpty)
        #expect(targets.lost([i], now: 1) { [behind, window] }.isEmpty)  // only the order changed
        #expect(targets.lost([i], now: 1.1) { [] }.isEmpty)  // checked at most 5 times a second
        let moved = CalloutTargets.Window(number: 7, bounds: window.bounds.offsetBy(dx: 3, dy: 0))
        #expect(targets.lost([i], now: 2) { [moved, behind] } == [i.id])
        var closed = CalloutTargets()
        _ = closed.lost([i], now: 0) { [window] }
        #expect(closed.lost([i], now: 1) { [] } == [i.id])
        var desktop = CalloutTargets()
        _ = desktop.lost([i], now: 0) { [] }
        #expect(desktop.lost([i], now: 1) { [window] }.isEmpty)  // it never had a window
    }

    @Test func calloutsLeaveWithTheirAppOnStopAndWithTime() {
        let m = BuddyModel()
        m.frontApp = { 42 }
        func fill() {
            m.draw(ink())
            m.say("The answer")
        }
        fill()
        m.appActivated(42, own: 1)
        m.appActivated(1, own: 1)  // our own window in front changes nothing
        #expect(m.ink.count == 1 && m.bubble != nil)
        m.appActivated(43, own: 1)
        #expect(m.ink.isEmpty && m.bubble?.text == "The answer")
        fill()
        m.stopAll()
        #expect(m.ink.isEmpty && m.bubble == nil)

        let now = BuddyModel.now
        m.draw(ink(until: now + 7))
        m.say("The answer")
        m.advance(pointer: .zero, now: now + 6.9)
        #expect(m.ink.count == 1 && m.bubble != nil)
        m.advance(pointer: .zero, now: now + 7.5)
        #expect(m.ink.isEmpty && m.bubble == nil)
        #expect(m.pace == .rest)  // nothing left to time
    }

    @Test func answerCardSurvivesAppSwitchWhileScreenCalloutsClear() {
        let m = BuddyModel()
        let notesPID: pid_t = 42
        let googleChromePID: pid_t = 99
        m.frontApp = { notesPID }
        m.draw(ink())
        m.say("Opening YouTube")
        #expect(m.ink.count == 1 && m.bubble?.text == "Opening YouTube")

        // Activating Google Chrome clears screen callouts tied to the previous app,
        // while keeping the AnswerCard visible for its word-scaled timer.
        m.appActivated(googleChromePID, own: 1)
        #expect(m.ink.isEmpty)
        #expect(m.bubble?.text == "Opening YouTube")

        // Still clears immediately on stopAll / speechStarted / transcript.
        m.stopAll()
        #expect(m.bubble == nil)
        m.say("Opening YouTube")
        m.appActivated(googleChromePID, own: 1)
        #expect(m.bubble?.text == "Opening YouTube")
        m.speechStarted()
        #expect(m.bubble == nil)
        m.say("Opening YouTube")
        m.appActivated(googleChromePID, own: 1)
        #expect(m.bubble?.text == "Opening YouTube")
        m.transcript("next command")
        #expect(m.bubble == nil)
    }

    @Test func answerCardDurationScalesWithWordCountAndCaps() {
        let short = BuddyModel.Bubble(text: "Done.", style: .say, start: 0)
        #expect(short.duration == BuddyModel.Bubble.lifetime)
        #expect(!short.expired(at: 6.9) && short.expired(at: 7.0))

        let mediumText = Array(repeating: "word", count: 24).joined(separator: " ")
        let medium = BuddyModel.Bubble(text: mediumText, style: .say, start: 0)
        #expect(medium.duration == 10.0)
        #expect(!medium.expired(at: 9.9) && medium.opacity(at: 9.9) == 1)
        #expect(medium.expired(at: 10.0))

        let longText = Array(repeating: "word", count: 80).joined(separator: " ")
        let long = BuddyModel.Bubble(text: longText, style: .say, start: 0)
        #expect(long.duration == BuddyModel.Bubble.maxLifetime)
        #expect(!long.expired(at: 13.9) && long.expired(at: 14.0))
    }

    @Test func answerCardDismissesOnNextUtteranceAndIgnoresBlankText() {
        let m = BuddyModel()
        m.say("   \n  ")
        #expect(m.bubble == nil)

        m.say("First answer.")
        #expect(m.bubble?.text == "First answer.")
        m.speechStarted()
        #expect(m.bubble == nil)

        m.say("Second answer.")
        #expect(m.bubble?.text == "Second answer.")
        m.transcript("open Safari")
        #expect(m.bubble == nil)
    }

    @Test func calloutsAndAnswerCardPlaceCleanlyOnSecondaryDisplay() {
        let secondary = CGRect(x: -1440, y: 25, width: 1440, height: 875)
        let inset = secondary.insetBy(dx: CalloutLayout.margin, dy: CalloutLayout.margin)
        let topPill = CGRect(x: -756, y: 31, width: 72, height: 32)
        let topCard = AnswerCard.area(pill: topPill, visible: secondary)
        #expect(topCard.below && inset.contains(topCard.rect))

        let bottomPill = CGRect(x: -120, y: 800, width: 72, height: 32)
        let bottomCard = AnswerCard.area(pill: bottomPill, visible: secondary)
        #expect(!bottomCard.below && inset.contains(bottomCard.rect))

        let target = CGRect(x: -1430, y: 40, width: 80, height: 24)
        let caption = CalloutLayout.place(size, at: target, visible: secondary, others: [])
        #expect(inset.contains(caption.frame))
    }
}
