import Foundation

/// What the app itself noticed (microphone, connection, capture), one dated
/// JSON line each, next to the brain's session logs. `openskydive log` merges
/// both. It stays on this Mac and only its owner can read it.
public final class AppLog: @unchecked Sendable {
    public static var folder: URL { BrainProcess.logURL(named: "sessions") }
    public static let shared = AppLog(file: folder.appendingPathComponent("app.log.jsonl"))

    private struct Line: Encodable { let at: Double, text: String }

    private let queue = DispatchQueue(label: "dev.openskydive.applog", qos: .utility)
    private let file: URL
    private let limit: Int
    private var handle: FileHandle?

    /// A file over `limit` bytes starts over.
    public init(file: URL, limit: Int = 2_000_000) {
        self.file = file
        self.limit = limit
    }

    public func write(_ text: String) {
        let line = Line(at: Date().timeIntervalSince1970, text: text)
        queue.async { [self] in
            guard var data = try? JSONEncoder().encode(line), let handle = opened() else { return }
            data.append(UInt8(ascii: "\n"))
            try? handle.write(contentsOf: data)
        }
    }

    /// Waits until everything written so far is in the file.
    public func flush() { queue.sync {} }

    private func opened() -> FileHandle? {
        if let handle { return handle }
        let files = FileManager.default
        try? files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        let size = (try? files.attributesOfItem(atPath: file.path)[.size] as? Int) ?? nil
        if size.map({ $0 > limit }) ?? true {
            files.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        handle = try? FileHandle(forWritingTo: file)
        _ = try? handle?.seekToEnd()
        return handle
    }
}
