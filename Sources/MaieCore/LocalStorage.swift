import Foundation
import Security

public enum MaieError: LocalizedError {
    case message(String)
    public var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

public struct LocalSizeLimitError: LocalizedError {
    public init() {}
    public var errorDescription: String? { "Local data exceeds the supported size." }
}

public enum LocalStorage {
    public static let defaultReadLimit = 8_000_000
    public static var root: URL {
        if let path = ProcessInfo.processInfo.environment["MAIE_DATA_DIR"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return defaultRoot
    }
    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Maie", isDirectory: true)
    }
    public static func directory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }
    public static func write<T: Encodable>(_ value: T, to url: URL, limit: Int? = nil) throws {
        let data = try JSONEncoder().encode(value)
        if let limit, data.count > limit { throw LocalSizeLimitError() }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    public static func read<T: Decodable>(_ type: T.Type, at url: URL, limit: Int = defaultReadLimit) throws -> T {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw MaieError.message("Local data exceeds the supported size.") }
        return try JSONDecoder().decode(type, from: data)
    }

    /// Truncates a string to at most `maxBytes` UTF-8 bytes without splitting any Unicode scalar or grapheme cluster.
    public static func truncateUTF8(_ text: String, maxBytes: Int, suffix: String = "…") -> String {
        guard text.utf8.count > maxBytes else { return text }
        guard maxBytes > 0 else { return "" }
        var bytes = 0
        var end = text.startIndex
        for index in text.indices {
            let next = text.index(after: index)
            let charBytes = text[index..<next].utf8.count
            if bytes + charBytes > maxBytes { break }
            bytes += charBytes
            end = next
        }
        return String(text[..<end]) + suffix
    }
}

public enum CredentialVault {
    public static let service = "local.maie.prototype.openai"
    public static func save(_ data: Data, account: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account]
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var entry = query
            entry[kSecValueData as String] = data
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else {
                throw MaieError.message("Could not save credentials in macOS Keychain.")
            }
        } else if status != errSecSuccess { throw MaieError.message("Could not update macOS Keychain.") }
    }
    public static func read(account: String) throws -> Data? {
        var result: CFTypeRef?
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw MaieError.message("Could not read macOS Keychain.") }
        return result as? Data
    }
    public static func delete(account: String) throws {
        let status = SecItemDelete([kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw MaieError.message("Could not remove credentials from macOS Keychain.")
        }
    }
}
