import CryptoKit
import Darwin
import Foundation

/// A terminal address alone survives recovery. Bind the foreground process and
/// an explicit Claude session too. Never retain the command line.
public struct SessionPin: Codable, Equatable {
    public let address: String
    public let session: UUID
    public let transcript: URL
    let generation: UUID
    let created: UInt64
    let terminalPID: Int32
    let foregroundPID: Int32
    let folder: String

    public var label: String { "Herdr \(address) · Claude \(session.uuidString.prefix(8))" }
}

public struct SessionExcerpt: Equatable {
    public let pin: SessionPin
    let query: String
    let tailDigest: Data
    public let text: String
    public let note: String
    public var context: String { "\(pin.label) · \(note)\n\(text)" }
}

public struct HerdrReader {
    public typealias Lookup = (String) async throws -> Data
    private let lookup: Lookup
    private let registry: SessionRegistry
    public init(registry: SessionRegistry, lookup: @escaping Lookup) {
        self.registry = registry
        self.lookup = lookup
    }
    public init() { self.init(registry: SessionRegistry(), lookup: Self.get) }

    private struct Terminal: Decodable {
        struct Foreground: Decodable {
            let pid: Int32
            let name: String
            let cwd: String
        }
        let address, state: String
        let pid: Int32
        let created_ms: UInt64
        let finished_ms: UInt64?
        let foreground: Foreground
    }

    private static let unavailable = MaieError.message("Disconnected. Check the local Herdr address and run Claude in the linked folder.")
    private static let changed = MaieError.message("Session changed or ended. Pin it again or continue without it.")

    // No shell, screen scraping, terminal.read (which can scroll a TUI), or input commands.
    private static func get(_ address: String) async throws -> Data {
        let process = Process()
        process.executableURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/herdr-core")
        process.arguments = ["get", address, "--json"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try process.run()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 4) {
                        if process.isRunning { process.terminate() }
                    }
                    var result = Data()
                    while let chunk = try pipe.fileHandleForReading.read(upToCount: 8192), !chunk.isEmpty {
                        guard result.count + chunk.count <= 131_072 else { throw Self.unavailable }
                        result.append(chunk)
                    }
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else { throw Self.unavailable }
                    continuation.resume(returning: result)
                } catch {
                    if process.isRunning { process.terminate() }
                    continuation.resume(throwing: Self.unavailable)
                }
            }
        }
    }

    public func identify(address: String, folder: String) async throws -> SessionPin {
        guard address.range(of: #"\At[0-9a-z]{1,16}\z"#, options: .regularExpression) != nil,
              !folder.isEmpty else { throw Self.unavailable }
        try Task.checkCancellation()
        let data = try await lookup(address)
        try Task.checkCancellation()
        guard let terminal = try? JSONDecoder().decode(Terminal.self, from: data),
              terminal.address == address, terminal.state == "live", terminal.finished_ms == nil,
              terminal.created_ms > 0, terminal.pid > 0 else { throw Self.unavailable }
        let front = terminal.foreground
        guard front.pid > 1, front.cwd == folder, front.name == "claude" else { throw Self.unavailable }
        let record = try registry.lookup(front.pid)
        guard record.folder == folder else { throw Self.unavailable }
        return SessionPin(address: address, session: record.session, transcript: record.transcript,
                          generation: record.generation, created: terminal.created_ms,
                          terminalPID: terminal.pid, foregroundPID: front.pid, folder: folder)
    }

    private func verify(_ pin: SessionPin) async throws {
        guard try await identify(address: pin.address, folder: pin.folder) == pin else { throw Self.changed }
    }

    public func read(_ pin: SessionPin, query: String) async throws -> SessionExcerpt {
        try await verify(pin)
        let fd = open(pin.transcript.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw MaieError.message("Disconnected. Check that the transcript exists and its path has no symbolic links.") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == geteuid() else {
            throw MaieError.message("Disconnected. Expected a regular transcript owned by this user without hard links.")
        }
        let limit = TranscriptContext.maxBytes
        let size = try file.seekToEnd()
        if size > limit { try file.seek(toOffset: size - UInt64(limit)) }
        else { try file.seek(toOffset: 0) }
        let data = try file.read(upToCount: limit) ?? Data()
        guard data.count == min(Int(size), limit) else { throw Self.changed }
        var lines = data.split(separator: 10, omittingEmptySubsequences: false)
        if size > limit && !lines.isEmpty { lines.removeFirst() }
        var entries: [String] = []
        var seen = Set<UUID>()
        for line in lines where !line.isEmpty {
            guard let item = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let role = item["type"] as? String, ["user", "assistant"].contains(role),
                  item["isSidechain"] as? Bool != true, item["isMeta"] as? Bool != true,
                  let id = item["sessionId"] as? String, UUID(uuidString: id) == pin.session,
                  item["cwd"] as? String == pin.folder,
                  let message = item["message"] as? [String: Any], message["role"] as? String == role,
                  let rawID = item["uuid"] as? String, let uuid = UUID(uuidString: rawID),
                  seen.insert(uuid).inserted else { continue }
            let blocks = message["content"] as? [[String: Any]] ?? []
            let content = message["content"] as? String ?? blocks.filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }.joined(separator: "\n")
            if !content.isEmpty { entries.append(role + ": " + LocalStorage.truncateUTF8(content, maxBytes: 1996)) }
        }
        try Task.checkCancellation()
        let terms = Set(query.prefix(4096).lowercased().split { !$0.isLetter }.filter { $0.count > 3 }.prefix(24).map(String.init))
        let recent = entries.suffix(4)
        let relevant = entries.dropLast(recent.count).filter { entry in
            let lower = entry.lowercased()
            return terms.contains { lower.contains($0) }
        }.suffix(2)
        guard !recent.isEmpty else { throw MaieError.message("No matching Claude text in the last 256 KiB. Check the transcript or continue independently.") }
        try await verify(pin)
        var after = stat()
        guard fstat(fd, &after) == 0, after.st_size == info.st_size, after.st_nlink == 1,
              after.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
              after.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec else {
            throw MaieError.message("The transcript changed while reading. Try again.")
        }
        return SessionExcerpt(pin: pin, query: query, tailDigest: Data(SHA256.hash(data: data)), text: (Array(relevant) + recent).joined(separator: "\n\n"),
            note: "\(recent.count) recent + \(relevant.count) matching messages from the last 256 KiB. Text only, up to 2 KB each. Tools and other turns omitted. Writes may lag.")
    }
}

public extension ProjectMessage {
    /// Only a complete, unambiguous proposal is eligible for the copy action.
    var proposedPrompt: String? {
        guard role == "assistant" else { return nil }
        let parts = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "```prompt\n")
        guard parts.count == 2, parts[0].isEmpty || parts[0].hasSuffix("\n"),
              let end = parts[1].range(of: "\n```"),
              end.upperBound == parts[1].endIndex || parts[1][end.upperBound] == "\n" else { return nil }
        let value = parts[1][..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
