import Darwin
import Foundation

/// A passive Claude lifecycle hook records identity only. A recycled PID
/// cannot inherit a registration, even after an unclean exit.
public struct SessionRegistry {
    struct Record: Codable, Equatable {
        let session: UUID
        let folder: String
        let transcript: URL
        let processStart: UInt64
        let generation: UUID
    }

    private struct Event: Decodable {
        let hook_event_name: String
        let session_id: UUID
        let cwd: String
        let transcript_path: String
    }

    private let directory: URL
    private let projects: URL
    private let started: (Int32) -> UInt64?
    static let missing = MaieError.message("Disconnected. Check the Herdr session hooks and start a fresh Claude session in the linked folder.")

    public init(root: URL = LocalStorage.root,
                projects: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")) {
        self.init(root: root, projects: projects, started: Self.processStart)
    }

    public init(root: URL, projects: URL, started: @escaping (Int32) -> UInt64?) {
        self.directory = root.appendingPathComponent("SessionBindings", isDirectory: true)
        self.projects = projects
        self.started = started
    }

    private static func processStart(_ pid: Int32) -> UInt64? {
        var info = proc_bsdinfo()
        let count = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, count) == count,
              info.pbi_uid == geteuid(), info.pbi_start_tvsec > 0 else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    private func file(_ pid: Int32) -> URL {
        directory.appendingPathComponent("\(pid).json")
    }

    private func valid(_ record: Record) -> Bool {
        let url = record.transcript
        return record.folder.hasPrefix("/") && url.isFileURL && url.host == nil &&
            url.deletingLastPathComponent().deletingLastPathComponent().path == projects.path &&
            ![".", ".."].contains(url.deletingLastPathComponent().lastPathComponent) &&
            url.pathExtension == "jsonl" && UUID(uuidString: url.deletingPathExtension().lastPathComponent) == record.session
    }

    public func receive(_ data: Data, parent: Int32) throws {
        guard parent > 1, let start = started(parent) else { throw Self.missing }
        let target = file(parent)
        // Invalidate even on an unusable replacement event. A late end for
        // another session must leave the new registration alone.
        let event = data.count <= 65_536 ? try? JSONDecoder().decode(Event.self, from: data) : nil
        if let event, event.hook_event_name == "SessionEnd",
           let current = try? lookup(parent), current.session != event.session_id { return }
        guard unlink(target.path) == 0 || errno == ENOENT else { throw Self.missing }
        guard let event, event.hook_event_name == "SessionStart", event.transcript_path.hasPrefix("/"),
              !event.transcript_path.utf8.contains(0) else { return }
        let record = Record(session: event.session_id, folder: event.cwd,
                            transcript: URL(fileURLWithPath: event.transcript_path, isDirectory: false),
                            processStart: start, generation: UUID())
        guard valid(record), started(parent) == start else { throw Self.missing }
        try LocalStorage.directory(directory.deletingLastPathComponent())
        try LocalStorage.directory(directory)
        try LocalStorage.write(record, to: target, limit: 32_768)
    }

    func lookup(_ pid: Int32) throws -> Record {
        guard pid > 1, let record = try? LocalStorage.read(Record.self, at: file(pid), limit: 32_768),
              valid(record), started(pid) == record.processStart else { throw Self.missing }
        return record
    }
}
