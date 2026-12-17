import SwiftUI

/// The Skydrift mark in dots: a pointer whose wings are the bars of a voice
/// level. The same picture as the app icon, alive. Every dot grows and shrinks,
/// so it can drift, listen and fly without ever changing its place.
public enum DotMark {
    public enum Mode: Equatable, Sendable {
        /// Off: a slow light passes over it.
        case resting
        /// The wings follow the microphone.
        case listening
        /// Wind streams past while an action runs.
        case flying

        /// When to draw the frame after the one at `time`. At rest the light passes
        /// and then nothing is drawn until the next one, so an idle app costs almost nothing.
        func next(after time: Double) -> Double {
            guard self == .resting else { return time + Sky.Motion.waveformInterval }
            let start = (time / DotMark.pause).rounded(.down) * DotMark.pause, frame = time + 1.0 / 15
            return frame < start + DotMark.pass + 1.0 / 15 ? frame : start + DotMark.pause
        }
    }

    public static let columns = 13, rows = 9
    /// Seconds from one passing light to the next, and how long each one takes.
    static let pause = 6.0, pass = 1.5
    /// First and last lit row of each column, from the middle outward. Column 3 is the gap.
    static let reach: [ClosedRange<Int>?] = [0...6, 3...7, 6...8, nil, 3...8, 5...8, 7...8]

    public static func isLit(column: Int, row: Int) -> Bool { reach[abs(column - columns / 2)]?.contains(row) == true }

    /// How big a dot is, 0...1. `loudness(age)` is the microphone `age` samples ago.
    static func size(_ mode: Mode, column: Int, row: Int, time: Double, loudness: (Double) -> Double = { _ in 0 }) -> Double {
        let fromMiddle = abs(column - columns / 2), wing = fromMiddle > 3
        let field = 0.16
        guard let lit = reach[fromMiddle] else { return field + (mode == .flying ? wind(column, row, time) * 0.5 : 0) }
        switch mode {
        case .resting:
            guard lit.contains(row) else { return field }
            // A light crosses from the lower left to the upper right, then waits.
            let at = Double(column) + Double(rows - row), light = time.truncatingRemainder(dividingBy: pause) / pass * 34 - 6
            return 0.7 + 0.3 * exp(-pow((at - light) / 2.6, 2))
        case .listening:
            guard wing else { return lit.contains(row) ? 1 : field }
            // Quiet speech leaves the wings low; loud speech lifts them to the top.
            let level = loudness(Double(fromMiddle - 4) * 2), sway = 0.5 + 0.5 * sin(time * 3 - Double(fromMiddle) * 0.9)
            let top = Double(rows) - 1 - (0.6 + 0.5 * sway + level * 8)
            return max(field, min(1, Double(row) - top))
        case .flying:
            guard lit.contains(row) else { return field + wind(column, row, time) * 0.5 }
            guard wing else { return 1 }
            return 0.55 + 0.45 * sin(time * 7 - Double(fromMiddle) * 1.1 + Double(row) * 0.35)
        }
    }

    /// Streaks that run down past the pointer, each column at its own pace.
    private static func wind(_ column: Int, _ row: Int, _ time: Double) -> Double {
        let length = Double(rows + 5), pace = 11 + Double(column * 5 % 7)
        let head = (time * pace + Double(column * 37 % 14)).truncatingRemainder(dividingBy: length)
        let behind = head - Double(row)
        return behind >= 0 && behind < 4 ? 1 - behind / 4 : 0
    }
}

/// Draws the mark. With Reduce Motion on it stands still.
public struct DotMarkView: View {
    let mode: DotMark.Mode
    let color: Color
    let pitch: CGFloat
    let levels: () -> [Double]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ mode: DotMark.Mode, color: Color, pitch: CGFloat = 2.5, levels: @escaping () -> [Double] = { [] }) {
        (self.mode, self.color, self.pitch, self.levels) = (mode, color, pitch, levels)
    }

    public static func size(pitch: CGFloat) -> CGSize {
        CGSize(width: CGFloat(DotMark.columns) * pitch, height: CGFloat(DotMark.rows) * pitch)
    }

    public var body: some View {
        let size = Self.size(pitch: pitch)
        TimelineView(Frames(mode: reduceMotion ? nil : mode)) { timeline in
            Canvas { context, _ in draw(in: context, time: reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate) }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    /// The frames of a mode, or one frame when there is none.
    struct Frames: TimelineSchedule {
        let mode: DotMark.Mode?

        func entries(from start: Date, mode _: TimelineScheduleMode) -> AnySequence<Date> {
            guard let mode else { return AnySequence([start]) }
            return AnySequence(sequence(first: start) { Date(timeIntervalSinceReferenceDate: mode.next(after: $0.timeIntervalSinceReferenceDate)) })
        }
    }

    /// Dots of about the same size share one path: a fill per shade costs far less than one per dot.
    private func draw(in context: GraphicsContext, time: Double) {
        let recent = levels(), shades = 8
        var paths = [Path](repeating: Path(), count: shades + 1)
        for column in 0..<DotMark.columns {
            for row in 0..<DotMark.rows {
                let size = DotMark.size(reduceMotion ? .resting : mode, column: column, row: row, time: reduceMotion ? DotMark.pass * 2 : time,
                                        loudness: { LineGeometry.loudness(recent, age: $0) })
                let d = pitch * CGFloat(0.28 + 0.62 * size)
                paths[Int((size * Double(shades)).rounded())].addEllipse(
                    in: CGRect(x: (CGFloat(column) + 0.5) * pitch - d / 2, y: (CGFloat(row) + 0.5) * pitch - d / 2, width: d, height: d))
            }
        }
        for (i, path) in paths.enumerated() where !path.isEmpty {
            let size = Double(i) / Double(shades)
            context.fill(path, with: .color(color.opacity(0.14 + 0.86 * size * size)))
        }
    }
}
