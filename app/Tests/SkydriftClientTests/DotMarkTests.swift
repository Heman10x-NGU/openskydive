import Testing
@testable import SkydriftClient

@Suite struct DotMarkTests {
    private func sum(_ mode: DotMark.Mode, columns: [Int], time: Double = 0, loud: Double = 0) -> Double {
        columns.reduce(0) { total, c in
            total + (0..<DotMark.rows).reduce(0) { $0 + DotMark.size(mode, column: c, row: $1, time: time, loudness: { _ in loud }) }
        }
    }

    @Test func theMarkIsTheSameOnBothSides() {
        for c in 0..<DotMark.columns { for r in 0..<DotMark.rows {
            #expect(DotMark.isLit(column: c, row: r) == DotMark.isLit(column: DotMark.columns - 1 - c, row: r))
        } }
        #expect(DotMark.isLit(column: 6, row: 0) && !DotMark.isLit(column: 3, row: 4))
    }

    @Test func aLouderVoiceLiftsTheWingsAndNotThePointer() {
        let wings = [0, 1, 2, 10, 11, 12], pointer = [4, 5, 6, 7, 8]
        #expect(sum(.listening, columns: wings, loud: 0.9) > 2 * sum(.listening, columns: wings, loud: 0))
        #expect(sum(.listening, columns: pointer, loud: 0.9) == sum(.listening, columns: pointer, loud: 0))
    }

    @Test func dotsNeverLeaveTheirPlace() {
        for mode in [DotMark.Mode.resting, .listening, .flying] {
            for step in 0..<90 { for c in 0..<DotMark.columns { for r in 0..<DotMark.rows {
                let size = DotMark.size(mode, column: c, row: r, time: Double(step) / 10, loudness: { _ in 1 })
                #expect(size >= 0 && size <= 1.0001)
            } } }
        }
    }

    /// Idle is most of the day, so it must draw little.
    @Test func atRestItDrawsFewFrames() {
        var time = 600.0, frames = 0
        while time < 660 { time = DotMark.Mode.resting.next(after: time); frames += 1 }
        #expect(frames > 100 && frames < 300)
        #expect(DotMark.Mode.resting.next(after: 603) == 606)
        #expect(DotMark.size(.resting, column: 6, row: 3, time: 603) == DotMark.size(.resting, column: 6, row: 3, time: 605.9))
    }
}
