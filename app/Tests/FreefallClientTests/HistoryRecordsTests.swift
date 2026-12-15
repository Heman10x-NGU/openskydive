import Foundation
import Testing
@testable import FreefallApp
@testable import FreefallCore

/// The brain numbers tasks and commands from 1 again in every session, and
/// history keeps the records of all of them.
@Suite struct HistoryRecordsTests {
    let command = "c_000000000013"
    let monday = Date(timeIntervalSince1970: 1_000_000)
    let tuesday = Date(timeIntervalSince1970: 1_086_400)

    func task(_ state: String, _ title: String) -> TaskUpdated { TaskUpdated(taskID: "4", state: state, title: title) }
    func step(_ line: String) -> Step { Step(id: command, line: line, text: line, status: .done) }
    func timings(_ think: Double) -> ClockReport { ClockReport(cmd_id: command, inf: think) }

    func store(_ json: String? = nil) throws -> HistoryStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("openskydive-history-\(UUID().uuidString).json")
        if let json { try Data(json.utf8).write(to: url) }
        return HistoryStore(url: url)
    }

    @Test func taskFourOfANewSessionIsANewRecord() {
        let first = [TaskRecord]()
            .updating(task("active", "Open Discord"), session: "s_a", mode: "drive", now: monday)
            .adding(step("click 147 327"), session: "s_a")
            .timing(timings(100), session: "s_a")
            .updating(task("done", "Open Discord"), session: "s_a", mode: "drive", now: monday + 5)
        let both = first
            .updating(task("active", "Scroll down a little more"), session: "s_b", mode: "background", now: tuesday)
            .timing(timings(999), session: "s_b")  // its step is not there yet: must not land on Monday's
            .adding(step("scroll down 360"), session: "s_b")
            .timing(timings(200), session: "s_b")
        #expect(both.map(\.id) == ["s_b/4", "s_a/4"])
        #expect(both[1] == first[0])
        #expect(both[0].title == "Scroll down a little more" && both[0].started == tuesday && both[0].mode == "background")
        #expect(both[0].steps.map(\.line) == ["scroll down 360"])
        #expect(both[0].steps[0].think == 200 && both[1].steps[0].think == 100)
    }

    @Test func aTaskIsUpdatedInPlaceWithinItsSession() {
        let t = [TaskRecord]()
            .updating(task("queued", "Open"), session: "s_a", mode: "drive", now: monday)
            .updating(task("active", "Open Dia"), session: "s_a", mode: "drive", now: monday + 1)
            .adding(step("wait 1"), session: "s_a")
            .adding(step("wait 2"), session: "s_a")
            .updating(task("done", "Open Dia"), session: "s_a", mode: "drive", now: monday + 3)
            .updating(task("done", "Open Dia"), session: "s_a", mode: "drive", now: monday + 9)
        #expect(t.count == 1 && t[0].title == "Open Dia" && t[0].steps.map(\.line) == ["wait 2"])
        #expect(t[0].duration == 3)
    }

    @Test func closingASessionStopsOnlyItsOpenTasks() {
        let open = [TaskRecord]()
            .updating(task("active", "A"), session: "s_a", mode: "drive", now: monday)
            .updating(task("queued", "B"), session: "s_b", mode: "drive", now: monday)
            .updating(TaskUpdated(taskID: "5", state: "done", title: "C"), session: "s_b", mode: "drive", now: monday + 1)
        let closed = open.closing(session: "s_b", now: monday + 7)
        #expect(closed.map(\.state) == ["done", "stopped", "active"])
        #expect(closed.map(\.duration).prefix(2) == [0, 7])
        // A session id that starts with another one is another session.
        #expect(open.closing(session: "s_") == open)
    }

    @Test func tasksLeftOpenByACrashLoadAsStopped() throws {
        let s = try store()
        defer { try? FileManager.default.removeItem(at: s.url) }
        s.save([TaskRecord]().updating(task("active", "A"), session: "s_a", mode: "drive", now: monday)
            .updating(TaskUpdated(taskID: "5", state: "queued", title: "B"), session: "s_a", mode: "drive", now: monday))
        let loaded = s.load()
        #expect(loaded.map(\.state) == ["stopped", "stopped"])
        #expect(loaded.allSatisfy { $0.ended == nil && $0.duration == nil })
        #expect(loaded.adding(step("wait 1"), session: "s_a") == loaded)
        #expect(loaded.adding(step("wait 1"), session: "s_b") == loaded)
    }

    @Test func filesWithPlainTaskIdsStillLoad() throws {
        let s = try store("""
        [{"id":"4","title":"Old","state":"active","started":0,"mode":"drive","notes":[],
          "steps":[{"id":"\(command)","line":"wait 1","text":"Waited","status":"done","ok":true,"via":"","think":5,"waitedMs":3}]},
         {"id":"3","title":"Older","state":"done","started":0,"ended":2,"mode":"drive","notes":[],"steps":[]}]
        """)
        defer { try? FileManager.default.removeItem(at: s.url) }
        let old = s.load()
        #expect(old.map(\.id) == ["4", "3"] && old.map(\.state) == ["stopped", "done"] && old[1].duration == 2)
        let new = old.updating(task("active", "New"), session: "s_b", mode: "drive", now: monday).timing(timings(9), session: "s_b")
        #expect(new.map(\.id) == ["s_b/4", "4", "3"])
        #expect(Array(new.dropFirst()) == old)
    }
}
