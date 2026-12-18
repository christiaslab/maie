import CryptoKit
import Foundation

public enum PersonalNote: String, CaseIterable, Identifiable {
    case preferences, personality

    public var id: String { rawValue }
    public var filename: String { rawValue + ".md" }
    public static let limit = 8192
}

public struct PersonalDraft: Equatable {
    public let note: PersonalNote
    public let url: URL
    public let original: String?
    let location: MarkdownFolder.Location?

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.note == rhs.note && lhs.url == rhs.url && lhs.location == rhs.location &&
            lhs.original.map { Data($0.utf8) } == rhs.original.map { Data($0.utf8) }
    }
}

public struct PersonalRevision: Identifiable, Codable {
    public let id: UUID
    public let date: Date
    public let text: String
}

/// Profile notes are shared by project chats. Revisions never go to the
/// selected Markdown directory or participate in retrieval.
public struct PersonalMemory {
    let root: URL
    let location: MarkdownFolder.Location?
    public var folder: URL? { location?.url }
    private var local: URL { root.appendingPathComponent("Profile", isDirectory: true) }

    public func draft(_ note: PersonalNote) throws -> PersonalDraft {
        let url = (folder ?? local).appendingPathComponent(note.filename)
        let text: String?
        if let location {
            text = try MarkdownFolder(location).read(note.filename, limit: PersonalNote.limit)
        } else if FileManager.default.fileExists(atPath: local.path) {
            text = try MarkdownFolder(local).read(note.filename, limit: PersonalNote.limit)
        } else {
            text = nil
        }
        return PersonalDraft(note: note, url: url, original: text, location: location)
    }

    private func archive(_ note: PersonalNote) -> URL {
        let key = SHA256.hash(data: Data((folder?.path ?? "local").utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("ProfileHistory/\(key)-\(note.rawValue).json")
    }

    public func revisions(_ note: PersonalNote) throws -> [PersonalRevision] {
        let url = archive(note)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try LocalStorage.read([PersonalRevision].self, at: url)
    }

    func save(_ text: String, replacing snapshot: PersonalDraft) throws {
        guard text.utf8.count <= PersonalNote.limit else { throw MaieError.message("Shorten this note to 8 KiB.") }
        guard try draft(snapshot.note) == snapshot else {
            throw MaieError.message("This note changed. Your draft is still here. Compare it with the current version.")
        }
        let original = snapshot.original ?? ""
        if snapshot.original != nil && text.utf8.elementsEqual(original.utf8) { return }
        if snapshot.original == nil && text.isEmpty { return }
        let directory: MarkdownFolder
        if let location {
            directory = MarkdownFolder(location)
        } else {
            if !FileManager.default.fileExists(atPath: local.path) { try LocalStorage.directory(local) }
            directory = try MarkdownFolder(local)
        }
        var history = try revisions(snapshot.note)
        let file = archive(snapshot.note)
        if !original.isEmpty {
            try LocalStorage.directory(file.deletingLastPathComponent())
        }
        try directory.write(text, name: snapshot.note.filename, replacing: snapshot.original, limit: PersonalNote.limit)
        if !original.isEmpty {
            history.insert(PersonalRevision(id: UUID(), date: Date(), text: original), at: 0)
            try LocalStorage.write(Array(history.prefix(50)), to: file, limit: LocalStorage.defaultReadLimit)
        }
    }

    func remove(replacing snapshot: PersonalDraft) throws {
        guard let expected = snapshot.original else { return }
        guard try draft(snapshot.note) == snapshot else {
            throw MaieError.message("Preferences changed on disk. Your external edits were kept.")
        }
        let directory: MarkdownFolder
        if let location {
            directory = MarkdownFolder(location)
        } else {
            directory = try MarkdownFolder(local)
        }
        try directory.remove(name: snapshot.note.filename, replacing: expected, limit: PersonalNote.limit)
    }

    var context: String {
        PersonalNote.allCases.compactMap { note -> String? in
            do {
                guard let text = try draft(note).original, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                let heading = note == .preferences ? "PERSONAL PREFERENCES" : "COLLABORATION STYLE"
                return "\(heading) (\(note.filename)):\n" + text
            } catch {
                return "\(note.filename) unavailable. No text supplied."
            }
        }.joined(separator: "\n\n")
    }
}
