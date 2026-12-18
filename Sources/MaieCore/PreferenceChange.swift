import Foundation

/// A narrow, local vocabulary keeps raw messages out of synced files.
/// No provider reply, prior message or attachment enters this parser.
public struct PreferenceChange {
    let personal: PersonalDraft?
    let projectDraft: ProjectMemoryDraft?
    let projectID: UUID
    let before: String?
    let after: String
    public let summary: String

    private enum Length: String, CaseIterable {
        case short = "Prefer concise replies."
        case detailed = "Prefer detailed replies."

        var line: String { "- Answer length: " + rawValue }

        private static func normalize(_ text: String) -> String {
            // Fold case and diacritics, and normalize Greek final sigma (U+03C2) to sigma (U+03C3).
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .replacingOccurrences(of: "\u{03C2}", with: "\u{03C3}")
                .trimmingCharacters(in: CharacterSet(charactersIn: " .!"))
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
        }

        private static let shortPhrases: Set<String> = Set([
            "i prefer shorter answers", "i prefer short answers", "i prefer concise answers",
            "i prefer concise replies", "i prefer shorter replies",
            "please keep your answers short", "please keep your replies short",
            "keep your answers short", "keep your replies short",
            // Greek: prefer/want short/shorter answers
            "\u{03C0}\u{03C1}\u{03BF}\u{03C4}\u{03B9}\u{03BC}\u{03C9} \u{03C3}\u{03C5}\u{03BD}\u{03C4}\u{03BF}\u{03BC}\u{03B5}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03B7}\u{03C3}\u{03B5}\u{03B9}\u{03C2}",
            "\u{03B8}\u{03B5}\u{03BB}\u{03C9} \u{03C3}\u{03C5}\u{03BD}\u{03C4}\u{03BF}\u{03BC}\u{03B5}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03B7}\u{03C3}\u{03B5}\u{03B9}\u{03C2}",
            "\u{03B8}\u{03B5}\u{03BB}\u{03C9} \u{03C0}\u{03B9}\u{03BF} \u{03C3}\u{03C5}\u{03BD}\u{03C4}\u{03BF}\u{03BC}\u{03B5}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03B7}\u{03C3}\u{03B5}\u{03B9}\u{03C2}",
            "\u{03C0}\u{03C1}\u{03BF}\u{03C4}\u{03B9}\u{03BC}\u{03C9} \u{03C0}\u{03B9}\u{03BF} \u{03C3}\u{03C5}\u{03BD}\u{03C4}\u{03BF}\u{03BC}\u{03B5}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03B7}\u{03C3}\u{03B5}\u{03B9}\u{03C2}"
        ].map(normalize))

        private static let detailedPhrases: Set<String> = Set([
            "i prefer detailed answers", "i prefer longer answers", "i prefer more detailed answers",
            "please give me more detailed answers", "give me more detailed answers",
            "i prefer detailed replies", "i prefer longer replies",
            // Greek: prefer/want detailed/more detailed answers
            "\u{03C0}\u{03C1}\u{03BF}\u{03C4}\u{03B9}\u{03BC}\u{03C9} \u{03B1}\u{03BD}\u{03B1}\u{03BB}\u{03C5}\u{03C4}\u{03B9}\u{03BA}\u{03B5}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03B7}\u{03C3}\u{03B5}\u{03B9}\u{03C2}",
            "\u{03B8}\u{03B5}\u{03BB}\u{03C9} \u{03B1}\u{03BD}\u{03B1}\u{03BB}\u{03C5}\u{03C4}\u{03B9}\u{03BA}\u{03B5}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03B7}\u{03C3}\u{03B5}\u{03B9}\u{03C2}",
            "\u{03B8}\u{03B5}\u{03BB}\u{03C9} \u{03C0}\u{03B9}\u{03BF} \u{03B1}\u{03BD}\u{03B1}\u{03BB}\u{03C5}\u{03C4}\u{03B9}\u{03BA}\u{03B5}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03B7}\u{03C3}\u{03B5}\u{03B9}\u{03C2}",
            "\u{03C0}\u{03C1}\u{03BF}\u{03C4}\u{03B9}\u{03BC}\u{03C9} \u{03C0}\u{03B9}\u{03BF} \u{03B1}\u{03BD}\u{03B1}\u{03BB}\u{03C5}\u{03C4}\u{03B9}\u{03BA}\u{03B5}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03B7}\u{03C3}\u{03B5}\u{03B9}\u{03C2}"
        ].map(normalize))

        init?(message: String) {
            guard message.utf8.count <= 160, !message.contains(where: \.isNewline) else { return nil }
            let normalized = Self.normalize(message)
            if Self.shortPhrases.contains(normalized) { self = .short }
            else if Self.detailedPhrases.contains(normalized) { self = .detailed }
            else { return nil }
        }
    }

    @MainActor static func propose(message: String, project: SavedProject, store: ProjectStore) -> Self? {
        guard let length = Length(message: message) else { return nil }
        let personal: PersonalDraft?
        let projectDraft: ProjectMemoryDraft?
        let before: String?
        do {
            if project.isGeneral {
                let draft = try store.personalMemory.draft(.preferences)
                personal = draft
                projectDraft = nil
                before = draft.original
            } else {
                let draft = try store.memory(for: project.id).draft()
                personal = nil
                projectDraft = draft
                before = draft.original
            }
        } catch { return nil }

        let beforeText = before ?? ""
        let eol = beforeText.contains("\r\n") ? "\r\n" : "\n"
        let lines = beforeText.components(separatedBy: "\n")

        // Scan outside fenced code blocks and ## Superseded sections.
        // Only replace an exact, unambiguous managed line; never rewrite a
        // human-authored variant, a quote, or a historical decision.
        var inFence = false
        var inSuperseded = false
        var activeMatches: [Int] = []
        var activeHeadings: [Int] = []
        for index in lines.indices {
            let clean = lines[index].hasSuffix("\r") ? String(lines[index].dropLast()) : lines[index]
            let trimmed = clean.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            guard !inFence else { continue }
            let heading = clean.replacingOccurrences(of: "*", with: "")
                .trimmingCharacters(in: .whitespaces).lowercased()
            if heading == "## superseded" { inSuperseded = true; continue }
            if heading == "## active" { inSuperseded = false; activeHeadings.append(index); continue }
            if heading == "## exploring" { inSuperseded = false; continue }
            if !inSuperseded && clean.lowercased().contains("answer length:") {
                activeMatches.append(index)
            }
        }

        let after: String
        if let index = activeMatches.first {
            let existing = lines[index].hasSuffix("\r") ? String(lines[index].dropLast()) : lines[index]
            guard activeMatches.count == 1,
                  Length.allCases.contains(where: { $0.line == existing }),
                  existing != length.line else { return nil }
            var updated = lines
            updated[index] = lines[index].hasSuffix("\r") ? length.line + "\r" : length.line
            after = updated.joined(separator: "\n")
        } else if project.isGeneral {
            if beforeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                after = length.line + eol
            } else {
                let trimmed = beforeText.replacingOccurrences(of: #"[\r\n]+\z"#, with: "", options: .regularExpression)
                after = trimmed + eol + eol + length.line + eol
            }
        } else if beforeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            after = "## Active" + eol + length.line + eol
        } else if activeHeadings.count == 1 {
            // Insert at the end of the single ## Active section without duplicating headings.
            let start = activeHeadings[0]
            var sectionEnd = lines.count
            var fence = false
            for idx in (start + 1)..<lines.count {
                let clean = lines[idx].hasSuffix("\r") ? String(lines[idx].dropLast()) : lines[idx]
                let trimmed = clean.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { fence.toggle(); continue }
                if !fence && trimmed.hasPrefix("## ") { sectionEnd = idx; break }
            }
            var insertAt = sectionEnd
            while insertAt > start + 1 {
                let prev = lines[insertAt - 1].trimmingCharacters(in: .whitespacesAndNewlines)
                if prev.isEmpty { insertAt -= 1 } else { break }
            }
            var updated = lines
            let hasCR = lines[start].hasSuffix("\r")
            updated.insert(hasCR ? length.line + "\r" : length.line, at: insertAt)
            after = updated.joined(separator: "\n")
        } else {
            let trimmed = beforeText.replacingOccurrences(of: #"[\r\n]+\z"#, with: "", options: .regularExpression)
            after = trimmed + eol + eol + "## Active" + eol + length.line + eol
        }

        guard after.utf8.count <= (project.isGeneral ? PersonalNote.limit : ProjectMemory.limit) else { return nil }
        let scope = project.isGeneral ? "All chats" : "This project"
        return Self(personal: personal, projectDraft: projectDraft, projectID: project.id,
                    before: before, after: after, summary: scope + " · " + length.rawValue)
    }
}
