import Foundation

public enum AnthropicWire {
    public static let resource = "https://api.anthropic.com/v1"
    public static let version = "2023-06-01"

    public static func messageBody(model: ModelChoice, input: [[String: Any]],
                                   instructions: String, structuredDraft: Bool) throws -> [String: Any] {
        var messages: [[String: Any]] = []
        for item in input {
            let rawRole = (item["role"] as? String) == "assistant" ? "assistant" : "user"
            let blocks = contentBlocks(from: item["content"])
            guard !blocks.isEmpty else { continue }
            if let lastRole = messages.last?["role"] as? String, lastRole == rawRole,
               var lastBlocks = messages.last?["content"] as? [[String: Any]] {
                lastBlocks.append(contentsOf: blocks)
                messages[messages.count - 1]["content"] = lastBlocks
            } else {
                messages.append(["role": rawRole, "content": blocks])
            }
        }
        if messages.first?["role"] as? String != "user" {
            messages.insert(["role": "user", "content": [["type": "text", "text": "Continue."]]], at: 0)
        }
        var systemPrompt = instructions
        if structuredDraft {
            systemPrompt += "\n\nRespond with ONLY a single raw JSON object matching {\"kind\":\"proposal\"|\"clarification\",\"text\":\"...\"}. No surrounding prose or code fences."
        }
        return [
            "model": model.id,
            "max_tokens": 4096,
            "system": systemPrompt,
            "messages": messages,
            "stream": true
        ]
    }

    private static func contentBlocks(from raw: Any?) -> [[String: Any]] {
        if let text = raw as? String {
            return text.isEmpty ? [] : [["type": "text", "text": text]]
        }
        guard let parts = raw as? [[String: Any]] else { return [] }
        return parts.compactMap { part in
            switch part["type"] as? String {
            case "input_text", "text":
                guard let text = part["text"] as? String, !text.isEmpty else { return nil }
                return ["type": "text", "text": text]
            case "input_image":
                guard let dataURL = part["image_url"] as? String,
                      dataURL.hasPrefix("data:image/jpeg;base64,") else { return nil }
                let b64 = String(dataURL.dropFirst("data:image/jpeg;base64,".count))
                return ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": b64]]
            default:
                return nil
            }
        }
    }
}

public enum OpenAICompatibleWire {
    public static let defaultBaseURL = "http://localhost:11434/v1"

    /// Validates an OpenAI-compatible base URL: allows `https://` anywhere, or `http://` on loopback hosts only.
    public static func validatedBaseURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              let url = components.url else {
            throw MaieError.message("Enter a valid endpoint URL (for example http://localhost:11434/v1 or https://…).")
        }
        if scheme == "https" { return url }
        let isLoopback = host == "localhost" || host == "127.0.0.1" || host == "::1"
        guard scheme == "http" && isLoopback else {
            throw MaieError.message("Use HTTPS for remote endpoints. Plain HTTP is allowed only for localhost.")
        }
        return url
    }

    public static func chatBody(model: ModelChoice, input: [[String: Any]],
                                instructions: String, structuredDraft: Bool) -> [String: Any] {
        var systemPrompt = instructions
        if structuredDraft {
            systemPrompt += "\n\nRespond with ONLY a single raw JSON object matching {\"kind\":\"proposal\"|\"clarification\",\"text\":\"...\"}. No surrounding prose or code fences."
        }
        var messages: [[String: Any]] = [["role": "system", "content": systemPrompt]]
        for item in input {
            let role = (item["role"] as? String) == "assistant" ? "assistant" : "user"
            if let text = item["content"] as? String {
                messages.append(["role": role, "content": text])
            } else if let parts = item["content"] as? [[String: Any]] {
                let converted: [[String: Any]] = parts.compactMap { part in
                    switch part["type"] as? String {
                    case "input_text", "text":
                        guard let text = part["text"] as? String else { return nil }
                        return ["type": "text", "text": text]
                    case "input_image":
                        guard let url = part["image_url"] as? String else { return nil }
                        return ["type": "image_url", "image_url": ["url": url]]
                    default:
                        return nil
                    }
                }
                messages.append(["role": role, "content": converted])
            }
        }
        return ["model": model.id, "messages": messages, "stream": true]
    }
}

public enum OpenRouterRolePreset: String, CaseIterable {
    case free
    case balanced
    case best

    public var label: String {
        switch self {
        case .free: return "Free"
        case .balanced: return "Balanced"
        case .best: return "Best"
        }
    }
}

public enum OpenRouterWire {
    public static let resource = "https://openrouter.ai/api/v1"
    public static let referer = "https://github.com/christiaslab/maie"
    public static let appTitle = "Maie"

    private static func parsePerMillion(_ raw: Any?) -> Double? {
        let perToken: Double?
        if let text = raw as? String { perToken = Double(text) }
        else if let num = raw as? Double { perToken = num }
        else if let num = raw as? NSNumber { perToken = num.doubleValue }
        else { perToken = nil }
        guard let perToken, perToken.isFinite, perToken >= 0 else { return nil }
        return perToken * 1_000_000.0
    }

    private static func supportsTextOutput(_ item: [String: Any]) -> Bool {
        guard let arch = item["architecture"] as? [String: Any] else { return true }
        if let outputs = arch["output_modalities"] as? [String], !outputs.isEmpty {
            return outputs.contains { $0.lowercased() == "text" }
        }
        if let modality = (arch["modality"] as? String)?.lowercased(), modality.contains("->") {
            let outputSide = modality.components(separatedBy: "->").last ?? ""
            return outputSide.contains("text")
        }
        return true
    }

    public static func parseModels(_ value: [String: Any]) -> [ModelChoice] {
        (value["data"] as? [[String: Any]] ?? []).compactMap { item -> ModelChoice? in
            guard let id = item["id"] as? String, !id.isEmpty, id != "openrouter/auto" else { return nil }
            guard supportsTextOutput(item) else { return nil }
            let name = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let pricing = item["pricing"] as? [String: Any]
            let prompt = parsePerMillion(pricing?["prompt"])
            let completion = parsePerMillion(pricing?["completion"])
            return ModelChoice(
                id: id,
                name: (name?.isEmpty == false ? name! : id),
                promptPricePerMillion: prompt,
                completionPricePerMillion: completion
            )
        }.sorted { lhs, rhs in
            if lhs.isFree != rhs.isFree { return lhs.isFree }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public static func defaultRoles(from models: [ModelChoice]) -> (fast: String, architect: String, challenger: String) {
        roles(for: .balanced, from: models)
    }

    public static func roles(for preset: OpenRouterRolePreset, from models: [ModelChoice]) -> (fast: String, architect: String, challenger: String) {
        switch preset {
        case .free:
            let freeModels = models.filter(\.isFree)
            let fast = freeModels.first { $0.id == "openrouter/free" }?.id
                ?? freeModels.first?.id
                ?? models.first?.id
                ?? ""
            let freeArchitectPrefs = ["nvidia/nemotron", "qwen/", "deepseek/", "meta-llama/", "google/gemma"]
            let architect = freeArchitectPrefs.compactMap { prefix in
                freeModels.first { $0.id != "openrouter/free" && $0.id.lowercased().hasPrefix(prefix) }?.id
            }.first ?? freeModels.first { $0.id != "openrouter/free" }?.id ?? fast

            let archFamily = architect.split(separator: "/").first.map(String.init) ?? ""
            let freeChallengerPrefs = ["qwen/", "deepseek/", "nvidia/nemotron", "meta-llama/", "google/gemma"]
            let challenger = freeModels.first { $0.id == "openrouter/free" && $0.id != architect }?.id
                ?? freeChallengerPrefs.compactMap { prefix -> String? in
                    let fam = prefix.split(separator: "/").first.map(String.init) ?? ""
                    guard fam != archFamily else { return nil }
                    return freeModels.first { $0.id.lowercased().hasPrefix(prefix) && $0.id != architect }?.id
                }.first
                ?? freeModels.first {
                    let fam = $0.id.split(separator: "/").first.map(String.init) ?? ""
                    return fam != archFamily && $0.id != architect
                }?.id
                ?? fast
            return (fast: fast, architect: architect, challenger: challenger)

        case .balanced:
            let fast = models.first {
                let lower = $0.id.lowercased()
                return lower.contains("flash") || lower.contains("haiku") || lower.contains("mini")
            }?.id ?? models.first { $0.isFree }?.id ?? models.first?.id ?? ""

            let architectPreferences = [
                "anthropic/claude-sonnet", "anthropic/claude-opus", "anthropic/claude",
                "openai/gpt-5", "openai/gpt-4.1", "openai/gpt",
                "google/gemini-2.5-pro", "google/gemini"
            ]
            let architect = architectPreferences.compactMap { prefix in
                models.first { $0.id.lowercased().hasPrefix(prefix) && !$0.id.lowercased().contains("mini") && !$0.id.lowercased().contains("haiku") }?.id
            }.first ?? models.first { !$0.isFree }?.id ?? fast

            let archFamily = architect.split(separator: "/").first.map(String.init) ?? ""
            let challengerPreferences = [
                "google/gemini-2.5-pro", "openai/gpt-5", "openai/gpt-4.1",
                "anthropic/claude-sonnet", "deepseek/deepseek-r1", "deepseek/deepseek"
            ]
            let challenger = challengerPreferences.compactMap { prefix -> String? in
                let fam = prefix.split(separator: "/").first.map(String.init) ?? ""
                guard fam != archFamily else { return nil }
                return models.first { $0.id.lowercased().hasPrefix(prefix) && $0.id != architect }?.id
            }.first ?? models.first {
                let fam = $0.id.split(separator: "/").first.map(String.init) ?? ""
                return fam != archFamily && $0.id != fast
            }?.id ?? architect
            return (fast: fast, architect: architect, challenger: challenger)

        case .best:
            let balanced = roles(for: .balanced, from: models)
            let bestFastPrefs = [
                "anthropic/claude-haiku", "anthropic/claude-3.5-haiku",
                "google/gemini-2.5-flash", "openai/gpt-4.1-mini", "openai/gpt-4o-mini"
            ]
            let fast = bestFastPrefs.compactMap { prefix in
                models.first { $0.id.lowercased().hasPrefix(prefix) }?.id
            }.first ?? balanced.fast

            let bestArchitectPrefs = [
                "anthropic/claude-opus", "anthropic/claude-sonnet",
                "openai/gpt-5", "google/gemini-2.5-pro"
            ]
            let architect = bestArchitectPrefs.compactMap { prefix in
                models.first { $0.id.lowercased().hasPrefix(prefix) && !$0.id.lowercased().contains("mini") && !$0.id.lowercased().contains("haiku") }?.id
            }.first ?? balanced.architect

            let archFamily = architect.split(separator: "/").first.map(String.init) ?? ""
            let bestChallengerPrefs = [
                "openai/gpt-5", "google/gemini-2.5-pro",
                "anthropic/claude-opus", "anthropic/claude-sonnet", "deepseek/deepseek-r1"
            ]
            let challenger = bestChallengerPrefs.compactMap { prefix -> String? in
                let fam = prefix.split(separator: "/").first.map(String.init) ?? ""
                guard fam != archFamily else { return nil }
                return models.first { $0.id.lowercased().hasPrefix(prefix) && $0.id != architect }?.id
            }.first ?? balanced.challenger
            return (fast: fast, architect: architect, challenger: challenger)
        }
    }
}

public struct ResponseStream {
    public private(set) var text = ""
    public private(set) var completed = false
    private var failed = false

    public init() {}

    @discardableResult public mutating func consume(_ data: String) throws -> String? {
        if data == "[DONE]" { return nil }
        let event = try OpenAIWire.json(Data(data.utf8))
        switch event["type"] as? String {
        case "response.output_text.delta":
            let delta = event["delta"] as? String ?? ""
            text += delta
            if text.utf8.count > 262_144 { throw MaieError.message("Model response exceeded the prototype limit.") }
            return delta.isEmpty ? nil : delta
        case "response.completed":
            guard let response = event["response"] as? [String: Any], response["status"] as? String == "completed" else {
                failed = true; return nil
            }
            completed = true
            return nil
        case "response.failed", "response.incomplete", "error":
            failed = true
            return nil
        default:
            return nil
        }
    }

    public func result() throws -> String {
        guard completed, !failed, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MaieError.message("OpenAI did not complete a response. Your draft is unchanged; retry when ready.")
        }
        return text
    }
}

public struct AnthropicResponseStream {
    public private(set) var text = ""
    public private(set) var completed = false
    private var failed = false

    public init() {}

    @discardableResult public mutating func consume(_ data: String) throws -> String? {
        let event = try OpenAIWire.json(Data(data.utf8))
        switch event["type"] as? String {
        case "content_block_delta":
            guard let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let chunk = delta["text"] as? String else { return nil }
            text += chunk
            if text.utf8.count > 262_144 { throw MaieError.message("Model response exceeded the prototype limit.") }
            return chunk.isEmpty ? nil : chunk
        case "message_stop":
            completed = true
            return nil
        case "error":
            failed = true
            return nil
        default:
            return nil
        }
    }

    public func result() throws -> String {
        guard completed, !failed, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MaieError.message("Anthropic did not complete a response. Your draft is unchanged; retry when ready.")
        }
        return text
    }
}

public struct OpenAICompatibleStream {
    public private(set) var text = ""
    public private(set) var completed = false
    private var sawChunk = false
    private var failed = false

    public init() {}

    @discardableResult public mutating func consume(_ data: String) throws -> String? {
        if data == "[DONE]" {
            if sawChunk && !failed { completed = true }
            return nil
        }
        let event = try OpenAIWire.json(Data(data.utf8))
        if event["error"] != nil { failed = true; return nil }
        guard let choices = event["choices"] as? [[String: Any]], let first = choices.first else { return nil }
        sawChunk = true
        if let finish = first["finish_reason"] as? String, !finish.isEmpty {
            completed = true
        }
        if let delta = first["delta"] as? [String: Any], let chunk = delta["content"] as? String {
            text += chunk
            if text.utf8.count > 262_144 { throw MaieError.message("Model response exceeded the prototype limit.") }
            return chunk.isEmpty ? nil : chunk
        }
        return nil
    }

    public func result() throws -> String {
        guard completed, !failed, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MaieError.message("The endpoint did not complete a response. Your draft is unchanged; retry when ready.")
        }
        return text
    }
}

/// Parses one provider's server-sent events. `consume` takes one `data:` payload
/// and returns a text delta when the event carries one.
public protocol ModelStream {
    mutating func consume(_ data: String) throws -> String?
    func result() throws -> String
}

extension ResponseStream: ModelStream {}
extension AnthropicResponseStream: ModelStream {}
extension OpenAICompatibleStream: ModelStream {}

/// The wire format of each billing route: how a streaming request is built and
/// how its events are read. Pure apart from reading the given line sequence:
/// no credentials, preferences or network access of its own.
public enum ProviderWire {
    public static let timeout: TimeInterval = 120

    public static func streamingRequest(route: BillingRoute, token: String, model: ModelChoice,
                                        effort: ReasoningEffort, input: [[String: Any]], instructions: String,
                                        structuredDraft: Bool, compatibleBaseURL: String) throws -> URLRequest {
        let url: URL
        let body: [String: Any]
        var headers = ["Content-Type": "application/json"]
        switch route {
        case .openRouter:
            url = URL(string: OpenRouterWire.resource + "/chat/completions")!
            body = OpenAICompatibleWire.chatBody(model: model, input: input,
                instructions: instructions, structuredDraft: structuredDraft)
            headers["Authorization"] = "Bearer \(token)"
            headers["HTTP-Referer"] = OpenRouterWire.referer
            headers["X-Title"] = OpenRouterWire.appTitle
        case .chatGPTPlan, .openAIAPI:
            url = URL(string: OpenAIWire.resource + "/responses")!
            body = try OpenAIWire.responseBody(model: model, effort: effort, input: input,
                instructions: instructions, structuredDraft: structuredDraft)
            headers["Authorization"] = "Bearer \(token)"
        case .anthropicAPI:
            url = URL(string: AnthropicWire.resource + "/messages")!
            body = try AnthropicWire.messageBody(model: model, input: input,
                instructions: instructions, structuredDraft: structuredDraft)
            headers["x-api-key"] = token
            headers["anthropic-version"] = AnthropicWire.version
        case .openAICompatible:
            url = try OpenAICompatibleWire.validatedBaseURL(compatibleBaseURL).appendingPathComponent("chat/completions")
            body = OpenAICompatibleWire.chatBody(model: model, input: input,
                instructions: instructions, structuredDraft: structuredDraft)
            if !token.isEmpty { headers["Authorization"] = "Bearer \(token)" }
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func stream(for route: BillingRoute) -> any ModelStream {
        switch route {
        case .chatGPTPlan, .openAIAPI: return ResponseStream()
        case .anthropicAPI: return AnthropicResponseStream()
        case .openRouter, .openAICompatible: return OpenAICompatibleStream()
        }
    }
}

/// Reads one streamed response line by line for a route. `result()` returns the
/// text only if the provider completed the response.
public struct ProviderEventReader {
    private var parser: any ModelStream

    public init(route: BillingRoute) { parser = ProviderWire.stream(for: route) }

    /// Returns the text delta carried by a `data:` line. Other lines are ignored.
    public mutating func read(line: String) throws -> String? {
        guard line.hasPrefix("data:") else { return nil }
        return try parser.consume(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
    }

    public func result() throws -> String { try parser.result() }
}
