import Foundation

public enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bulletList([String])
    case numberedList([NumberedItem])
    case blockquote(String)
    case codeBlock(language: String?, code: String)

    public struct NumberedItem: Equatable {
        public let number: Int
        public let text: String
        public init(number: Int, text: String) {
            self.number = number
            self.text = text
        }
    }
}

// Teaching guidance adapted from Matt Pocock's wait-what and teach skills.
// See docs/THIRD-PARTY-NOTICES.md for sources and the upstream MIT notice.
public enum DiscussionGuidance {
    /// Native inline styling only: preserve line breaks and never activate model links.
    public static func displayText(_ source: String) -> AttributedString {
        var text = (try? AttributedString(markdown: source, options: .init(
            interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(source)
        for run in text.runs where run.link != nil {
            text[run.range].link = nil
        }
        return text
    }

    /// Parses model Markdown into native static blocks. Code stays literal, HTML is never rendered,
    /// and inline text uses `displayText(_:)` so links stay inert.
    public static func blocks(_ source: String) -> [MarkdownBlock] {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var result: [MarkdownBlock] = []
        var paragraph: [String] = []
        var bullets: [String] = []
        var numbered: [MarkdownBlock.NumberedItem] = []
        var quote: [String] = []
        var inCode = false
        var codeLanguage: String?
        var codeLines: [String] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            result.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph.removeAll()
        }
        func flushBullets() {
            guard !bullets.isEmpty else { return }
            result.append(.bulletList(bullets))
            bullets.removeAll()
        }
        func flushNumbered() {
            guard !numbered.isEmpty else { return }
            result.append(.numberedList(numbered))
            numbered.removeAll()
        }
        func flushQuote() {
            guard !quote.isEmpty else { return }
            result.append(.blockquote(quote.joined(separator: "\n")))
            quote.removeAll()
        }
        func flushAllText() {
            flushParagraph()
            flushBullets()
            flushNumbered()
            flushQuote()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inCode {
                if trimmed.hasPrefix("```") {
                    result.append(.codeBlock(language: codeLanguage, code: codeLines.joined(separator: "\n")))
                    inCode = false; codeLanguage = nil; codeLines.removeAll()
                } else {
                    codeLines.append(line)
                }
                continue
            }
            if trimmed.hasPrefix("```") {
                flushAllText()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                codeLanguage = lang.isEmpty ? nil : lang
                inCode = true
                continue
            }
            if trimmed.isEmpty {
                flushAllText()
                continue
            }
            if let heading = parseHeading(trimmed) {
                flushAllText()
                result.append(.heading(level: heading.level, text: heading.text))
                continue
            }
            if let bullet = parseBullet(trimmed) {
                flushParagraph(); flushNumbered(); flushQuote()
                bullets.append(bullet)
                continue
            }
            if let item = parseNumbered(trimmed) {
                flushParagraph(); flushBullets(); flushQuote()
                numbered.append(item)
                continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph(); flushBullets(); flushNumbered()
                let stripped = trimmed.dropFirst().drop(while: { $0 == " " })
                quote.append(String(stripped))
                continue
            }
            flushBullets(); flushNumbered(); flushQuote()
            paragraph.append(line)
        }
        if inCode {
            result.append(.codeBlock(language: codeLanguage, code: codeLines.joined(separator: "\n")))
        }
        flushAllText()
        return result
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        var count = 0
        for char in line {
            if char == "#" { count += 1 } else { break }
        }
        guard (1...4).contains(count) else { return nil }
        let rest = line.dropFirst(count)
        guard rest.first == " " else { return nil }
        let title = rest.dropFirst().trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (min(count, 3), title)
    }

    private static func parseBullet(_ line: String) -> String? {
        for prefix in ["- ", "* ", "• "] {
            if line.hasPrefix(prefix) {
                let item = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                return item.isEmpty ? nil : item
            }
        }
        return nil
    }

    private static func parseNumbered(_ line: String) -> MarkdownBlock.NumberedItem? {
        var digits = ""
        var index = line.startIndex
        while index < line.endIndex, line[index].isNumber, digits.count < 4 {
            digits.append(line[index])
            index = line.index(after: index)
        }
        guard !digits.isEmpty, let number = Int(digits), index < line.endIndex,
              line[index] == "." else { return nil }
        let afterDot = line.index(after: index)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        let text = String(line[line.index(after: afterDot)...]).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return MarkdownBlock.NumberedItem(number: number, text: text)
    }

    public static let explain = DiscussionSkills.explain
    public static let teach = DiscussionSkills.teach
    // Draft refinement belongs to the structured Suggest answer request, not discussion.
    public static let refine = DiscussionSkills.refine

    public static let instructions = """
    DISCUSSION GUIDANCE
    Follow the human's current request naturally, in their language, without announcing a mode or skill. When the human writes in Greek, reply in plain Greek and keep identifiers, commands, file names, option labels and other technical terms in English as written. Keep ordinary follow-ups brief. Use EXPLAIN for confusion and TEACH for an explicit request for deeper learning; use the recent discussion only to interpret a follow-up, not to override a changed request. Introduce only the detail needed for the current step. A continuation question is an invitation to proceed, not a quiz: offer exercises or understanding checks only when requested. State uncertainty and distinguish examples from known project facts. Describe only sources actually present in the provided context; you have no browsing or research tools. Keep the human's own decisions and final answer separate from your explanation. Learning preferences and progress are not tracked outside this conversation, and you cannot create lessons, files, or learning records.

    \(explain)

    \(teach)
    """
}
