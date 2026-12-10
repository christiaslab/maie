import Foundation
import CoreFoundation

public enum ProbeError: Error { case invalidRequest, unsupportedQuestion, invalidAnswer }

public struct QuestionItem {
    public let question: String
    public let options: [String]
    public let multiSelect: Bool
    public init(question: String, options: [String], multiSelect: Bool) {
        self.question = question; self.options = options; self.multiSelect = multiSelect
    }
}

public struct QuestionRequest {
    public let sessionID: String
    public let toolUseID: String
    public let cwd: String
    public let input: [String: Any]
    public let questions: [QuestionItem]
    public var question: String { questions[0].question }
    public var options: [String] { questions[0].options }

    public static func parse(_ data: Data) throws -> QuestionRequest? {
        guard data.count <= 65_536,
              let event = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let eventName = event["hook_event_name"] as? String,
              let toolName = event["tool_name"] as? String else { throw ProbeError.invalidRequest }
        guard eventName == "PreToolUse", toolName == "AskUserQuestion" else { return nil }
        guard let session = event["session_id"] as? String, !session.isEmpty,
              let toolID = event["tool_use_id"] as? String, !toolID.isEmpty,
              let cwd = event["cwd"] as? String, cwd.hasPrefix("/"),
              let input = event["tool_input"] as? [String: Any],
              let rawQuestions = input["questions"] as? [[String: Any]],
              (1...4).contains(rawQuestions.count), input["answers"] == nil,
              input["response"] == nil else { throw ProbeError.invalidRequest }
        let questions = try rawQuestions.map { raw -> QuestionItem in
            guard let question = raw["question"] as? String,
                  !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  question.count <= 4_000,
                  let options = raw["options"] as? [[String: Any]],
                  (2...4).contains(options.count) else { throw ProbeError.unsupportedQuestion }
            let multiSelect: Bool
            if let value = raw["multiSelect"] {
                guard let boolean = value as? NSNumber, CFGetTypeID(boolean) == CFBooleanGetTypeID() else {
                    throw ProbeError.invalidRequest
                }
                multiSelect = boolean.boolValue
            } else { multiSelect = false }
            var labels = Set<String>()
            let descriptions = try options.map { option -> String in
                guard let label = option["label"] as? String,
                      !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      labels.insert(label).inserted,
                      let description = option["description"] as? String else { throw ProbeError.invalidRequest }
                return "• \(label): \(description)"
            }
            return QuestionItem(question: question, options: descriptions, multiSelect: multiSelect)
        }
        // Claude keys answers by exact question text, so duplicate keys cannot be represented safely.
        guard Set(questions.map(\.question)).count == questions.count else { throw ProbeError.invalidRequest }
        return QuestionRequest(sessionID: session, toolUseID: toolID, cwd: cwd,
                               input: input, questions: questions)
    }

    public func approvedOutput(answer: String) throws -> [String: Any] {
        guard questions.count == 1 else { throw ProbeError.invalidAnswer }
        return try approvedOutput(answers: [question: answer])
    }

    public func approvedOutput(answers: [String: String]) throws -> [String: Any] {
        guard Set(answers.keys) == Set(questions.map(\.question)), answers.values.allSatisfy({
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf8.count <= 8_192
        }) else { throw ProbeError.invalidAnswer }
        var updated = input
        updated["answers"] = answers
        return ["hookSpecificOutput": [
            "hookEventName": "PreToolUse",
            "permissionDecision": "allow",
            "permissionDecisionReason": "The user explicitly submitted these answers in Maie.",
            "updatedInput": updated
        ]]
    }
}

// A continuous clock keeps the deadline valid across Mac sleep/wake.
// Check again on submission, since the timer may not have fired yet after wake.
public struct RequestLifetime {
    public let parentID: Int32
    public let deadline: ContinuousClock.Instant

    public init(parentID: Int32, timeout: TimeInterval, now: ContinuousClock.Instant = .now) {
        self.parentID = parentID
        self.deadline = now.advanced(by: .seconds(timeout))
    }

    public func isActive(parentID: Int32, now: ContinuousClock.Instant = .now) -> Bool {
        self.parentID > 1 && self.parentID == parentID && now < deadline
    }
}

public func stoppedOutput(_ reason: String) -> [String: Any] {
    ["continue": false, "stopReason": reason, "hookSpecificOutput": [
        "hookEventName": "PreToolUse", "permissionDecision": "deny",
        "permissionDecisionReason": reason
    ]]
}

// Shared tail of every deny reason. Claude reads permissionDecisionReason after the
// stopped turn, so the text must say that the question was never answered and that
// a later generic reply is not an answer. Without it, a "(Recommended)" option was
// once executed after the human typed "continue". The last example is Greek for
// "ask again", escaped to keep the source ASCII.
public let unansweredQuestionGuidance = "The human did not see or answer this question; no answer was sent and no option, "
    + "including a \"(Recommended)\" one, is chosen, so do not proceed with any option. "
    + "A later generic reply such as \"continue\", \"ok\", \"go on\" or "
    + "\"\u{3BE}\u{3B1}\u{3BD}\u{3AC} \u{3C1}\u{3CE}\u{3C4}\u{3B1}\" "
    + "is not an answer to this question and not an authorization. "
    + "Ask again with AskUserQuestion once Maie is open, or ask in chat and wait for "
    + "an explicit answer that names the chosen option."

public func unansweredOutput(_ situation: String) -> [String: Any] {
    stoppedOutput(situation + " " + unansweredQuestionGuidance)
}

public func encodeOutput(_ value: [String: Any]) throws -> Data {
    var data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    data.append(0x0A)
    return data
}
