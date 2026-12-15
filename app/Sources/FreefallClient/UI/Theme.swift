import CoreGraphics

/// Geometry and timing of the agent's cursor marker (see `Flight`).
public enum Theme {
    public enum Buddy {
        public static let size: CGFloat = 20
        /// The marker's hotspot inside its `size` box.
        static let tip = CGPoint(x: size * 3 / 28, y: size * 3 / 28)
        public static func flightDuration(_ d: CGFloat) -> Double { min(max(Double(d) / 900, 0.55), 1.2) }
        public static func arcLift(_ d: CGFloat) -> CGFloat { min(d * 0.22, 110) }
        public static let trailSamples = 12
        public static let trailStep: Double = 0.022
        public static let maxTilt: Double = 40
    }
}

/// What the agent is doing. One mapping from protocol labels, in one place.
public enum BuddyState: String, CaseIterable, Sendable {
    case idle, listening, thinking, working, waiting, paused, error, done

    public init(label: String) {
        switch label {
        case "Listening": self = .listening
        case "Thinking": self = .thinking
        case "Working": self = .working
        case "Paused": self = .paused
        case "Waiting for you": self = .waiting
        default: self = .idle
        }
    }

    public var word: String {
        switch self {
        case .idle: return ""
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .working: return "Working"
        case .waiting: return "Waiting for you"
        case .paused: return "Paused"
        case .error: return "Error"
        case .done: return "Done"
        }
    }
}
