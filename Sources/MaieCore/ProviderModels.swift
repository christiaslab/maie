import Foundation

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
    var offersAstraHigh: Bool {
        (id == "gpt-6.3-astra" || name.lowercased() == "gpt-6.3 astra") && supportedEfforts?.contains(.high) == true
    }

    public var defaultEffort: ReasoningEffort {
        efforts.contains(.medium) ? .medium : efforts.first ?? .modelDefault
    }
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
