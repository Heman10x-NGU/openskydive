import Foundation
import SkydriftCore

/// What the brain reports about the ChatGPT sign-in and its allowance
/// (`auth.chatgpt.status`). Nothing here is ever estimated.
public struct ChatGPTAccount: Equatable, Sendable {
    /// The allowance left in the tightest window.
    public struct Quota: Equatable, Sendable {
        public static let ticks = 20

        public enum Level: Equatable, Sendable { case plenty, low, critical }

        /// 0...1.
        public var left: Double
        public var resets: Date?

        public init(left: Double, resets: Date?) {
            self.left = min(1, max(0, left))
            self.resets = resets
        }

        public var level: Level { left < 0.05 ? .critical : left < 0.2 ? .low : .plenty }
        /// Ticks to fill. One stays lit until nothing is left.
        public var filled: Int { left <= 0 ? 0 : max(1, Int(left * Double(Self.ticks))) }
        public var percent: String { "\(Int((left * 100).rounded(.down)))%" }

        /// "Resets 14:20", with the day when that is not today.
        public func resetText(now: Date = Date(), calendar: Calendar = .current) -> String? {
            guard let resets, resets > now else { return nil }
            let time = resets.formatted(date: .omitted, time: .shortened)
            guard !calendar.isDate(resets, inSameDayAs: now) else { return "Resets \(time)" }
            return "Resets \(resets.formatted(.dateTime.month(.abbreviated).day())), \(time)"
        }
    }

    /// The `codex` command line tool is on this Mac.
    public var installed: Bool
    public var signedIn: Bool
    public var plan: String?
    /// Models this account may use, the default one first.
    public var models: [String]
    public var quota: Quota?
    public var error: String?

    public init(installed: Bool, signedIn: Bool, plan: String? = nil, models: [String] = [], quota: Quota? = nil, error: String? = nil) {
        self.installed = installed
        self.signedIn = signedIn
        self.plan = plan
        self.models = models
        self.quota = quota
        self.error = error
    }

    public init(status: JSONValue) {
        self.init(installed: status["installed"]?.bool ?? false, signedIn: status["signed_in"]?.bool ?? false,
                  plan: status["plan"]?.string, models: status["models"]?.array?.compactMap(\.string) ?? [],
                  quota: Self.quota(status["rate_limits"]), error: status["error"]?.string)
    }

    /// The window with the least left; of two equally full ones, the one that resets later.
    static func quota(_ limits: JSONValue?) -> Quota? {
        ["primary", "secondary"].compactMap { name -> Quota? in
            guard let window = limits?[name], let used = window["usedPercent"]?.double else { return nil }
            return Quota(left: 1 - used / 100, resets: window["resetsAt"]?.double.map(Date.init(timeIntervalSince1970:)))
        }
        .min { ($0.left, -($0.resets?.timeIntervalSince1970 ?? 0)) < ($1.left, -($1.resets?.timeIntervalSince1970 ?? 0)) }
    }

    /// "ChatGPT Plus".
    public var name: String {
        guard let plan, !plan.isEmpty, plan != "unknown" else { return "ChatGPT" }
        return "ChatGPT " + plan.prefix(1).uppercased() + plan.dropFirst()
    }
}
