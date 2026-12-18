import Darwin
import Foundation

/// Only these references in projects.json are eligible for recall. No directory scans.
public struct ProjectArchive: Codable, Identifiable {
    public let id: UUID
    public let date: Date
    public let title: String
    public let revision: Bool

    init(title: String, revision: Bool = false) {
        id = UUID()
        date = Date()
        self.title = String(title.prefix(64))
        self.revision = revision
    }
}

public struct ProjectMemoryDraft: Equatable {
    public let projectID: UUID
    public let url: URL
    public let original: String?
    public var isPortable: Bool { location != nil }
    let location: MarkdownFolder.Location?

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.projectID == rhs.projectID && lhs.url == rhs.url && lhs.location == rhs.location &&
            lhs.original.map { Data($0.utf8) } == rhs.original.map { Data($0.utf8) }
    }
}

public struct ProjectMemory {
    public static let limit = 16_384
    public static let template = "## Active\n\n\n## Exploring\n\n\n## Superseded\n"
    public let projectID: UUID
    public let directory: URL
    private let root: URL
    private let location: MarkdownFolder.Location?
    public var isPortable: Bool { location != nil }
    private var localDocument: URL { directory.appendingPathComponent("Memory.md") }
    public var document: URL {
        location?.url.appendingPathComponent("project-\(directory.lastPathComponent).md") ?? localDocument
    }
    public var hasDocument: Bool {
        (try? draft().original) != nil
    }
    public var hasContent: Bool {
        (try? draft().original)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    init(file: URL, projectID: UUID, location: MarkdownFolder.Location? = nil) {
        self.projectID = projectID
        self.location = location
        root = file.deletingLastPathComponent().appendingPathComponent("Projects", isDirectory: true)
        directory = root.appendingPathComponent(projectID.uuidString, isDirectory: true)
    }

    private func checkLocation(_ url: URL) throws {
        for item in [root, directory, url] {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: item.path)) != nil {
                throw MaieError.message("Project memory cannot use symbolic links.")
            }
        }
    }

    private func prepare(_ url: URL) throws {
        try checkLocation(url)
        try LocalStorage.directory(root)
        try LocalStorage.directory(directory)
    }

    private func withLocalDirectory<T>(_ action: (Int32) throws -> T) throws -> T {
        try checkLocation(localDocument)
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw MaieError.message("Could not open local project memory folder safely.") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid() else {
            throw MaieError.message("Could not open local project memory folder safely.")
        }
        return try action(fd)
    }

    public func draft() throws -> ProjectMemoryDraft {
        let text: String?
        if let location {
            text = try MarkdownFolder(location).read(document.lastPathComponent, limit: Self.limit)
        } else {
            try checkLocation(localDocument)
            if FileManager.default.fileExists(atPath: directory.path) {
                text = try withLocalDirectory { try MarkdownFolder.read("Memory.md", in: $0, limit: Self.limit) }
            } else {
                text = nil
            }
        }
        return ProjectMemoryDraft(projectID: projectID, url: document, original: text, location: location)
    }

    public func read() throws -> String {
        try draft().original ?? ""
    }

    func write(_ text: String, replacing snapshot: ProjectMemoryDraft) throws {
        guard text.utf8.count <= Self.limit else { throw MaieError.message("Shorten project memory to 16 KiB.") }
        guard try draft() == snapshot else {
            throw MaieError.message("Project memory changed on disk. Your draft is still here. Compare it with the current version.")
        }
        if let location {
            try MarkdownFolder(location).write(text, name: document.lastPathComponent, replacing: snapshot.original, limit: Self.limit)
            return
        }
        try prepare(localDocument)
        try withLocalDirectory {
            try MarkdownFolder.write(text, name: "Memory.md", in: $0, replacing: snapshot.original, limit: Self.limit)
        }
    }

    func remove(replacing snapshot: ProjectMemoryDraft) throws {
        guard let expected = snapshot.original else { return }
        guard try draft() == snapshot else {
            throw MaieError.message("Project memory changed on disk. Your external edits were kept.")
        }
        if let location {
            try MarkdownFolder(location).remove(name: document.lastPathComponent, replacing: expected, limit: Self.limit)
            return
        }
        try withLocalDirectory {
            try MarkdownFolder.remove(name: "Memory.md", in: $0, replacing: expected, limit: Self.limit)
        }
    }

    private func url(_ archive: ProjectArchive) -> URL {
        directory.appendingPathComponent(archive.id.uuidString + ".json")
    }

    func archive(_ messages: [ProjectMessage], revision: Bool = false) throws -> ProjectArchive {
        let record = ProjectArchive(title: revision ? "Earlier " + document.lastPathComponent : messages.first?.text ?? "Chat",
                                    revision: revision)
        try prepare(url(record))
        try LocalStorage.write(messages, to: url(record), limit: LocalStorage.defaultReadLimit)
        return record
    }

    public func messages(_ archive: ProjectArchive) throws -> [ProjectMessage] {
        try checkLocation(url(archive))
        return try LocalStorage.read([ProjectMessage].self, at: url(archive))
    }

    func remove(_ archive: ProjectArchive) throws {
        try checkLocation(url(archive))
        try FileManager.default.removeItem(at: url(archive))
    }

    func removeFiles(_ archives: [ProjectArchive]) throws {
        try checkLocation(localDocument)
        for record in archives where FileManager.default.fileExists(atPath: url(record).path) {
            try remove(record)
        }
        if FileManager.default.fileExists(atPath: localDocument.path) {
            try FileManager.default.removeItem(at: localDocument)
        }
        // Unknown files stay for the owner to inspect; only an empty project folder is removed.
        if (try? FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty) == true {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// The history section stays available locally for review, never as current guidance.
    public static func current(_ markdown: String) -> String {
        var excluded = false
        var inFence = false
        return markdown.components(separatedBy: .newlines).filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                return !excluded
            }
            if !inFence {
                // Rich-text copies from chat apps often bold headings, e.g. "## **Superseded**".
                let heading = line.replacingOccurrences(of: "*", with: "")
                    .trimmingCharacters(in: .whitespaces).lowercased()
                if heading == "## superseded" { excluded = true }
                if heading == "## active" || heading == "## exploring" { excluded = false }
            }
            return !excluded
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Optional plain text for review, never a command to persist model output.
    public static func candidate(_ text: String) -> String? {
        let marker = "Memory candidate: "
        guard let line = text.split(whereSeparator: \.isNewline).last, line.hasPrefix(marker) else { return nil }
        let value = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
        return value.isEmpty || value.utf8.count > 1_024 ? nil : value
    }

    private static func terms(_ text: String) -> Set<String> {
        let stop: Set<String> = ["the", "and", "for", "that", "this", "should", "would", "what", "how",
                                 "with", "our", "are", "use", "from", "about", "can", "which", "you", "have"]
        return Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }
            .filter { $0.count >= 3 }.map(String.init)).subtracting(stop)
    }

    /// Return short evidence, never old attachments, drafts, or another Claude session.
    func recall(_ project: SavedProject, query: String, recentCount: Int) -> String {
        guard project.recallHistory == true else { return "" }
        let words = Self.terms(query)
        var best: [(score: Int, excerpt: String)] = []
        func consider(_ messages: [ProjectMessage], source: String) {
            for message in messages.reversed() {
                let text = LocalStorage.truncateUTF8(message.text, maxBytes: 1_200)
                let score = words.intersection(Self.terms(text)).count
                // A fresh project chat can resume from the last exchange even without keyword overlap.
                guard score > 0 || (recentCount > 0 && project.messages.isEmpty && best.count < 2) else { continue }
                let label = message.role == "user" ? "Human" : "Model suggestion"
                let excerpt = "[\(source) · \(message.id.uuidString.prefix(8)) · \(label)]\n\(text)"
                let index = best.firstIndex { $0.score < score } ?? best.count
                if index < 3 {
                    best.insert((score, excerpt), at: index)
                    if best.count > 3 { best.removeLast() }
                }
            }
        }
        consider(Array(project.messages.dropLast(recentCount)), source: "Current project chat")
        for record in project.archives.reversed().lazy.filter({ !$0.revision }).prefix(20) {
            if let history = try? messages(record) {
                consider(history, source: "Chat archived " + record.date.ISO8601Format())
            }
        }
        guard !best.isEmpty else { return "" }
        return "RELATED PROJECT CHAT EXCERPTS (unconfirmed, may be outdated):\n" +
            best.map(\.excerpt).joined(separator: "\n\n")
    }
}
