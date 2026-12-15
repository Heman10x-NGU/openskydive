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
    var id: String
    var title: String
    var state: String  // active | queued | done | stopped
    var started: Date
    var ended: Date?
    var mode: String
    var notes: [String] = []
    var steps: [Step] = []
    var duration: Double { (ended ?? Date()).timeIntervalSince(started) }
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

    func load() -> [TaskRecord] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TaskRecord].self, from: d)) ?? []
    }

    func save(_ tasks: [TaskRecord]) {
        do {
            try JSONEncoder().encode(Array(tasks.prefix(Self.limit))).write(to: url, options: .atomic)
        } catch {
            NSLog("OpenSkydive: history not saved: %@", error.localizedDescription)
        }
    }
}
