import AppKit
import SwiftUI

/// What the pill shows. Everything about a state (size, Line, words) is here,
/// so the pill, the popover and the menu-bar icon cannot disagree.
public enum PillState: Equatable {
    case idle
    /// On, but the voice model or the microphone is not ready yet.
    case preparing(String)
    case listening
    /// A request was understood and nothing has acted on it yet.
    case heard(String)
    case acting(String)
    case confirm(ConfirmPrompt)
    /// "Stopped", or why OpenSkydive stopped by itself.
    case stopped(String)
    /// The user took the mouse or keyboard.
    case control

    static let height: CGFloat = 32
    static let confirmSize = CGSize(width: 360, height: 64)
    static let widest: CGFloat = 360

    /// Room around the text: side padding, the Line, and the gaps.
    enum Layout {
        static let padding = Sky.Space.m
        static let gap = Sky.Space.s
        static let idleLine: CGFloat = 48
        static let voiceLine: CGFloat = 52
        static let line: CGFloat = 24
        static let actingLine: CGFloat = 40
        static let stopButton: CGFloat = 24
    }

    public var size: CGSize {
        func fit(_ text: String, line: CGFloat, extra: CGFloat = 0, in range: ClosedRange<CGFloat>) -> CGSize {
            let needed = Layout.padding * 2 + line + Layout.gap + Self.width(of: text) + extra
            return CGSize(width: min(range.upperBound, max(range.lowerBound, needed.rounded(.up))), height: Self.height)
        }
        switch self {
        case .idle: return CGSize(width: 72, height: Self.height)
        case .listening: return CGSize(width: 148, height: Self.height)
        case .preparing(let text): return fit(text, line: Layout.line, in: 148...Self.widest)
        case .heard(let text): return fit(text, line: Layout.line, in: 220...Self.widest)
        case .acting(let text): return fit(text, line: Layout.actingLine, extra: Layout.gap + Layout.stopButton - Sky.Space.xs, in: 220...Self.widest)
        case .confirm: return Self.confirmSize
        case .stopped(let text): return fit(text, line: Layout.line, in: 148...Self.widest)
        case .control: return fit(text, line: Layout.line, in: 148...Self.widest)
        }
    }

    private static func width(of text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: Sky.bodyMetrics]).width
    }

    public var text: String {
        switch self {
        case .idle: return ""
        case .listening: return "Listening"
        case .preparing(let t), .heard(let t), .acting(let t), .stopped(let t): return t
        case .confirm(let p): return p.question
        case .control: return "You have control"
        }
    }

    /// The Line; a confirmation drains it as time runs out.
    public func line(remaining: Double = 1) -> LineShape {
        switch self {
        case .idle, .preparing, .heard: return .flat
        case .listening: return .ripple
        case .acting: return .sweep
        case .confirm: return .broken(remaining: remaining)
        case .stopped, .control: return .squareEnd
        }
    }

    public var lineColor: Color {
        switch self {
        case .idle, .preparing: return Sky.ink2
        case .listening, .heard, .acting: return Sky.live
        case .confirm: return Sky.decide
        case .stopped: return Sky.stop
        case .control: return Sky.ink
        }
    }

    /// The menu-bar icon has four shapes.
    public enum Icon: Equatable, Sendable { case off, on, confirming, stopped }

    public var icon: Icon {
        switch self {
        case .idle: return .off
        case .preparing, .listening, .heard, .acting: return .on
        case .confirm: return .confirming
        case .stopped, .control: return .stopped
        }
    }

    /// What VoiceOver says when the pill enters this state.
    var announcement: String {
        switch self {
        case .idle: return "Off"
        case .heard(let t): return "Heard \(t)"
        default: return text
        }
    }
}
