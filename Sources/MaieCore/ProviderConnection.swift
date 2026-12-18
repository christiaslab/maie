import AppKit
import Combine
import CryptoKit
import Foundation
import Network
import Security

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
    /// Off by default and not offered in the UI: the person picks the model.
    @Published public var autoRoleRouting = false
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

    public func usageLabel(for id: String) -> String {
        if route == .chatGPTPlan { return "Uses plan allowance" }
        guard route == .openRouter else { return billing }
        guard let model = models.first(where: { $0.id == id }), let price = model.priceLabel else {
            return "Token rates unavailable"
        }
        return model.isFree ? "Free model" : "\(price) per 1M input / output tokens"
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
        let preferred: ReasoningEffort = route == .chatGPTPlan && currentModel?.offersAstraHigh == true
            ? .high : currentModel?.defaultEffort ?? .modelDefault
        selectedEffort = saved.flatMap { effortChoices.contains($0) ? $0 : nil } ?? preferred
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
        self.preferences?.removeObject(forKey: "maie.autoRoleRouting")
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
            models = []
            selectedModel = ""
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
            let revision = authorizationRevision
            var request = URLRequest(url: URL(string: OpenAIWire.resource + "/models")!)
            request.setValue("Bearer \(try await bearer())", forHTTPHeaderField: "Authorization")
            let value = try OpenAIWire.json(await services.request(request))
            guard revision == authorizationRevision, route == .chatGPTPlan else {
                throw MaieError.message("Account changed. Refresh models again.")
            }
            models = (value["models"] as? [[String: Any]] ?? []).compactMap {
                guard $0["visibility"] as? String == "list", let slug = $0["slug"] as? String,
                      let name = $0["display_name"] as? String else { return nil }
                let advertised = ($0["supported_reasoning_levels"] as? [[String: Any]])?
                    .compactMap { ($0["effort"] as? String).flatMap(ReasoningEffort.init(rawValue:)) }
                guard !slug.isEmpty, !name.isEmpty else { return nil }
                return ModelChoice(id: slug, name: name, supportedEfforts: advertised?.isEmpty == false ? advertised : [.modelDefault])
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
        if route == .chatGPTPlan {
            if preferred.isEmpty {
                selectedModel = models.first(where: \.offersAstraHigh)?.id ?? ""
            } else {
                selectedModel = models.first { $0.id == preferred }?.id ?? ""
            }
        } else {
            selectedModel = models.first { $0.id == preferred }?.id
                ?? (route == .openRouter && !architectModelID.isEmpty ? models.first { $0.id == architectModelID }?.id : nil)
                ?? models.first?.id ?? ""
        }
        verified = false
        guard !models.isEmpty else { throw MaieError.message("No eligible models returned for this connection.") }
        if selectedModel.isEmpty {
            setStatus(preferred.isEmpty ? "Choose an available model." : "Your previous model is unavailable. Choose a model.", visible: true)
        } else {
            setStatus("Models updated.", visible: false)
        }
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
                        validate: (@MainActor () async throws -> Void)? = nil,
                        onDelta: (@MainActor (String) -> Void)? = nil) async throws -> String {
        guard route == .chatGPTPlan else { throw MaieError.message("Connect your ChatGPT plan to discuss with Maie.") }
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
            try await validate?()
            try Task.checkCancellation()
            guard route == activeRoute, models.contains(choice),
                  expectedRevision == nil || expectedRevision == authorizationRevision else {
                throw MaieError.message("Connection changed. Review your request again.")
            }
            return try ProviderWire.streamingRequest(route: activeRoute, token: token, model: choice,
                effort: effort ?? selectedEffort, input: input, instructions: instructions,
                structuredDraft: structuredDraft, compatibleBaseURL: compatibleEndpointURL)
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

        // Structured drafts stay buffered until their JSON validates.
        var reader = ProviderEventReader(route: activeRoute)
        for try await line in bytes.lines {
            try Task.checkCancellation()
            if let delta = try reader.read(line: line), !structuredDraft { onDelta?(delta) }
        }
        let text = try reader.result()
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
