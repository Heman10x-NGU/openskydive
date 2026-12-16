import Darwin
import Foundation
import Testing
@testable import SkydriftClient

/// Starting and stopping the local decision model. A shell script stands in
/// for `opendecider`: it listens on a port of its own and loads no model.
@Suite(.serialized) struct DeciderProcessTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private let folder: URL
    private let port: Int
    private var log: URL { folder.appendingPathComponent("decider.log") }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("decider-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        port = (0..<50).map { _ in Int.random(in: 20000...40000) }.first { !BrainProcess.listening(host: "127.0.0.1", port: $0) } ?? 28765
    }

    private func decider(_ script: String?) throws -> DeciderProcess {
        let tool = folder.appendingPathComponent("opendecider")
        if let script {
            try Data("#!/bin/sh\n\(script)\n".utf8).write(to: tool)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        }
        return DeciderProcess(executable: tool, logURL: log, server: "http://127.0.0.1:\(port)")
    }

    private var listening: Bool { BrainProcess.listening(host: "127.0.0.1", port: port) }

    private func eventually(_ what: () -> Bool) async -> Bool {
        for _ in 0..<400 {
            if what() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    /// Writes down how it was started, then accepts connections on the port in its last argument.
    private static let server = """
    echo "$@ offline=$HF_HUB_OFFLINE"
    exec /usr/bin/perl -MIO::Socket::INET -e '$s = IO::Socket::INET->new(Listen => 5, ReuseAddr => 1,
      LocalAddr => "127.0.0.1", LocalPort => $ARGV[-1]) or die; $s->accept while 1' -- "$@"
    """

    @Test func nothingStartsWhenItIsNotInstalled() throws {
        let d = try decider(nil)
        d.sync(wanted: true)
        #expect(!d.installed && !d.running)
        #expect(!FileManager.default.fileExists(atPath: log.path))
        d.stop()
    }

    @Test func itStartsOnceAndStops() async throws {
        let d = try decider(Self.server)
        #expect(d.installed && !d.running)
        d.sync(wanted: true)
        #expect(d.running)
        #expect(await eventually { listening })
        d.sync(wanted: true)  // every connect asks again
        #expect(d.running)
        let said = try String(contentsOf: log, encoding: .utf8)
        #expect(said == "serve --model \(DeciderProcess.model) --revision \(DeciderProcess.revision) --host 127.0.0.1 --port \(port) offline=1\n")
        d.sync(wanted: false)  // another decision model was picked
        #expect(!d.running && !listening)
    }

    @Test func aServerSomeoneElseRunsIsUsedAndLeftAlone() async throws {
        let other = try decider(Self.server)
        other.sync(wanted: true)
        defer { other.stop() }
        #expect(await eventually { listening })
        let d = try decider(Self.server)
        d.sync(wanted: true)
        #expect(!d.running)
        d.sync(wanted: false)
        d.stop()
        #expect(other.running)
    }

    @Test func aServerThatExitsIsStartedAgain() async throws {
        let d = try decider("exit 1")  // for example when the model is not on disk
        d.sync(wanted: true)
        #expect(await eventually { !d.running })
        _ = try decider(Self.server)
        d.sync(wanted: true)
        #expect(await eventually { listening } && d.running)
        d.stop()
    }

    @Test func aServerThatIgnoresTheRequestIsKilled() async throws {
        let d = try decider("trap '' TERM; echo ready; while :; do /bin/sleep 0.1; done")
        d.sync(wanted: true)
        #expect(await eventually { (try? String(contentsOf: log, encoding: .utf8)) == "ready\n" })
        let began = ContinuousClock.now
        d.stop()
        #expect(!d.running && ContinuousClock.now - began < .seconds(2))
    }

    @Test func itServesTheModelMakeDeciderInstalls() throws {
        let makefile = try String(contentsOf: Self.root.appendingPathComponent("Makefile"), encoding: .utf8)
        #expect(makefile.contains("DECIDER_MODEL := \(DeciderProcess.model)\n"))
        #expect(makefile.contains("DECIDER_REVISION := \(DeciderProcess.revision)\n"))
        #expect(makefile.contains("$(HOME)/.skydrift/decider-venv/bin/opendecider\n"))
        #expect(DeciderProcess.defaultExecutable.path.hasSuffix("/.skydrift/decider-venv/bin/opendecider"))
    }
}
