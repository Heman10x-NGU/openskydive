import Darwin
import Foundation
import Testing
@testable import FreefallClient
@testable import FreefallCore

/// The launch handshake with a stand-in brain (a shell script) and the
/// upgrade request as it arrives on a real loopback socket.
@Suite(.serialized) struct BrainAuthTests {
    /// Writes its arguments and token to `out`, then reports a port like the real brain.
    func fakeBrain(_ out: URL, ready: String = "OPENSKYDIVE_READY port=45678") throws -> URL {
        let script = out.deletingLastPathComponent().appendingPathComponent("brain.sh")
        try """
        #!/bin/sh
        echo "$*" > "\(out.path)"
        echo "$OPENSKYDIVE_TOKEN" >> "\(out.path)"
        echo "loading"
        echo "\(ready)"
        exec sleep 30
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }

    func folder() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("brain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func ensure(_ b: BrainProcess, url: String) async -> BrainProcess.Outcome {
        await withCheckedContinuation { c in b.ensure(brainURL: url, providerSpec: "fake:demo", keys: [:]) { c.resume(returning: $0) } }
    }

    @Test func managedLaunchUsesAFreePortAndAFreshToken() async throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let out = dir.appendingPathComponent("out")
        let b = BrainProcess()
        b.install = .init(python: try fakeBrain(out).path)
        b.logURL = dir.appendingPathComponent("log")
        defer { b.stop() }
        var tokens: [String] = []
        for _ in 0..<2 {
            #expect(await ensure(b, url: Freefall.defaultBrainURL) == .started)
            let c = try #require(b.connection(for: Freefall.defaultBrainURL))
            #expect(c.url.absoluteString == "ws://127.0.0.1:45678/v1/session")
            let seen = try String(contentsOf: out, encoding: .utf8).split(separator: "\n").map(String.init)
            #expect(seen[0].contains("--port 0"))
            #expect(seen[1] == c.token && c.token.count == 64)
            #expect(!b.logTail().contains(c.token))
            #expect(b.connection(for: "ws://127.0.0.1:9/v1/session") == nil)  // not the brain for another URL
            tokens.append(c.token)
            b.stop()
            #expect(b.connection(for: Freefall.defaultBrainURL) == nil)
        }
        #expect(tokens[0] != tokens[1])
    }

    @Test func aBrainThatNeverReportsItsPortFails() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let b = BrainProcess()
        b.install = .init(python: try fakeBrain(dir.appendingPathComponent("out"), ready: "hello").path)
        b.logURL = dir.appendingPathComponent("log")
        b.startTimeout = 0.5
        guard case .failed = b.start(host: "127.0.0.1", port: 0, providerSpec: "fake:demo", keys: [:]) else {
            Issue.record("expected a failure")
            return
        }
        #expect(!b.running)
    }

    @Test func tokenGoesOnlyToThisMacOrOverTLS() {
        func header(_ url: String, _ token: String?) -> String? {
            BrainConnection(url: URL(string: url)!, token: token).request.value(forHTTPHeaderField: "Authorization")
        }
        #expect(header("ws://127.0.0.1:5/v1/session", "abc") == "Bearer abc")
        #expect(header("wss://brain.example.com/v1/session", "abc") == "Bearer abc")
        #expect(header("ws://brain.example.com/v1/session", "abc") == nil)
        #expect(header("ws://127.0.0.1:5/v1/session", nil) == nil)
    }

    @Test func theUpgradeRequestCarriesTheToken() async throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) == 0 && listen(fd, 1) == 0 && getsockname(fd, $0, &len) == 0 }
        }
        try #require(bound)
        var limit = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        let c = BrainConnection(url: try #require(BrainLaunch.sessionURL(host: "127.0.0.1", port: Int(UInt16(bigEndian: addr.sin_port)))), token: "secret-1")
        c.connect()
        let text = await Task.detached { () -> String in
            let peer = accept(fd, nil, nil)
            guard peer >= 0 else { return "" }
            defer { close(peer) }
            var buf = [UInt8](repeating: 0, count: 8192)
            let n = read(peer, &buf, buf.count)
            return String(decoding: buf.prefix(max(0, n)), as: UTF8.self)
        }.value
        c.close()
        #expect(text.hasPrefix("GET /v1/session"))
        #expect(text.contains("Authorization: Bearer secret-1\r\n"))
    }
}
