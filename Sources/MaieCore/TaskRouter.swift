import Foundation

public enum TaskRole: String, Codable, CaseIterable, Equatable {
    case fast
    case architect
    case challenger

    public var label: String {
        switch self {
        case .fast: return "Fast"
        case .architect: return "Architect"
        case .challenger: return "Challenger"
        }
    }

    public var summary: String {
        switch self {
        case .fast: return "Quick explanations, routine checks, draft polish"
        case .architect: return "Architecture, trade-offs, multi-step decisions"
        case .challenger: return "Independent critique & second opinion"
        }
    }
}

public struct RoutingSuggestion: Equatable {
    public let role: TaskRole
    public let suggestSecondOpinion: Bool
    public let signal: String
    public let reason: String

    public init(role: TaskRole, suggestSecondOpinion: Bool, signal: String, reason: String) {
        self.role = role
        self.suggestSecondOpinion = suggestSecondOpinion
        self.signal = signal
        self.reason = reason
    }
}

/// Deterministic, zero-cost local classifier that recommends the right model role
/// based on question complexity and stakes, and remembers explicit local user overrides.
public enum TaskRouter {
    // High-stakes architectural / irreversible signals (English + Greek Unicode escapes).
    private static let highStakesKeywords: [String] = [
        "redesign", "architecture", "architectural", "migration", "migrate", "security",
        "authentication", "oauth", "encryption", "schema", "database", "breaking",
        "irreversible", "protocol", "transport", "sandbox", "permission", "trust boundary",
        "refactor", "rewrite", "consolidat", "trade-off", "tradeoff", "evaluate",
        // Greek stems: architecture, redesign, security, migration, database
        "\u{03B1}\u{03C1}\u{03C7}\u{03B9}\u{03C4}\u{03B5}\u{03BA}\u{03C4}\u{03BF}\u{03BD}",
        "\u{03B1}\u{03BD}\u{03B1}\u{03C3}\u{03C7}\u{03B5}\u{03B4}\u{03B9}\u{03B1}\u{03C3}",
        "\u{03B1}\u{03C3}\u{03C6}\u{03AC}\u{03BB}\u{03B5}\u{03B9}",
        "\u{03B1}\u{03C3}\u{03C6}\u{03B1}\u{03BB}\u{03B5}\u{03B9}",
        "\u{03BC}\u{03B5}\u{03C4}\u{03AC}\u{03B2}\u{03B1}\u{03C3}",
        "\u{03B2}\u{03AC}\u{03C3}\u{03B7}"
    ]

    // Routine / low-stakes operational signals.
    private static let routineKeywords: [String] = [
        "commit", "push", "format", "lint", "typo", "rename", "comment", "gitignore",
        "readme", "changelog", "spacing", "indent", "sort", "cleanup", "clean up",
        "what is", "what does", "explain simply", "define",
        // Greek: what is, explain
        "\u{03C4}\u{03B9} \u{03B5}\u{03AF}\u{03BD}\u{03B1}\u{03B9}",
        "\u{03C4}\u{03AF} \u{03B5}\u{03AF}\u{03BD}\u{03B1}\u{03B9}",
        "\u{03B5}\u{03BE}\u{03AE}\u{03B3}\u{03B7}\u{03C3}\u{03B5}"
    ]

    public static func classify(
        prompt: String,
        question: String = "",
        questionCount: Int = 1,
        optionCount: Int = 0,
        isSuggestDraft: Bool = false,
        hasArchitectureContext: Bool = false,
        overrides: [String: TaskRole] = [:]
    ) -> RoutingSuggestion {
        let combined = (prompt + "\n" + question).lowercased()

        func resolved(defaultRole: TaskRole, secondOpinion: Bool, signal: String, reason: String) -> RoutingSuggestion {
            if let learned = overrides[signal] {
                let effectiveSecondOpinion = secondOpinion || learned == .challenger
                let effectiveRole: TaskRole = learned == .challenger ? .architect : learned
                return RoutingSuggestion(
                    role: effectiveRole,
                    suggestSecondOpinion: effectiveSecondOpinion,
                    signal: signal,
                    reason: "\(reason) (learned preference)"
                )
            }
            return RoutingSuggestion(role: defaultRole, suggestSecondOpinion: secondOpinion, signal: signal, reason: reason)
        }

        if isSuggestDraft {
            return resolved(defaultRole: .fast, secondOpinion: false, signal: "refine-draft", reason: "Draft tightening")
        }

        if let matchedHigh = highStakesKeywords.first(where: { combined.contains($0) }) {
            return resolved(
                defaultRole: .architect,
                secondOpinion: true,
                signal: "high-stakes:\(matchedHigh)",
                reason: "High-stakes architectural topic"
            )
        }

        if questionCount > 1 {
            return resolved(
                defaultRole: .architect,
                secondOpinion: questionCount >= 3,
                signal: "multi-question",
                reason: "Multi-question decision set"
            )
        }

        if let matchedRoutine = routineKeywords.first(where: { combined.contains($0) }) {
            return resolved(
                defaultRole: .fast,
                secondOpinion: false,
                signal: "routine:\(matchedRoutine)",
                reason: "Routine question or explanation"
            )
        }

        if optionCount >= 3 || combined.count > 360 || (hasArchitectureContext && !question.isEmpty) {
            return resolved(
                defaultRole: .architect,
                secondOpinion: false,
                signal: "decision-analysis",
                reason: "Decision analysis"
            )
        }

        return resolved(defaultRole: .fast, secondOpinion: false, signal: "general-chat", reason: "Quick discussion")
    }
}

@MainActor public final class RoutingPreferenceStore: ObservableObject {
    @Published public private(set) var overrides: [String: TaskRole] = [:]
    private let file: URL

    public init(file: URL = LocalStorage.root.appendingPathComponent("routing.json")) {
        self.file = file
        if FileManager.default.fileExists(atPath: file.path),
           let loaded = try? LocalStorage.read([String: TaskRole].self, at: file) {
            overrides = loaded
        }
    }

    public func recordOverride(signal: String, role: TaskRole) {
        guard !signal.isEmpty else { return }
        overrides[signal] = role
        persist()
    }

    public func reset() {
        overrides.removeAll()
        persist()
    }

    private func persist() {
        try? LocalStorage.directory(file.deletingLastPathComponent())
        try? LocalStorage.write(overrides, to: file)
    }
}
