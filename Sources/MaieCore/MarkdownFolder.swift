import Darwin
import Foundation

/// Only open a named child of a selected directory. Never enumerate its contents.
public struct MarkdownFolder {
    struct Location: Codable, Equatable {
        let url: URL
        let device: Int32
        let inode: UInt64

        init(_ url: URL) throws {
            self.url = url
            let info = try MarkdownFolder(url).withDirectory { try MarkdownFolder.metadata($0) }
            guard info.st_uid == geteuid() else { throw MarkdownFolder.unavailable }
            device = info.st_dev
            inode = info.st_ino
        }
    }

    private static func metadata(_ fd: Int32) throws -> stat {
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw unavailable }
        return info
    }

    private let location: Location?
    init(_ location: Location) {
        self.url = location.url
        self.location = location
    }

    let url: URL

    init(_ url: URL) throws {
        location = nil
        guard url.isFileURL, url.host == nil, !url.path.utf8.contains(0),
              !url.pathComponents.contains("..") else { throw Self.unavailable }
        self.url = url
    }

    private static let unavailable = MaieError.message("Choose an accessible local folder without symbolic links.")
    private static let unsafeFile = MaieError.message("Use a regular UTF-8 Markdown file you own, without links.")

    /// Lightweight local warning for obvious secret patterns in synced Markdown notes.
    public static func sensitiveDataWarning(in text: String) -> String? {
        let patterns = [
            #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----"#,
            #"\bsk-[A-Za-z0-9_-]{20,}\b"#,
            #"\bgh[pousr]_[A-Za-z0-9]{20,}\b"#,
            #"\bxox[baprs]-[A-Za-z0-9-]{10,}\b"#,
            #"\bAKIA[0-9A-Z]{16}\b"#,
            #"(?i)\bBearer\s+[A-Za-z0-9._~+/=-]{24,}\b"#
        ]
        for pattern in patterns where text.range(of: pattern, options: .regularExpression) != nil {
            return "Possible credential or secret detected. Remove secrets before saving to a synced folder."
        }
        return nil
    }

    func withDirectory<T>(_ action: (Int32) throws -> T) throws -> T {
        let directory = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard directory >= 0 else { throw Self.unavailable }
        defer { close(directory) }
        if let location {
            let info = try Self.metadata(directory)
            guard info.st_dev == location.device, info.st_ino == location.inode,
                  info.st_uid == geteuid() else { throw Self.unavailable }
        }
        return try action(directory)
    }

    func read(_ name: String, limit: Int) throws -> String? {
        try withDirectory { try Self.read(name, in: $0, limit: limit) }
    }

    static func read(_ name: String, in directory: Int32, limit: Int) throws -> String? {
        guard !name.contains("/"), !name.utf8.contains(0), name.lowercased().hasSuffix(".md") else {
            throw Self.unsafeFile
        }
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return nil }
        guard fd >= 0 else { throw Self.unsafeFile }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG else { throw Self.unsafeFile }
        let bytes = try file.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw MaieError.message("Markdown exceeds \(limit / 1024) KiB.") }
        guard bytes.count == info.st_size, let text = String(data: bytes, encoding: .utf8),
              !bytes.contains(0) else { throw Self.unsafeFile }
        return text
    }

    /// Verify the exact bytes again after staging. An exclusive rename protects
    /// new files. On replacement, inspect the displaced version before removing it.
    func write(_ text: String, name: String, replacing original: String?, limit: Int) throws {
        try withDirectory { try Self.write(text, name: name, in: $0, replacing: original, limit: limit) }
    }

    static func write(_ text: String, name: String, in directory: Int32, replacing original: String?, limit: Int) throws {
        guard text.utf8.count <= limit, !text.utf8.contains(0) else { throw Self.unsafeFile }
        let conflict = MaieError.message("\(name) changed on disk. Your draft is still here. Compare it with the file before saving.")
        let failure = MaieError.message("Could not save \(name) safely in this folder.")
        let temp = ".maie-\(UUID().uuidString).md"
        let fd = openat(directory, temp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw failure }
        var clean = true
        defer { if clean { unlinkat(directory, temp, 0) } }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
        let current = try read(name, in: directory, limit: limit)
        guard current.map({ Data($0.utf8) }) == original.map({ Data($0.utf8) }) else { throw conflict }
        guard let current else {
            guard renameatx_np(directory, temp, directory, name, UInt32(RENAME_EXCL)) == 0 else { throw conflict }
            clean = false
            return
        }
        func swap() -> Bool { renameatx_np(directory, temp, directory, name, UInt32(RENAME_SWAP)) == 0 }
        guard swap() else { throw failure }
        let displaced = try? read(temp, in: directory, limit: limit)
        if displaced?.utf8.elementsEqual(current.utf8) != true {
            clean = false
            if let installed = try? read(name, in: directory, limit: limit),
               installed.utf8.elementsEqual(text.utf8), swap() {
                clean = true
                throw conflict
            }
            throw MaieError.message("Concurrent edits. Both versions remain in this folder. Inspect \(name) and \(temp).")
        }
    }

    /// Atomically move aside and verify the exact bytes before unlinking so a
    /// concurrent external edit can never be deleted.
    func remove(name: String, replacing original: String, limit: Int) throws {
        try withDirectory { try Self.remove(name: name, in: $0, replacing: original, limit: limit) }
    }

    static func remove(name: String, in directory: Int32, replacing original: String, limit: Int) throws {
        let conflict = MaieError.message("\(name) changed on disk. Your external edits were kept.")
        let current = try read(name, in: directory, limit: limit)
        guard current?.utf8.elementsEqual(original.utf8) == true else { throw conflict }
        let temp = ".maie-rm-\(UUID().uuidString).md"
        guard renameatx_np(directory, name, directory, temp, UInt32(RENAME_EXCL)) == 0 else { throw conflict }
        let displaced = try? read(temp, in: directory, limit: limit)
        if displaced?.utf8.elementsEqual(original.utf8) == true {
            unlinkat(directory, temp, 0)
            return
        }
        if renameatx_np(directory, temp, directory, name, UInt32(RENAME_EXCL)) == 0 {
            throw conflict
        }
        throw MaieError.message("Concurrent edits. Both versions remain in this folder. Inspect \(name) and \(temp).")
    }
}
