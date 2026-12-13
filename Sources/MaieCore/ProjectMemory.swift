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

public struct ProjectMemory {
    public static let limit = 16_384
    public static let template = "## Active\n\n\n## Exploring\n\n\n## Superseded\n"
    public let directory: URL
    private let root: URL
    public var document: URL { directory.appendingPathComponent("Memory.md") }

    init(file: URL, projectID: UUID) {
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

    public func read() throws -> String {
        try checkLocation(document)
        guard FileManager.default.fileExists(atPath: document.path) else { return "" }
        let info = try document.resourceValues(forKeys: [.isRegularFileKey])
        guard info.isRegularFile == true else { throw MaieError.message("Memory.md must be a regular file.") }
        let handle = try FileHandle(forReadingFrom: document)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.limit + 1) ?? Data()
        guard data.count <= Self.limit, let text = String(data: data, encoding: .utf8) else {
            throw MaieError.message("Memory.md must be UTF-8 and at most 16 KiB. Check the file in Finder.")
        }
        return text
    }

    func write(_ text: String, replacing original: String) throws {
        guard text.utf8.count <= Self.limit else { throw MaieError.message("Shorten project memory to 16 KiB.") }
        try prepare(document)
        guard try read() == original else { throw MaieError.message("Memory changed on disk. Reopen it before saving.") }
        try Data(text.utf8).write(to: document, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: document.path)
    }

    private func url(_ archive: ProjectArchive) -> URL {
        directory.appendingPathComponent(archive.id.uuidString + ".json")
    }

    func archive(_ messages: [ProjectMessage], revision: Bool = false) throws -> ProjectArchive {
        let record = ProjectArchive(title: revision ? "Earlier Memory.md" : messages.first?.text ?? "Chat",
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
        try checkLocation(document)
        for record in archives where FileManager.default.fileExists(atPath: url(record).path) {
            try remove(record)
        }
        if FileManager.default.fileExists(atPath: document.path) {
            try FileManager.default.removeItem(at: document)
        }
        // Unknown files stay for the owner to inspect; only an empty project folder is removed.
        if (try? FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty) == true {
            try FileManager.default.removeItem(at: directory)
        }
    }

    /// The history section stays available locally for review, never as current guidance.
    public static func current(_ markdown: String) -> String {
        var excluded = false
        return markdown.components(separatedBy: .newlines).filter { line in
            // Rich-text copies from chat apps often bold headings, e.g. "## **Superseded**".
            let heading = line.replacingOccurrences(of: "*", with: "")
                .trimmingCharacters(in: .whitespaces).lowercased()
            if heading == "## superseded" { excluded = true }
            if heading == "## active" || heading == "## exploring" { excluded = false }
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
