import AppKit
import Combine
import CryptoKit
import Foundation
import Network
import Security

public enum BillingRoute: String, Codable, CaseIterable, Equatable {
    case openRouter = "OpenRouter"
    case chatGPTPlan = "ChatGPT plan"
    case openAIAPI = "OpenAI API"
    case anthropicAPI = "Anthropic API"
    case openAICompatible = "Local / custom"

    public var label: String { rawValue }

    public var shortName: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .chatGPTPlan: return "ChatGPT"
        case .anthropicAPI: return "Claude"
        case .openAIAPI: return "OpenAI"
        case .openAICompatible: return "Local"
        }
    }

    public var providerName: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .chatGPTPlan, .openAIAPI: return "OpenAI"
        case .anthropicAPI: return "Anthropic"
        case .openAICompatible: return "Local server"
        }
    }

    public var usageURL: URL? {
        switch self {
        case .openRouter: return URL(string: "https://openrouter.ai/activity")
        case .chatGPTPlan: return URL(string: "https://chatgpt.com/settings/usage")
        case .openAIAPI: return URL(string: "https://platform.openai.com/usage")
        case .anthropicAPI: return URL(string: "https://console.anthropic.com/settings/billing")
        case .openAICompatible: return nil
        }
    }

    public var isPaidAPIKey: Bool {
        self == .openRouter || self == .openAIAPI || self == .anthropicAPI
    }
}

public enum ReasoningEffort: String, Codable, CaseIterable, Equatable {
    case modelDefault = "", none, low, medium, high, xhigh, max
    public var label: String {
        switch self {
        case .modelDefault: return "Model default"
        case .none: return "None"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .xhigh: return "Extra high"
        case .max: return "Max"
        }
    }
}

public struct ModelChoice: Identifiable, Codable, Hashable {
    public let id: String
    public let name: String
    public let supportedEfforts: [ReasoningEffort]?
    public let promptPricePerMillion: Double?
    public let completionPricePerMillion: Double?

    public init(id: String, name: String, supportedEfforts: [ReasoningEffort]? = nil,
                promptPricePerMillion: Double? = nil, completionPricePerMillion: Double? = nil) {
        self.id = id
        self.name = name
        self.supportedEfforts = supportedEfforts
        self.promptPricePerMillion = promptPricePerMillion
        self.completionPricePerMillion = completionPricePerMillion
    }

    public var isFree: Bool {
        if id.hasSuffix(":free") { return true }
        guard let p = promptPricePerMillion, let c = completionPricePerMillion else { return false }
        return p == 0 && c == 0
    }

    public var priceLabel: String? {
        if isFree { return "Free" }
        guard let p = promptPricePerMillion, let c = completionPricePerMillion, p >= 0, c >= 0 else { return nil }
        func fmt(_ value: Double) -> String {
            if value < 0.01 { return String(format: "$%.3f", value) }
            if value < 100 { return String(format: "$%.2f", value) }
            return String(format: "$%.0f", value)
        }
        return "\(fmt(p)) / \(fmt(c))"
    }

    // Explicit model capabilities from official docs, or dynamically advertised by the server.
    // Unrecognized models keep their server default; never guess effort support.
    public var efforts: [ReasoningEffort] {
        if let supportedEfforts, !supportedEfforts.isEmpty { return supportedEfforts }
        switch id {
        case "gpt-6.1-sol", "gpt-6-astra": return [.low, .medium, .high, .xhigh, .max]
        case "gpt-6-sol", "gpt-6-luna": return [.none, .low, .medium, .high, .xhigh, .max]
        default: return [.modelDefault]
        }
    }
    public var defaultEffort: ReasoningEffort { efforts.contains(.medium) ? .medium : .modelDefault }
}

public struct ChatGPTAccount: Identifiable, Codable {
    public var id: String { clientID }
    public let clientID: String
    public let subject: String
    public let email: String
    public var accessToken: String
    public var refreshToken: String
    public var idToken: String
    public var expiresAt: Date
    public var scopes: [String]

    public init(clientID: String, subject: String, email: String, accessToken: String,
                refreshToken: String, idToken: String, expiresAt: Date, scopes: [String]) {
        self.clientID = clientID; self.subject = subject; self.email = email
        self.accessToken = accessToken; self.refreshToken = refreshToken
        self.idToken = idToken; self.expiresAt = expiresAt; self.scopes = scopes
    }
}

public struct AccountLabel: Identifiable, Codable {
    public let id: String
    public let email: String
    public let subject: String
    public var label: String { "\(email) · \(id.suffix(6))" }
    public init(id: String, email: String, subject: String) {
        self.id = id; self.email = email; self.subject = subject
    }
}

public enum OpenAIWire {
    public static let resource = "https://api.openai.com/v1"
    public static let issuer = "https://auth.openai.com"
    public static let scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

    public static func responseBody(model: ModelChoice, effort: ReasoningEffort, input: [[String: Any]],
                                    instructions: String, structuredDraft: Bool) throws -> [String: Any] {
        guard model.efforts.contains(effort) else { throw MaieError.message("Choose an effort supported by this model.") }
        var body: [String: Any] = ["model": model.id, "input": input, "instructions": instructions,
                                   "store": false, "stream": true]
        if effort != .modelDefault { body["reasoning"] = ["effort": effort.rawValue] }
        if structuredDraft { body["text"] = DraftResponse.outputFormat }
        return body
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    public static func decode64(_ text: String) throws -> Data {
        var value = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        guard let data = Data(base64Encoded: value) else { throw MaieError.message("Invalid sign-in token.") }
        return data
    }

    public static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw MaieError.message("Could not prepare secure sign-in.")
        }
        return base64URL(Data(bytes))
    }

    public static func form(_ values: [String: String]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return Data(values.sorted { $0.key < $1.key }.map {
            "\($0.key.addingPercentEncoding(withAllowedCharacters: allowed)!)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed)!)"
        }.joined(separator: "&").utf8)
    }

    public static func request(_ path: String, form values: [String: String]) -> URLRequest {
        var request = URLRequest(url: URL(string: issuer + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form(values)
        request.timeoutInterval = 30
        return request
    }

    public static func httpErrorMessage(statusCode: Int, route: BillingRoute, modelID: String? = nil) -> String {
        // Never expose a raw response, URL, token, or personal prompt in an error.
        let provider = route.providerName
        switch statusCode {
        case 401:
            if route == .chatGPTPlan { return "OpenAI sign-in expired. Continue with ChatGPT again." }
            return "\(provider) rejected the credentials (HTTP 401). Check your key or endpoint settings. No billing fallback was used."
        case 402:
            return "\(provider) credits are required for this model (HTTP 402). Pick a free model or add credits. No billing fallback was used."
        case 403:
            return "This account or model is not eligible on \(provider). Check permissions and usage. No billing fallback was used."
        case 429:
            if route == .openRouter && (modelID?.hasSuffix(":free") == true || modelID == "openrouter/free") {
                return "This free OpenRouter model is temporarily rate-limited (HTTP 429). Try another free model, Free Models Router, or retry shortly. Your draft is saved."
            }
            return "\(provider) usage limit reached. Manage usage or retry later. Your draft is saved."
        default:
            return "\(provider) request failed (HTTP \(statusCode)). No billing fallback was used."
        }
    }

    public static func checked(_ request: URLRequest, route: BillingRoute = .chatGPTPlan) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MaieError.message("Provider returned an invalid response.") }
        guard (200...299).contains(http.statusCode) else {
            throw MaieError.message(httpErrorMessage(statusCode: http.statusCode, route: route))
        }
        return data
    }

    public static func json(_ data: Data) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MaieError.message("Provider returned an unexpected response.")
        }
        return value
    }

    public static func der(_ tag: UInt8, _ bytes: Data) -> Data {
        var length = bytes.count
        var prefix = Data([tag])
        if length < 128 { prefix.append(UInt8(length)) }
        else {
            var digits: [UInt8] = []
            while length > 0 { digits.insert(UInt8(length & 255), at: 0); length >>= 8 }
            prefix.append(0x80 | UInt8(digits.count)); prefix.append(contentsOf: digits)
        }
        return prefix + bytes
    }

    public static func rsaKey(modulus: Data, exponent: Data) throws -> SecKey {
        func integer(_ data: Data) -> Data {
            let bytes = Data(data.drop(while: { $0 == 0 }))
            return der(0x02, (bytes.first ?? 0) >= 128 ? Data([0]) + bytes : bytes)
        }
        let key = der(0x30, integer(modulus) + integer(exponent))
        var error: Unmanaged<CFError>?
        guard let result = SecKeyCreateWithData(key as CFData,
            [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
             kSecAttrKeyClass as String: kSecAttrKeyClassPublic] as CFDictionary, &error) else {
            throw MaieError.message("Could not verify OpenAI identity.")
        }
        return result
    }

    public static func validateIDToken(_ token: String, clientID: String, nonce: String) async throws -> [String: Any] {
        let parts = token.split(separator: ".").map(String.init)
        guard parts.count == 3 else { throw MaieError.message("Invalid identity token.") }
        let header = try json(decode64(parts[0]))
        guard header["alg"] as? String == "RS256", let kid = header["kid"] as? String else {
            throw MaieError.message("Unsupported identity signature.")
        }
        let jwks = try json(await checked(URLRequest(url: URL(string: issuer + "/.well-known/jwks.json")!)))
        guard let keys = jwks["keys"] as? [[String: Any]],
              let key = keys.first(where: { $0["kid"] as? String == kid && $0["kty"] as? String == "RSA" }),
              let n = key["n"] as? String, let e = key["e"] as? String else {
            throw MaieError.message("OpenAI identity key was not found.")
        }
        let publicKey = try rsaKey(modulus: decode64(n), exponent: decode64(e))
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
            signed as CFData, try decode64(parts[2]) as CFData, nil) else {
            throw MaieError.message("OpenAI identity signature was rejected.")
        }
        let claims = try json(decode64(parts[1]))
        try validateClaims(claims, clientID: clientID, nonce: nonce)
        return claims
    }

    public static func validateClaims(_ claims: [String: Any], clientID: String, nonce: String, now: Date = Date()) throws {
        let audience = (claims["aud"] as? [String]) ?? [claims["aud"] as? String ?? ""]
        guard claims["iss"] as? String == issuer, audience.contains(clientID),
              let exp = claims["exp"] as? Double, exp > now.timeIntervalSince1970,
              claims["nonce"] as? String == nonce,
              let subject = claims["sub"] as? String, !subject.isEmpty,
              audience.count <= 1 || claims["azp"] as? String == clientID else {
            throw MaieError.message("OpenAI identity did not match this sign-in attempt.")
        }
        if let notBefore = claims["nbf"] as? Double, notBefore > now.timeIntervalSince1970 + 30 {
            throw MaieError.message("OpenAI identity is not valid yet.")
        }
    }
}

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

// A temporary loopback-only listener. No credentials appear in browser success text.
@MainActor public final class OAuthCallback {
    private var listener: NWListener?
    private var readiness: CheckedContinuation<Void, Error>?
    private var continuation: CheckedContinuation<[String: String], Error>?
    private var outcome: Result<[String: String], Error>?
    private var timeout: Task<Void, Never>?
    private var accepted = false
    public var redirectURI = ""
    public var expectedState = ""

    public init() {}

    public func start() async throws {
        try Task.checkCancellation()
        if let outcome { _ = try outcome.get(); return }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.receive(connection) }
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
                readiness = ready
                listener.stateUpdateHandler = { [weak self] state in
                    Task { @MainActor in
                        guard let self, self.outcome == nil else { return }
                        switch state {
                        case .ready:
                            guard let port = listener.port else {
                                self.finish(.failure(MaieError.message("Could not start local sign-in callback."))); return
                            }
                            self.redirectURI = "http://127.0.0.1:\(port.rawValue)/auth/callback"
                            self.readiness?.resume(); self.readiness = nil
                        case .failed:
                            self.finish(.failure(MaieError.message("Could not start local sign-in callback.")))
                        case .cancelled: self.cancel()
                        default: break
                        }
                    }
                }
                listener.start(queue: .main)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
        try Task.checkCancellation()
    }

    public func wait(openBrowser: () throws -> Void = {}) async throws -> [String: String] {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if let outcome { continuation.resume(with: outcome); return }
                self.continuation = continuation
                timeout = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 180_000_000_000)
                    guard !Task.isCancelled else { return }
                    self?.finish(.failure(MaieError.message("Sign-in timed out. Try Continue with ChatGPT again.")))
                }
                // Install the continuation before opening even a fast existing browser login.
                do { try openBrowser() } catch { finish(.failure(error)) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel() }
        }
    }

    public func cancel() { finish(.failure(CancellationError())) }

    private func finish(_ result: Result<[String: String], Error>) {
        guard outcome == nil else { return }
        outcome = result
        switch result {
        case .success: readiness?.resume()
        case .failure(let error): readiness?.resume(throwing: error)
        }
        readiness = nil
        continuation?.resume(with: result); continuation = nil
        timeout?.cancel(); timeout = nil
        listener?.cancel(); listener = nil
    }

    private func receive(_ connection: NWConnection, buffer: Data = Data()) {
        if buffer.isEmpty { connection.start(queue: .main) }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] bytes, _, complete, error in
            Task { @MainActor in
                guard let self, self.outcome == nil else { connection.cancel(); return }
                let data = buffer + (bytes ?? Data())
                guard data.count <= 16_384, error == nil else { connection.cancel(); return }
                guard let text = String(data: data, encoding: .utf8), text.contains("\r\n\r\n") else {
                    if complete { connection.cancel() } else { self.receive(connection, buffer: data) }; return
                }
                let first = text.components(separatedBy: "\r\n")[0].split(separator: " ")
                var values: [String: String] = [:]
                var valid = first.count == 3 && first[0] == "GET" && !self.accepted
                if valid, let parts = URLComponents(string: "http://127.0.0.1" + first[1]), parts.path == "/auth/callback" {
                    for item in parts.queryItems ?? [] {
                        if values[item.name] != nil { valid = false }
                        values[item.name] = item.value ?? ""
                    }
                    valid = valid && values["state"] == self.expectedState
                } else { valid = false }
                let body = valid ? "Maie received your sign-in. Return to Maie to see the result." : "Invalid callback. Return to Maie and try again."
                let response = "HTTP/1.1 \(valid ? "200 OK" : "400 Bad Request")\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if valid { self.accepted = true; self.finish(.success(values)) }
            }
        }
    }
}

// Injectable side effects keep lifecycle checks offline and away from real credentials.
public struct ConnectionServices {
    public var request: (URLRequest) async throws -> Data
    public var readCredential: (String) throws -> Data?
    public var saveCredential: (Data, String) throws -> Void
    public var deleteCredential: (String) throws -> Void

    public init(
        request: @escaping (URLRequest) async throws -> Data = { try await OpenAIWire.checked($0) },
        readCredential: @escaping (String) throws -> Data? = { try CredentialVault.read(account: $0) },
        saveCredential: @escaping (Data, String) throws -> Void = { try CredentialVault.save($0, account: $1) },
        deleteCredential: @escaping (String) throws -> Void = { try CredentialVault.delete(account: $0) }
    ) {
        self.request = request
        self.readCredential = readCredential
        self.saveCredential = saveCredential
        self.deleteCredential = deleteCredential
    }
}

@MainActor public final class OpenAIConnection: ObservableObject {
    @Published public var accounts: [AccountLabel] = []
    @Published public var selectedAccountID = ""
    @Published public var models: [ModelChoice] = []
    @Published public var selectedModel = "" {
        didSet {
            if !selectedModel.isEmpty { preferences?.set(selectedModel, forKey: "maie.selectedModel.\(route.rawValue)") }
            restoreEffort(); verified = false
        }
    }
    @Published public private(set) var selectedEffort: ReasoningEffort = .modelDefault
    @Published public var route: BillingRoute = .chatGPTPlan
    @Published public var compatibleEndpointURL = OpenAICompatibleWire.defaultBaseURL
    @Published public var autoRoleRouting = true
    @Published public var fastModelID = ""
    @Published public var architectModelID = ""
    @Published public var challengerModelID = ""
    @Published public private(set) var authorizationRevision = UUID()
    @Published public var status = "Connect an AI provider to discuss with Maie."
    @Published public var statusIsVisible = false
    @Published public var busy = false
    @Published public private(set) var signingIn = false
    @Published public var verified = false
    @Published public var needsReauth = false
    @Published public var welcome = false

    private var account: ChatGPTAccount?
    private var callback: OAuthCallback?
    private var refreshTask: (id: UUID, task: Task<ChatGPTAccount, Error>)?
    private var signInTask: Task<Void, Never>?
    private let preferences: UserDefaults?
    private let services: ConnectionServices
    private let labelsURL = LocalStorage.root.appendingPathComponent("accounts.json")
    private let hostURL = LocalStorage.root.appendingPathComponent("host.json")

    public var billing: String {
        switch route {
        case .openAICompatible:
            let host = URL(string: compatibleEndpointURL)?.host ?? compatibleEndpointURL
            return "Endpoint · \(host)"
        default:
            return route.label
        }
    }

    public var providerResource: String {
        switch route {
        case .openRouter: return OpenRouterWire.resource
        case .chatGPTPlan, .openAIAPI: return OpenAIWire.resource
        case .anthropicAPI: return AnthropicWire.resource
        case .openAICompatible: return compatibleEndpointURL
        }
    }

    public var providerName: String { route.providerName }
    public var usageURL: URL? { route.usageURL }

    public var isConnected: Bool {
        switch route {
        case .chatGPTPlan: return account != nil
        case .openRouter, .openAIAPI, .anthropicAPI, .openAICompatible: return true
        }
    }

    public var accountDescription: String {
        switch route {
        case .openRouter: return "OpenRouter API key"
        case .chatGPTPlan: return account?.email ?? "Not connected"
        case .openAIAPI: return "OpenAI API key"
        case .anthropicAPI: return "Anthropic API key"
        case .openAICompatible: return compatibleEndpointURL
        }
    }

    public var currentModel: ModelChoice? { models.first { $0.id == selectedModel } }
    public var effortChoices: [ReasoningEffort] { currentModel?.efforts ?? [.modelDefault] }

    public func setAutoRoleRouting(_ enabled: Bool) {
        autoRoleRouting = enabled
        preferences?.set(enabled, forKey: "maie.autoRoleRouting")
    }

    public func setRoleModel(_ id: String, for role: TaskRole) {
        switch role {
        case .fast:
            fastModelID = id
            preferences?.set(id, forKey: "maie.role.fast")
        case .architect:
            architectModelID = id
            preferences?.set(id, forKey: "maie.role.architect")
        case .challenger:
            challengerModelID = id
            preferences?.set(id, forKey: "maie.role.challenger")
        }
    }

    public func modelID(for role: TaskRole) -> String {
        let candidate: String
        switch role {
        case .fast:
            candidate = (route == .openRouter && autoRoleRouting) ? fastModelID : selectedModel
        case .architect:
            candidate = (route == .openRouter && autoRoleRouting) ? architectModelID : selectedModel
        case .challenger:
            candidate = route == .openRouter ? challengerModelID : selectedModel
        }
        if !candidate.isEmpty, models.contains(where: { $0.id == candidate }) {
            return candidate
        }
        return selectedModel
    }

    public func applyOpenRouterPreset(_ preset: OpenRouterRolePreset) {
        let roles = OpenRouterWire.roles(for: preset, from: models)
        if !roles.fast.isEmpty { setRoleModel(roles.fast, for: .fast) }
        if !roles.architect.isEmpty {
            setRoleModel(roles.architect, for: .architect)
            selectedModel = roles.architect
        }
        if !roles.challenger.isEmpty { setRoleModel(roles.challenger, for: .challenger) }
    }

    public func modelName(for id: String) -> String {
        models.first { $0.id == id }?.name ?? id
    }

    private func setStatus(_ text: String, visible: Bool = false) {
        status = text
        statusIsVisible = visible
    }

    private func restoreEffort() {
        let saved = preferences?.string(forKey: "maie.effort." + selectedModel).flatMap(ReasoningEffort.init(rawValue:))
        selectedEffort = saved.flatMap { effortChoices.contains($0) ? $0 : nil } ?? currentModel?.defaultEffort ?? .modelDefault
    }

    public func selectEffort(_ effort: ReasoningEffort) {
        guard effortChoices.contains(effort) else { return }
        selectedEffort = effort; verified = false
        preferences?.set(effort.rawValue, forKey: "maie.effort." + selectedModel)
    }

    public init(loadSaved: Bool = true, preferences: UserDefaults? = nil, services: ConnectionServices = ConnectionServices()) {
        self.services = services
        self.preferences = preferences ?? (loadSaved ? .standard : nil)
        guard loadSaved else { return }
        accounts = (try? LocalStorage.read([AccountLabel].self, at: labelsURL)) ?? []
        if let savedEndpoint = self.preferences?.string(forKey: "maie.compatibleEndpoint"), !savedEndpoint.isEmpty {
            compatibleEndpointURL = savedEndpoint
        }
        if self.preferences?.object(forKey: "maie.autoRoleRouting") != nil {
            autoRoleRouting = self.preferences?.bool(forKey: "maie.autoRoleRouting") ?? true
        }
        fastModelID = self.preferences?.string(forKey: "maie.role.fast") ?? ""
        architectModelID = self.preferences?.string(forKey: "maie.role.architect") ?? ""
        challengerModelID = self.preferences?.string(forKey: "maie.role.challenger") ?? ""
        // Reading this app's own Keychain item never reuses another app's session.
        // Restart always starts on the ChatGPT route so paid API keys require explicit activation.
        if let id = self.preferences?.string(forKey: "maie.activeAccount"),
           let data = try? services.readCredential(id),
           let saved = try? JSONDecoder().decode(ChatGPTAccount.self, from: data) {
            account = saved; selectedAccountID = id; setStatus("Connected to ChatGPT.", visible: false)
        }
    }

    public func signIn(new: Bool = false) async {
        guard !busy else { return }
        busy = true; signingIn = true
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performSignIn(new: new)
        }
        signInTask = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        signInTask = nil; signingIn = false; busy = false
    }

    private func performSignIn(new: Bool) async {
        var installed = false
        do {
            try Task.checkCancellation()
            try LocalStorage.directory(LocalStorage.root)
            let host: String
            if let saved = try? LocalStorage.read(String.self, at: hostURL) { host = saved }
            else { host = "urn:uuid:" + UUID().uuidString.lowercased(); try LocalStorage.write(host, to: hostURL) }
            let old: ChatGPTAccount?
            if !new, let data = try services.readCredential(selectedAccountID) {
                old = try JSONDecoder().decode(ChatGPTAccount.self, from: data)
            } else { old = nil }
            let clientID = old?.clientID ?? (new ? nil : accounts.first { $0.id == selectedAccountID }?.id)
            let verifier = try OpenAIWire.random(), state = try OpenAIWire.random(), nonce = try OpenAIWire.random()
            let receiver = OAuthCallback(); callback = receiver; receiver.expectedState = state
            defer { receiver.cancel(); callback = nil }
            try await receiver.start()
            try Task.checkCancellation()
            var values = ["client_id": clientID ?? "dynamic_agent_client", "ext_agent_host_id": host,
                "response_type": "code", "redirect_uri": receiver.redirectURI, "scope": OpenAIWire.scope,
                "resource": OpenAIWire.resource, "state": state, "nonce": nonce,
                "code_challenge_method": "S256", "code_challenge": OpenAIWire.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))]
            if clientID == nil { values["agent_name_hint"] = "Maie" }
            if let old, !old.idToken.isEmpty { values["id_token_hint"] = old.idToken }
            var url = URLComponents(string: OpenAIWire.issuer + "/api/accounts/authorize")!
            url.queryItems = values.map { URLQueryItem(name: $0.key, value: $0.value) }
            setStatus("Complete sign-in in your browser.", visible: true)
            let result = try await receiver.wait {
                guard NSWorkspace.shared.open(url.url!) else { throw MaieError.message("Could not open the sign-in browser.") }
            }
            try Task.checkCancellation()
            guard result["error"] == nil, let code = result["code"], !code.isEmpty else {
                throw MaieError.message("ChatGPT permission was not granted. No API billing was activated.")
            }
            let issued = result["client_id"] ?? clientID ?? ""
            guard !issued.isEmpty, issued != "dynamic_agent_client", clientID == nil || issued == clientID else {
                throw MaieError.message("ChatGPT registration did not return the expected client ID.")
            }
            let token = try OpenAIWire.json(await services.request(OpenAIWire.request("/api/accounts/oauth/token", form: [
                "grant_type": "authorization_code", "client_id": issued, "code": code,
                "code_verifier": verifier, "redirect_uri": receiver.redirectURI, "resource": OpenAIWire.resource])))
            try Task.checkCancellation()
            guard let idToken = token["id_token"] as? String else { throw MaieError.message("Missing identity token.") }
            let claims = try await OpenAIWire.validateIDToken(idToken, clientID: issued, nonce: nonce)
            let subject = claims["sub"] as! String
            let expectedSubject = accounts.first { $0.id == issued }?.subject
            guard expectedSubject == nil || subject == expectedSubject else { throw MaieError.message("The returned account does not match the selected registration.") }
            let saved = try makeAccount(token, clientID: issued, subject: subject, email: claims["email"] as? String ?? "ChatGPT account")
            // No suspension between this final cancellation check and credential installation.
            try Task.checkCancellation()
            try save(saved)
            invalidateAuthorization()
            account = saved; selectedAccountID = issued; route = .chatGPTPlan; verified = false; needsReauth = false
            if !accounts.contains(where: { $0.id == issued }) {
                accounts.append(AccountLabel(id: issued, email: saved.email, subject: subject))
                try LocalStorage.write(accounts, to: labelsURL)
            }
            preferences?.set(issued, forKey: "maie.activeAccount")
            installed = true; signingIn = false
            setStatus("Using ChatGPT plan. Check models and verify a response.", visible: false)
            if preferences?.bool(forKey: "maie.planWelcome") != true { welcome = true }
            try await loadModels()
        } catch {
            if Task.isCancelled || error is CancellationError {
                setStatus(installed ? "Connected to ChatGPT." : "Sign-in cancelled.", visible: !installed)
            } else { setStatus(error.localizedDescription, visible: true) }
        }
    }

    private func makeAccount(_ token: [String: Any], clientID: String, subject: String, email: String) throws -> ChatGPTAccount {
        let scopes = (token["scope"] as? String ?? "").split(separator: " ").map(String.init)
        guard scopes.contains("chatgpt.tokens.use.direct"), scopes.contains("resource.invoke"),
              let access = token["access_token"] as? String, !access.isEmpty,
              let refresh = token["refresh_token"] as? String, !refresh.isEmpty,
              let expires = token["expires_in"] as? Double,
              (token["token_type"] as? String)?.lowercased() == "bearer" else {
            throw MaieError.message("ChatGPT plan usage was not granted. Check your eligible plan and app permissions.")
        }
        return ChatGPTAccount(clientID: clientID, subject: subject, email: email,
            accessToken: access, refreshToken: refresh, idToken: token["id_token"] as? String ?? "",
            expiresAt: Date().addingTimeInterval(expires), scopes: scopes)
    }

    private func invalidateAuthorization() {
        authorizationRevision = UUID()
        refreshTask?.task.cancel()
        refreshTask = nil
    }

    private func save(_ value: ChatGPTAccount) throws { try services.saveCredential(JSONEncoder().encode(value), value.clientID) }

    private func bearer(forceRefresh: Bool = false) async throws -> String {
        switch route {
        case .openRouter:
            guard let key = try services.readCredential("openrouter-api-key"), let text = String(data: key, encoding: .utf8), !text.isEmpty else {
                throw MaieError.message("No OpenRouter API key configured.")
            }
            return text
        case .openAIAPI:
            guard let key = try services.readCredential("optional-api-key"), let text = String(data: key, encoding: .utf8), !text.isEmpty else {
                throw MaieError.message("No OpenAI API key configured.")
            }
            return text
        case .anthropicAPI:
            guard let key = try services.readCredential("anthropic-api-key"), let text = String(data: key, encoding: .utf8), !text.isEmpty else {
                throw MaieError.message("No Anthropic API key configured.")
            }
            return text
        case .openAICompatible:
            if let key = try services.readCredential("compatible-api-key"), let text = String(data: key, encoding: .utf8), !text.isEmpty {
                return text
            }
            return ""
        case .chatGPTPlan:
            guard let current = account else { throw MaieError.message("Continue with ChatGPT first.") }
            if !forceRefresh && current.expiresAt.timeIntervalSinceNow > 60 { return current.accessToken }
            if let refreshTask { return try await refreshTask.task.value.accessToken }
            let revision = authorizationRevision, refreshID = UUID()
            let task = Task { () throws -> ChatGPTAccount in
                let data: Data
                do {
                    data = try await services.request(OpenAIWire.request("/api/accounts/oauth/token", form: [
                        "grant_type": "refresh_token", "client_id": current.clientID,
                        "refresh_token": current.refreshToken, "resource": OpenAIWire.resource]))
                } catch {
                    if !Task.isCancelled && authorizationRevision == revision {
                        needsReauth = true
                    }
                    throw error
                }
                let token = try OpenAIWire.json(data)
                var updated = try makeAccount(token, clientID: current.clientID, subject: current.subject, email: current.email)
                if updated.idToken.isEmpty { updated.idToken = current.idToken }
                try Task.checkCancellation()
                guard authorizationRevision == revision, account?.clientID == current.clientID,
                      account?.subject == current.subject else {
                    throw MaieError.message("Connection changed. Review your request again.")
                }
                // No suspension between validation and installation of rotating credentials.
                try save(updated); account = updated; needsReauth = false
                return updated
            }
            refreshTask = (refreshID, task)
            defer { if refreshTask?.id == refreshID { refreshTask = nil } }
            return try await task.value.accessToken
        }
    }

    public func loadModels() async throws {
        switch route {
        case .openRouter:
            var request = URLRequest(url: URL(string: OpenRouterWire.resource + "/models")!)
            request.setValue("Bearer \(try await bearer())", forHTTPHeaderField: "Authorization")
            let value = try OpenAIWire.json(await services.request(request))
            models = OpenRouterWire.parseModels(value)
            let defaults = OpenRouterWire.defaultRoles(from: models)
            if fastModelID.isEmpty || !models.contains(where: { $0.id == fastModelID }) {
                setRoleModel(defaults.fast, for: .fast)
            }
            if architectModelID.isEmpty || !models.contains(where: { $0.id == architectModelID }) {
                setRoleModel(defaults.architect, for: .architect)
            }
            if challengerModelID.isEmpty || !models.contains(where: { $0.id == challengerModelID }) {
                setRoleModel(defaults.challenger, for: .challenger)
            }
        case .chatGPTPlan:
            var request = URLRequest(url: URL(string: OpenAIWire.resource + "/models")!)
            request.setValue("Bearer \(try await bearer())", forHTTPHeaderField: "Authorization")
            let value = try OpenAIWire.json(await services.request(request))
            models = (value["models"] as? [[String: Any]] ?? []).compactMap {
                guard $0["visibility"] as? String == "list", let slug = $0["slug"] as? String,
                      let name = $0["display_name"] as? String else { return nil }
                let advertised = ($0["supported_reasoning_levels"] as? [[String: Any]])?
                    .compactMap { ($0["effort"] as? String).flatMap(ReasoningEffort.init(rawValue:)) }
                return ModelChoice(id: slug, name: name, supportedEfforts: advertised?.isEmpty == false ? advertised : nil)
            }
        case .openAIAPI:
            var request = URLRequest(url: URL(string: OpenAIWire.resource + "/models")!)
            request.setValue("Bearer \(try await bearer())", forHTTPHeaderField: "Authorization")
            let value = try OpenAIWire.json(await services.request(request))
            models = (value["data"] as? [[String: Any]] ?? []).compactMap {
                guard let id = $0["id"] as? String, id.hasPrefix("gpt-") || id.hasPrefix("o3") || id.hasPrefix("o4") else { return nil }
                return ModelChoice(id: id, name: id)
            }.sorted { $0.id < $1.id }
        case .anthropicAPI:
            var request = URLRequest(url: URL(string: AnthropicWire.resource + "/models")!)
            request.setValue(try await bearer(), forHTTPHeaderField: "x-api-key")
            request.setValue(AnthropicWire.version, forHTTPHeaderField: "anthropic-version")
            let value = try OpenAIWire.json(await services.request(request))
            models = (value["data"] as? [[String: Any]] ?? []).compactMap {
                guard let id = $0["id"] as? String, !id.isEmpty else { return nil }
                let name = ($0["display_name"] as? String) ?? id
                return ModelChoice(id: id, name: name)
            }
        case .openAICompatible:
            let base = try OpenAICompatibleWire.validatedBaseURL(compatibleEndpointURL)
            var request = URLRequest(url: base.appendingPathComponent("models"))
            let token = try await bearer()
            if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            let value = try OpenAIWire.json(await services.request(request))
            models = (value["data"] as? [[String: Any]] ?? []).compactMap {
                guard let id = $0["id"] as? String, !id.isEmpty else { return nil }
                return ModelChoice(id: id, name: id)
            }.sorted { $0.id < $1.id }
        }
        let preferred = preferences?.string(forKey: "maie.selectedModel.\(route.rawValue)")
            ?? preferences?.string(forKey: "maie.selectedModel")
            ?? selectedModel
        selectedModel = models.first { $0.id == preferred }?.id
            ?? (route == .openRouter && !architectModelID.isEmpty ? models.first { $0.id == architectModelID }?.id : nil)
            ?? models.first { $0.id == "gpt-6.1-sol" }?.id
            ?? models.first?.id ?? ""
        verified = false
        guard !models.isEmpty else { throw MaieError.message("No eligible models returned for this connection.") }
        setStatus("Models updated.", visible: false)
    }

    public func refreshModels() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { try await loadModels() } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func restoreModels() async {
        guard account != nil, route == .chatGPTPlan, models.isEmpty, !busy else { return }
        await refreshModels()
    }

    public func useOpenRouterKey(_ key: String) async {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !trimmed.isEmpty else { return }
        busy = true; defer { busy = false }
        do {
            try services.saveCredential(Data(trimmed.utf8), "openrouter-api-key")
            invalidateAuthorization()
            route = .openRouter; models = []; selectedModel = ""; verified = false
            try await loadModels()
        } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func forgetOpenRouterKey() {
        guard !busy else { return }
        do {
            try services.deleteCredential("openrouter-api-key")
            useChatGPT(); setStatus("OpenRouter key removed. ChatGPT plan selected.", visible: true)
        } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func useAPIKey(_ key: String) async {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !trimmed.isEmpty else { return }
        busy = true; defer { busy = false }
        do {
            try services.saveCredential(Data(trimmed.utf8), "optional-api-key")
            invalidateAuthorization()
            route = .openAIAPI; models = []; selectedModel = ""; verified = false
            try await loadModels()
        } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func useAnthropicKey(_ key: String) async {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !trimmed.isEmpty else { return }
        busy = true; defer { busy = false }
        do {
            try services.saveCredential(Data(trimmed.utf8), "anthropic-api-key")
            invalidateAuthorization()
            route = .anthropicAPI; models = []; selectedModel = ""; verified = false
            try await loadModels()
        } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func useCompatibleEndpoint(_ rawURL: String, apiKey: String = "", manualModel: String = "") async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do {
            let validURL = try OpenAICompatibleWire.validatedBaseURL(rawURL)
            let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedKey.isEmpty {
                try services.deleteCredential("compatible-api-key")
            } else {
                try services.saveCredential(Data(trimmedKey.utf8), "compatible-api-key")
            }
            invalidateAuthorization()
            compatibleEndpointURL = validURL.absoluteString
            preferences?.set(compatibleEndpointURL, forKey: "maie.compatibleEndpoint")
            route = .openAICompatible; models = []; selectedModel = ""; verified = false
            let trimmedManual = manualModel.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                try await loadModels()
            } catch {
                guard !trimmedManual.isEmpty else { throw error }
                models = [ModelChoice(id: trimmedManual, name: trimmedManual)]
                selectedModel = trimmedManual
                setStatus("Using configured model on \(compatibleEndpointURL).", visible: true)
            }
        } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func useChatGPT() {
        invalidateAuthorization()
        route = .chatGPTPlan; models = []; selectedModel = ""; verified = false
        setStatus(account == nil ? "Connect your ChatGPT account." : "Connected to ChatGPT.", visible: false)
    }

    public func forgetAPIKey() {
        guard !busy else { return }
        do {
            try services.deleteCredential("optional-api-key")
            useChatGPT(); setStatus("Optional OpenAI API key removed. ChatGPT plan selected.", visible: true)
        } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func forgetAnthropicKey() {
        guard !busy else { return }
        do {
            try services.deleteCredential("anthropic-api-key")
            useChatGPT(); setStatus("Anthropic API key removed. ChatGPT plan selected.", visible: true)
        } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func forgetCompatibleEndpoint() {
        guard !busy else { return }
        do {
            try services.deleteCredential("compatible-api-key")
            useChatGPT(); setStatus("Custom endpoint disconnected. ChatGPT plan selected.", visible: true)
        } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func verify() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        verified = false
        do {
            let text = try await respond(input: [["role": "user", "content": "Say exactly: Maie connection verified."]],
                                         instructions: "Follow the user's exact output request.")
            verified = true; setStatus("Completed response from \(selectedModel): \(text)", visible: true)
        } catch { setStatus(error.localizedDescription, visible: true) }
    }

    public func respond(input: [[String: Any]], instructions: String, structuredDraft: Bool = false,
                        model: String? = nil, effort: ReasoningEffort? = nil,
                        authorizationRevision expectedRevision: UUID? = nil,
                        onDelta: (@MainActor (String) -> Void)? = nil) async throws -> String {
        if let expectedRevision, expectedRevision != authorizationRevision {
            throw MaieError.message("Connection changed. Review your request again.")
        }
        guard let choice = models.first(where: { $0.id == (model ?? selectedModel) }) else {
            throw MaieError.message("Choose an available model first.")
        }
        let activeRoute = route
        func buildRequest(forceRefresh: Bool) async throws -> URLRequest {
            let token = try await bearer(forceRefresh: forceRefresh)
            try Task.checkCancellation()
            if let expectedRevision, expectedRevision != authorizationRevision {
                throw MaieError.message("Connection changed. Review your request again.")
            }
            var request: URLRequest
            switch activeRoute {
            case .openRouter:
                let body = OpenAICompatibleWire.chatBody(model: choice, input: input,
                    instructions: instructions, structuredDraft: structuredDraft)
                request = URLRequest(url: URL(string: OpenRouterWire.resource + "/chat/completions")!)
                request.httpMethod = "POST"; request.timeoutInterval = 120
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue(OpenRouterWire.referer, forHTTPHeaderField: "HTTP-Referer")
                request.setValue(OpenRouterWire.appTitle, forHTTPHeaderField: "X-Title")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            case .chatGPTPlan, .openAIAPI:
                let body = try OpenAIWire.responseBody(model: choice, effort: effort ?? selectedEffort,
                    input: input, instructions: instructions, structuredDraft: structuredDraft)
                request = URLRequest(url: URL(string: OpenAIWire.resource + "/responses")!)
                request.httpMethod = "POST"; request.timeoutInterval = 120
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            case .anthropicAPI:
                let body = try AnthropicWire.messageBody(model: choice, input: input,
                    instructions: instructions, structuredDraft: structuredDraft)
                request = URLRequest(url: URL(string: AnthropicWire.resource + "/messages")!)
                request.httpMethod = "POST"; request.timeoutInterval = 120
                request.setValue(token, forHTTPHeaderField: "x-api-key")
                request.setValue(AnthropicWire.version, forHTTPHeaderField: "anthropic-version")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            case .openAICompatible:
                let base = try OpenAICompatibleWire.validatedBaseURL(compatibleEndpointURL)
                let body = OpenAICompatibleWire.chatBody(model: choice, input: input,
                    instructions: instructions, structuredDraft: structuredDraft)
                request = URLRequest(url: base.appendingPathComponent("chat/completions"))
                request.httpMethod = "POST"; request.timeoutInterval = 120
                if !token.isEmpty { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            return request
        }

        var (bytes, response) = try await URLSession.shared.bytes(for: try await buildRequest(forceRefresh: false))
        guard var http = response as? HTTPURLResponse else { throw MaieError.message("Invalid provider response.") }
        if http.statusCode == 401 && activeRoute == .chatGPTPlan {
            // Try one silent refresh before requiring the user to sign in again.
            (bytes, response) = try await URLSession.shared.bytes(for: try await buildRequest(forceRefresh: true))
            guard let retried = response as? HTTPURLResponse else { throw MaieError.message("Invalid provider response.") }
            http = retried
        }
        guard http.statusCode == 200 else {
            if http.statusCode == 401 && activeRoute == .chatGPTPlan { needsReauth = true }
            throw MaieError.message(OpenAIWire.httpErrorMessage(statusCode: http.statusCode, route: activeRoute, modelID: choice.id))
        }

        let text: String
        switch activeRoute {
        case .chatGPTPlan, .openAIAPI:
            var stream = ResponseStream()
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if line.hasPrefix("data:") {
                    let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if let delta = try stream.consume(payload), !structuredDraft { onDelta?(delta) }
                }
            }
            text = try stream.result()
        case .anthropicAPI:
            var stream = AnthropicResponseStream()
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if line.hasPrefix("data:") {
                    let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if let delta = try stream.consume(payload), !structuredDraft { onDelta?(delta) }
                }
            }
            text = try stream.result()
        case .openRouter, .openAICompatible:
            var stream = OpenAICompatibleStream()
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if line.hasPrefix("data:") {
                    let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if let delta = try stream.consume(payload), !structuredDraft { onDelta?(delta) }
                }
            }
            text = try stream.result()
        }
        verified = true
        return text
    }

    public func signOut() async {
        switch route {
        case .openRouter: forgetOpenRouterKey(); return
        case .openAIAPI: forgetAPIKey(); return
        case .anthropicAPI: forgetAnthropicKey(); return
        case .openAICompatible: forgetCompatibleEndpoint(); return
        case .chatGPTPlan: break
        }
        guard !busy else { return }; busy = true; defer { busy = false }
        invalidateAuthorization()
        callback?.cancel()
        guard let old = account else { useChatGPT(); return }
        var revoked = false
        for attempt in 0..<3 {
            do {
                _ = try await services.request(OpenAIWire.request("/api/accounts/oauth/revoke", form: [
                    "client_id": old.clientID, "token": old.refreshToken, "token_type_hint": "refresh_token"]))
                revoked = true; break
            } catch {
                if attempt < 2 { try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000) }
            }
        }
        do { try services.deleteCredential(old.clientID) }
        catch { setStatus(error.localizedDescription, visible: true); return }
        account = nil; needsReauth = false; useChatGPT(); preferences?.removeObject(forKey: "maie.activeAccount")
        setStatus(revoked ? "Signed out." : "Signed out locally. Remote revocation was not confirmed; disconnect Maie in ChatGPT settings.", visible: true)
    }

    /// Removes a saved ChatGPT account registration and its Keychain credentials.
    public func removeAccount(_ id: String) async {
        guard !busy, !id.isEmpty else { return }
        if account?.clientID == id {
            await signOut()
        } else {
            try? services.deleteCredential(id)
        }
        accounts.removeAll { $0.id == id }
        do {
            try LocalStorage.directory(labelsURL.deletingLastPathComponent())
            try LocalStorage.write(accounts, to: labelsURL)
        } catch {
            setStatus("Could not update saved accounts.", visible: true)
            return
        }
        if selectedAccountID == id {
            selectedAccountID = accounts.first?.id ?? ""
        }
        if preferences?.string(forKey: "maie.activeAccount") == id {
            preferences?.removeObject(forKey: "maie.activeAccount")
        }
        setStatus("Account removed.", visible: true)
    }

    public func dismissWelcome() { welcome = false; preferences?.set(true, forKey: "maie.planWelcome") }
    public func cancelSignIn() {
        guard signingIn else { return }
        signInTask?.cancel(); callback?.cancel()
    }
}
