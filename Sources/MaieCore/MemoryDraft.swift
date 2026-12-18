import Foundation

/// All operations here return editable drafts. Only the editor can accept them.
public enum MemoryInterview: String, Identifiable {
    case personal, project
    public var id: String { rawValue }

    public var questions: [String] {
        switch self {
        case .personal:
            return ["How do you like unfamiliar ideas explained?",
                    "When should Maie challenge your thinking?",
                    "What should Maie keep in mind across projects?"]
        case .project:
            return ["What outcome matters most for this project?",
                    "Which decision should stand, and why?",
                    "Which alternative did you set aside? What would change your mind?",
                    "What are you still testing?"]
        }
    }

    public func draft(answers: [String], addingTo original: String) throws -> String {
        guard answers.count == questions.count else { throw MaieError.message("Check your answers.") }
        let labels = self == .personal ? ["Explanations", "Feedback", "Across projects"]
            : ["Goal", "Decision and reason", "Alternative and revisit condition", "Experiment"]
        let lines = try zip(labels, answers).map { label, answer in
            let value = answer.split(whereSeparator: \.isNewline).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            guard value.utf8.count <= 1024 else { throw MaieError.message("Keep each answer under 1 KiB.") }
            return value.isEmpty ? "" : "- \(label): \(value)"
        }
        guard lines.contains(where: { !$0.isEmpty }) else { throw MaieError.message("Answer at least one question.") }
        if self == .personal {
            return try checked([original, lines.filter { !$0.isEmpty }.joined(separator: "\n")], limit: 8192)
        }
        let active = lines.dropLast().filter { !$0.isEmpty }.joined(separator: "\n")
        let incoming = [
            active.isEmpty ? "" : "## Active\n" + active,
            lines[3].isEmpty ? "" : "## Exploring\n" + lines[3]
        ].filter { !$0.isEmpty }.joined(separator: "\n\n")
        let merged = ProjectMemory.mergeSections(incoming: incoming, into: original)
        guard merged.utf8.count <= ProjectMemory.limit else {
            throw MaieError.message("Shorten the draft before adding answers.")
        }
        return merged
    }

    private func checked(_ sections: [String], limit: Int) throws -> String {
        let result = sections.filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard result.utf8.count <= limit else { throw MaieError.message("Shorten the draft before adding answers.") }
        return result
    }
}

public extension ProjectMemory {
    /// Merge recognized Active / Exploring / Superseded sections without duplicating
    /// headings. Unheaded incoming content lands in Exploring so unreviewed text
    /// never promotes itself into Active.
    static func mergeSections(incoming: String, into draft: String) -> String {
        enum Bucket { case preamble, active, exploring, superseded }
        struct Parsed {
            var preamble: [String] = []
            var active: [String] = []
            var exploring: [String] = []
            var superseded: [String] = []
        }
        func parse(_ raw: String) -> Parsed {
            var parsed = Parsed()
            var bucket = Bucket.preamble
            var inFence = false
            for line in raw.components(separatedBy: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    inFence.toggle()
                } else if !inFence {
                    let heading = line.replacingOccurrences(of: "*", with: "")
                        .trimmingCharacters(in: .whitespaces).lowercased()
                    if heading == "## active" { bucket = .active; continue }
                    if heading == "## exploring" { bucket = .exploring; continue }
                    if heading == "## superseded" { bucket = .superseded; continue }
                }
                switch bucket {
                case .preamble: parsed.preamble.append(line)
                case .active: parsed.active.append(line)
                case .exploring: parsed.exploring.append(line)
                case .superseded: parsed.superseded.append(line)
                }
            }
            return parsed
        }
        func trimBlanks(_ lines: [String]) -> String {
            var slice = lines[...]
            while let first = slice.first, first.trimmingCharacters(in: .whitespaces).isEmpty { slice = slice.dropFirst() }
            while let last = slice.last, last.trimmingCharacters(in: .whitespaces).isEmpty { slice = slice.dropLast() }
            return slice.joined(separator: "\n")
        }
        func combine(_ parts: [String]) -> String {
            parts.filter { !$0.isEmpty }.joined(separator: "\n")
        }

        let currentText = draft == template ? "" : draft.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let cleanIncoming = incoming.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let base = parse(currentText)
        let added = parse(cleanIncoming)

        let preamble = trimBlanks(base.preamble)
        let active = combine([trimBlanks(base.active), trimBlanks(added.active)])
        let exploring = combine([trimBlanks(base.exploring), trimBlanks(added.preamble), trimBlanks(added.exploring)])
        let superseded = combine([trimBlanks(base.superseded), trimBlanks(added.superseded)])

        var blocks: [String] = []
        if !preamble.isEmpty { blocks.append(preamble) }
        if !active.isEmpty { blocks.append("## Active\n" + active) }
        if !exploring.isEmpty { blocks.append("## Exploring\n" + exploring) }
        if !superseded.isEmpty { blocks.append("## Superseded\n" + superseded) }
        return blocks.joined(separator: "\n\n")
    }

    static func handoff(from url: URL, addingTo draft: String) throws -> String {
        guard url.pathExtension.lowercased() == "md",
              let raw = try MarkdownFolder(url.deletingLastPathComponent()).read(url.lastPathComponent, limit: limit) else {
            throw MaieError.message("Choose a nonempty Markdown handoff.")
        }
        let source = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MaieError.message("Choose a nonempty Markdown handoff.")
        }
        let result = mergeSections(incoming: source, into: draft)
        guard !result.isEmpty else {
            throw MaieError.message("Choose a nonempty Markdown handoff.")
        }
        guard result.utf8.count <= limit else {
            throw MaieError.message("The combined handoff and memory exceed 16 KiB. Shorten the handoff first.")
        }
        return result
    }
}
