import Foundation
import Testing
@testable import SkydriftClient

struct AppLogTests {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("applog-\(UUID().uuidString)/app.log.jsonl")

    func lines() throws -> [[String: Any]] {
        try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map {
            try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }

    @Test func eachNoteIsOneDatedLineOnlyTheOwnerCanRead() throws {
        let log = AppLog(file: file)
        log.write("first \"quoted\"\nline")
        log.write("second")
        log.flush()
        let all = try lines()
        #expect(all.map { $0["text"] as? String } == ["first \"quoted\"\nline", "second"])
        #expect(abs((all[0]["at"] as? Double ?? 0) - Date().timeIntervalSince1970) < 5)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func aBigLogStartsOver() throws {
        let old = AppLog(file: file)
        old.write(String(repeating: "x", count: 300))
        old.flush()
        let log = AppLog(file: file, limit: 200)
        log.write("new")
        log.flush()
        #expect(try lines().map { $0["text"] as? String } == ["new"])
    }
}
