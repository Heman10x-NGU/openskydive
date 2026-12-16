import Foundation
import FreefallClient
import FreefallCore

/// One executed line and its six clocks (ms), for History.
struct Step: Identifiable, Codable, Equatable {
    enum Status: String, Codable { case done, active, waiting, todo, failed }
    var id: String  // cmd_id
    var line: String
    var text: String  // plain words: "Typed \"Jev\""
    var status: Status
    var ok = true
    var via = ""
    var see: Double?, send: Double?, think: Double?, act: Double?, app: Double?, check: Double?
    var waitedMs: Double?  // kept so older history files still load
    var clocks: [Double] { [see, send, think, act, app, check].map { $0 ?? 0 } }
    var totalMs: Double { clocks.reduce(0, +) }
}

struct TaskRecord: Identifiable, Codable, Equatable {
    var id: String  // "<session id>/<task id>"; plain task ids in older files
    var title: String
    var state: String  // active | queued | done | stopped
    var started: Date
    var ended: Date?
    var mode: String
    var notes: [String] = []
    var steps: [Step] = []
    var isOpen: Bool { state == "active" || state == "queued" }
    /// Seconds from start to end, or to now while it is open. nil when the app
    /// went away before the end was recorded.
    var duration: Double? { (ended ?? (isOpen ? Date() : nil))?.timeIntervalSince(started) }
}

/// The brain numbers tasks and commands from 1 again in every session, while
/// history keeps them all. So a session may only touch its own records.
extension [TaskRecord] {
    static func recordID(session: String, task: String) -> String { "\(session)/\(task)" }

    private func position(session: String, where match: (TaskRecord) -> Bool) -> Int? {
        let prefix = Self.recordID(session: session, task: "")
        return firstIndex { $0.id.hasPrefix(prefix) && match($0) }
    }

    /// Add or update the record of a task. The newest task comes first.
    func updating(_ t: TaskUpdated, session: String, mode: String, now: Date = Date()) -> [TaskRecord] {
        let id = Self.recordID(session: session, task: t.task_id)
        let old = first { $0.id == id }
        var record = old ?? TaskRecord(id: id, title: t.title, state: t.state, started: now, mode: mode)
        record.state = t.state
        record.title = t.title
        if let notes = t.notes { record.notes = notes }
        if t.state == "done" || t.state == "stopped" { record.ended = record.ended ?? now }
        return old == nil ? [record] + self : map { $0.id == id ? record : $0 }
    }

    /// Add a step to the session's active task, or replace the one with its id.
    func adding(_ step: Step, session: String) -> [TaskRecord] {
        guard let i = position(session: session, where: { $0.state == "active" }) else { return self }
        var out = self
        if let j = out[i].steps.firstIndex(where: { $0.id == step.id }) { out[i].steps[j] = step } else { out[i].steps.append(step) }
        return out
    }

    /// Put a command's timings on its step.
    func timing(_ c: ClockReport, session: String) -> [TaskRecord] {
        guard let i = position(session: session, where: { $0.steps.contains { $0.id == c.cmd_id } }),
              let j = self[i].steps.firstIndex(where: { $0.id == c.cmd_id }) else { return self }
        var out = self
        var step = out[i].steps[j]
        (step.see, step.send, step.think, step.act, step.app, step.check) = (c.obs, c.net, c.inf, c.disp, c.app, c.fb)
        out[i].steps[j] = step
        return out
    }

    /// Nothing more will be reported for the session's open tasks.
    func closing(session: String, now: Date = Date()) -> [TaskRecord] {
        let prefix = Self.recordID(session: session, task: "")
        return map { $0.id.hasPrefix(prefix) ? $0.stoppedIfOpen(at: now) : $0 }
    }
}

extension TaskRecord {
    func stoppedIfOpen(at end: Date?) -> TaskRecord {
        guard isOpen else { return self }
        var record = self
        record.state = "stopped"
        record.ended = ended ?? end
        return record
    }
}

extension Step {
    /// Plain words for a command that ran ("click 712 116" -> "Clicked").
    static func words(for line: String) -> String {
        guard let c = CommandParser.parse(line)?.command else { return line }
        switch c {
        case .type(let t): return "Typed \"\(t)\""
        case .click: return "Clicked"
        case .double: return "Double-clicked"
        case .press(let k): return "Pressed \(k.joined(separator: "+"))"
        case .scroll: return "Scrolled"
        case .drag: return "Dragged"
        case .move: return "Moved the pointer"
        case .wait(let ms): return "Waited \(ms) ms"
        case .say(let t): return "Said \"\(t)\""
        case .done(let t): return t.isEmpty ? "Done" : t
        case .inspect: return "Looked closer"
        case .openApp(let name): return "Opened \(name)"
        case .openURL(let url, _): return "Opened \(SafeURL.host(of: url) ?? url)"
        default: return line
        }
    }
}

/// History lives in one JSON file in Application Support.
struct HistoryStore {
    static let limit = 200
    let url: URL

    static var standard: HistoryStore {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("OpenSkydive")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return HistoryStore(url: dir.appendingPathComponent("history.json"))
    }

    /// Tasks still open in the file belong to a run that crashed. Their end is unknown.
    func load() -> [TaskRecord] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return ((try? JSONDecoder().decode([TaskRecord].self, from: d)) ?? []).map { $0.stoppedIfOpen(at: nil) }
    }

    func save(_ tasks: [TaskRecord]) {
        do {
            try JSONEncoder().encode(Array(tasks.prefix(Self.limit))).write(to: url, options: .atomic)
        } catch {
            NSLog("OpenSkydive: history not saved: %@", error.localizedDescription)
        }
    }
}
