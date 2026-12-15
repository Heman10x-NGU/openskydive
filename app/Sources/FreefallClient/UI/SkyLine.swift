import SwiftUI

/// The Line: one horizontal stroke that carries state on every surface.
public enum LineShape: Equatable, Sendable {
    case flat
    /// Follows the microphone.
    case ripple
    /// A segment travels along it while an action runs.
    case sweep
    /// In two halves, waiting for an answer; `remaining` (0...1) drains away.
    case broken(remaining: Double)
    /// Ends in a small square: stopped.
    case squareEnd
    /// Filled up to a fraction, for downloads.
    case progress(Double)

    var moves: Bool { self == .ripple || self == .sweep }
}

/// The Line's geometry, apart from drawing so it can be tested.
enum LineGeometry {
    static let points = 24
    static let segment: CGFloat = 24
    static let gap: CGFloat = 6
    static let square: CGFloat = 6

    /// One point per recent loudness sample, alternating above and below the
    /// middle. Silence is a straight line.
    static func ripple(_ levels: [Double], in size: CGSize) -> [CGPoint] {
        let recent = Array(levels.suffix(points))
        let samples = Array(repeating: 0, count: points - recent.count) + recent
        let reach = (size.height - Sky.lineWidth) / 2
        return samples.enumerated().map { i, level in
            let side: CGFloat = i.isMultiple(of: 2) ? -1 : 1
            return CGPoint(x: size.width * CGFloat(i) / CGFloat(points - 1),
                           y: size.height / 2 + side * reach * CGFloat(min(1, max(0, level))))
        }
    }

    /// Start and end of the travelling segment, clipped to the line.
    static func sweep(phase: Double, width: CGFloat) -> ClosedRange<CGFloat> {
        let start = CGFloat(phase) * (width + segment) - segment
        return max(0, start)...max(0, min(width, start + segment))
    }

    /// What is left of the two halves, left to right.
    static func broken(remaining: Double, width: CGFloat) -> [ClosedRange<CGFloat>] {
        let end = width * CGFloat(min(1, max(0, remaining)))
        let (a, b) = ((width - gap) / 2, (width + gap) / 2)
        return [0...min(a, end), b...max(b, end)].filter { $0.lowerBound < $0.upperBound }
    }
}

/// Draws the Line. It animates only while it ripples or sweeps.
public struct SkyLine: View {
    let shape: LineShape
    let color: Color
    /// Recent loudness, oldest first, read at every frame.
    let levels: () -> [Double]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ shape: LineShape, color: Color, levels: @escaping () -> [Double] = { [] }) {
        self.shape = shape
        self.color = color
        self.levels = levels
    }

    public var body: some View {
        Group {
            if reduceMotion {
                TimelineView(.animation(minimumInterval: Sky.Motion.reducedWaveformInterval, paused: shape != .ripple)) { _ in
                    Canvas { context, size in draw(in: context, size: size, time: 0) }
                }
            } else {
                TimelineView(.animation(minimumInterval: Sky.Motion.waveformInterval, paused: !shape.moves)) { timeline in
                    Canvas { context, size in draw(in: context, size: size, time: timeline.date.timeIntervalSinceReferenceDate) }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext, size: CGSize, time: Double) {
        let y = size.height / 2
        func stroke(_ range: ClosedRange<CGFloat>, _ color: Color, dash: [CGFloat] = []) {
            var path = Path()
            path.move(to: CGPoint(x: range.lowerBound, y: y))
            path.addLine(to: CGPoint(x: range.upperBound, y: y))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: Sky.lineWidth, dash: dash))
        }
        let track = Sky.ink2.opacity(0.35)
        switch shape {
        case .flat:
            stroke(0...size.width, color)
        case .ripple where reduceMotion:
            stroke(0...size.width, track)
            stroke(0...size.width * CGFloat(levels().last ?? 0), color)
        case .ripple:
            context.stroke(Self.curve(LineGeometry.ripple(levels(), in: size)), with: .color(color),
                           style: StrokeStyle(lineWidth: Sky.lineWidth, lineCap: .round, lineJoin: .round))
        case .sweep where reduceMotion:
            stroke(0...size.width, color, dash: [4, 3])
        case .sweep:
            stroke(0...size.width, track)
            let phase = time.truncatingRemainder(dividingBy: Sky.Motion.sweep) / Sky.Motion.sweep
            stroke(LineGeometry.sweep(phase: phase, width: size.width), color)
        case .broken(let remaining):
            LineGeometry.broken(remaining: 1, width: size.width).forEach { stroke($0, track) }
            LineGeometry.broken(remaining: remaining, width: size.width).forEach { stroke($0, color) }
        case .squareEnd:
            let side = LineGeometry.square
            stroke(0...max(0, size.width - side), color)
            context.fill(Path(CGRect(x: size.width - side, y: y - side / 2, width: side, height: side)), with: .color(color))
        case .progress(let done):
            stroke(0...size.width, track)
            stroke(0...size.width * CGFloat(min(1, max(0, done))), color)
        }
    }

    /// One smooth path through the points.
    static func curve(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for (a, b) in zip(points, points.dropFirst()) {
            let middle = (a.x + b.x) / 2
            path.addCurve(to: b, control1: CGPoint(x: middle, y: a.y), control2: CGPoint(x: middle, y: b.y))
        }
        return path
    }
}
