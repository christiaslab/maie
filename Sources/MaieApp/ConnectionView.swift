import MaieCore
import SwiftUI

struct ModelPicker: View {
    @ObservedObject var connection: OpenAIConnection
    var routing: RoutingSuggestion? = nil
    var roleOverride: TaskRole? = nil
    var onSelectRole: ((TaskRole?) -> Void)? = nil

    private var activeRole: TaskRole? {
        guard connection.route == .openRouter, connection.autoRoleRouting else { return nil }
        return roleOverride ?? routing?.role
    }

    private var pillLabel: String {
        if let activeRole, routing != nil {
            let modelID = connection.modelID(for: activeRole)
            let name = connection.modelName(for: modelID)
            let prefix = roleOverride == nil ? "Auto · \(activeRole.label)" : activeRole.label
            return "\(prefix) (\(name))"
        }
        let modelText = connection.currentModel?.name ?? "Choose model"
        return connection.effortChoices.count > 1 ? "\(modelText) · \(connection.selectedEffort.label)" : modelText
    }

    var body: some View {
        Menu {
            if connection.route == .openRouter && connection.autoRoleRouting, let routing, let onSelectRole {
                Section("Role for this message") {
                    Button { onSelectRole(nil) } label: {
                        let text = "Auto (\(routing.role.label) · \(routing.reason))"
                        if roleOverride == nil { Label(text, systemImage: "checkmark") } else { Text(text) }
                    }
                    ForEach([TaskRole.fast, .architect, .challenger], id: \.self) { role in
                        Button { onSelectRole(role) } label: {
                            let name = connection.modelName(for: connection.modelID(for: role))
                            let text = "\(role.label) · \(name)"
                            if roleOverride == role { Label(text, systemImage: "checkmark") } else { Text(text) }
                        }
                    }
                }
                Divider()
            }
            if connection.route == .openRouter {
                let shortlist = Array(connection.models.prefix(20))
                Picker("Model", selection: $connection.selectedModel) {
                    ForEach(shortlist) { model in
                        Text(model.priceLabel.map { "\(model.name) (\($0))" } ?? model.name).tag(model.id)
                    }
                }
            } else {
                Picker("Model", selection: $connection.selectedModel) {
                    ForEach(connection.models) { Text($0.name).tag($0.id) }
                }
            }
            if connection.effortChoices.count > 1 {
                Picker("Thinking time", selection: Binding(get: { connection.selectedEffort }, set: connection.selectEffort)) {
                    ForEach(connection.effortChoices, id: \.self) { Text($0.label).tag($0) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(pillLabel).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 8))
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .font(.system(size: 11))
        .disabled(connection.models.isEmpty || connection.busy)
        .help("Choose a model or task role")
        .accessibilityLabel("Model")
    }
}

final class ConnectionPresentation: ObservableObject {
    @Published var selectedTab: BillingRoute = .openRouter
    @Published var openRouterKey = ""
    @Published var editingOpenRouterKey = false
    @Published var modelFilter = ""
    @Published var freeOnly = false
    @Published var assignTarget: TaskRole? = nil
    @Published var openAIKey = ""
    @Published var editingOpenAIKey = false
    @Published var anthropicKey = ""
    @Published var editingAnthropicKey = false
    @Published var compatibleURL = OpenAICompatibleWire.defaultBaseURL
    @Published var compatibleKey = ""
    @Published var compatibleModel = ""
    @Published var showsRoles = true
    @Published var showsCheck = false
}

struct ConnectionView: View {
    @ObservedObject var connection: OpenAIConnection
    @ObservedObject var routingPreferences: RoutingPreferenceStore
    @StateObject private var presentation = ConnectionPresentation()

    private var filteredModels: [ModelChoice] {
        let query = presentation.modelFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return connection.models.filter { model in
            if presentation.freeOnly && !model.isFree { return false }
            if query.isEmpty { return true }
            return model.name.lowercased().contains(query) || model.id.lowercased().contains(query)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Connection").font(.system(size: 22, design: .serif))
                    Spacer()
                    if connection.isConnected {
                        Text(connection.billing)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(.primary.opacity(0.06), in: Capsule())
                    }
                }

                Picker("Provider", selection: $presentation.selectedTab) {
                    Text("OpenRouter").tag(BillingRoute.openRouter)
                    Text("ChatGPT").tag(BillingRoute.chatGPTPlan)
                    Text("Claude").tag(BillingRoute.anthropicAPI)
                    Text("OpenAI").tag(BillingRoute.openAIAPI)
                    Text("Local").tag(BillingRoute.openAICompatible)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .labelsHidden()

                providerBody

                if connection.busy { ProgressView().controlSize(.small) }
                if connection.signingIn { Button("Cancel sign-in") { connection.cancelSignIn() } }
                if connection.statusIsVisible && !connection.status.isEmpty {
                    Text(connection.status).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }

                if presentation.selectedTab == connection.route && !connection.models.isEmpty {
                    Divider()
                    if connection.route == .openRouter {
                        openRouterRolesAndCatalog
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("Model", selection: $connection.selectedModel) {
                                ForEach(connection.models) { Text($0.name).tag($0.id) }
                            }.disabled(connection.busy)
                            if connection.effortChoices.count > 1 {
                                Picker("Thinking", selection: Binding(get: { connection.selectedEffort }, set: connection.selectEffort)) {
                                    ForEach(connection.effortChoices, id: \.self) { Text($0.label).tag($0) }
                                }.disabled(connection.busy)
                            }
                        }
                    }
                }

                if presentation.selectedTab == connection.route && connection.isConnected {
                    Divider()
                    DisclosureGroup("Check connection", isExpanded: $presentation.showsCheck) {
                        HStack(spacing: 10) {
                            Button("Reload models") { Task { await connection.refreshModels() } }
                                .disabled(connection.busy || !connection.isConnected)
                            Button("Test reply") { Task { await connection.verify() } }
                                .disabled(connection.busy || connection.models.isEmpty)
                        }.padding(.top, 8)
                    }
                }
            }.font(.system(size: 12)).padding(18).frame(width: 420, alignment: .leading)
        }.frame(width: 420, height: 520)
        .onAppear {
            presentation.selectedTab = connection.isConnected ? connection.route : .openRouter
            presentation.compatibleURL = connection.compatibleEndpointURL
        }
        .alert("Connected to ChatGPT", isPresented: $connection.welcome) {
            Button("Done") { connection.dismissWelcome() }
        } message: { Text("Requests use your ChatGPT plan.") }
    }

    @ViewBuilder
    private func apiKeySection(
        route: BillingRoute,
        description: String,
        connectedText: String,
        placeholder: String,
        linkTitle: String,
        key: Binding<String>,
        editing: Binding<Bool>,
        onConnect: @escaping (String) async -> Void,
        onRemove: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(description).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if connection.route == route && connection.isConnected && !editing.wrappedValue {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(connectedText).font(.system(size: 12, weight: .medium))
                }
                HStack(spacing: 10) {
                    Button("Change key") { editing.wrappedValue = true }.disabled(connection.busy)
                    if let url = route.usageURL {
                        Link(linkTitle, destination: url)
                    }
                    Spacer()
                    Button("Remove", role: .destructive) {
                        editing.wrappedValue = false
                        onRemove()
                    }.disabled(connection.busy)
                }
            } else {
                SecureField(placeholder, text: key)
                HStack {
                    Button("Connect") {
                        let submitted = key.wrappedValue
                        key.wrappedValue = ""
                        editing.wrappedValue = false
                        Task { await onConnect(submitted) }
                    }.buttonStyle(.borderedProminent).disabled(connection.busy || key.wrappedValue.isEmpty)
                    if editing.wrappedValue {
                        Button("Cancel") {
                            key.wrappedValue = ""
                            editing.wrappedValue = false
                        }.disabled(connection.busy)
                    }
                    if let url = route.usageURL {
                        Link(linkTitle, destination: url)
                    }
                    Spacer()
                    if connection.route == route {
                        Button("Remove", role: .destructive) {
                            editing.wrappedValue = false
                            onRemove()
                        }.disabled(connection.busy)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var providerBody: some View {
        switch presentation.selectedTab {
        case .openRouter:
            apiKeySection(
                route: .openRouter,
                description: "One key for Claude, GPT, Gemini, and free models — pay raw provider rates.",
                connectedText: "OpenRouter API key connected",
                placeholder: "OpenRouter API key (sk-or-…)",
                linkTitle: "Usage",
                key: $presentation.openRouterKey,
                editing: $presentation.editingOpenRouterKey,
                onConnect: { await connection.useOpenRouterKey($0) },
                onRemove: { connection.forgetOpenRouterKey() }
            )

        case .chatGPTPlan:
            VStack(alignment: .leading, spacing: 10) {
                if connection.route == .chatGPTPlan && connection.isConnected {
                    Text(connection.accountDescription).font(.system(size: 13, weight: .medium)).textSelection(.enabled)
                    if connection.needsReauth {
                        Button("Sign in again") { Task { await connection.signIn() } }
                            .buttonStyle(.borderedProminent).disabled(connection.busy)
                    }
                    HStack(spacing: 10) {
                        if let url = BillingRoute.chatGPTPlan.usageURL {
                            Link("Usage", destination: url)
                        }
                        if !connection.needsReauth {
                            Button("Sign in again") { Task { await connection.signIn() } }.disabled(connection.busy)
                        }
                        Spacer()
                        Button("Sign out") { Task { await connection.signOut() } }.disabled(connection.busy)
                    }
                } else {
                    Text("Sign in with your ChatGPT subscription.")
                        .foregroundStyle(.secondary)
                    Button("Continue with ChatGPT") { Task { await connection.signIn() } }
                        .buttonStyle(.borderedProminent).disabled(connection.busy)
                }
                if !connection.accounts.isEmpty {
                    Divider()
                    accountPicker
                    HStack(spacing: 8) {
                        Button("Switch") { Task { await connection.signIn() } }
                            .disabled(connection.busy || connection.selectedAccountID.isEmpty)
                        Button("Add account") { Task { await connection.signIn(new: true) } }
                            .disabled(connection.busy)
                        Spacer()
                        Button("Remove", role: .destructive) {
                            let target = connection.selectedAccountID
                            Task { await connection.removeAccount(target) }
                        }.disabled(connection.busy || connection.selectedAccountID.isEmpty)
                    }
                }
            }

        case .anthropicAPI:
            apiKeySection(
                route: .anthropicAPI,
                description: "Uses an Anthropic API key (separate from Claude Pro/Max).",
                connectedText: "Anthropic API key connected",
                placeholder: "Anthropic API key (sk-ant-…)",
                linkTitle: "Billing",
                key: $presentation.anthropicKey,
                editing: $presentation.editingAnthropicKey,
                onConnect: { await connection.useAnthropicKey($0) },
                onRemove: { connection.forgetAnthropicKey() }
            )

        case .openAIAPI:
            apiKeySection(
                route: .openAIAPI,
                description: "Uses an OpenAI API key (separate from ChatGPT).",
                connectedText: "OpenAI API key connected",
                placeholder: "OpenAI API key (sk-…)",
                linkTitle: "Billing",
                key: $presentation.openAIKey,
                editing: $presentation.editingOpenAIKey,
                onConnect: { await connection.useAPIKey($0) },
                onRemove: { connection.forgetAPIKey() }
            )

        case .openAICompatible:
            VStack(alignment: .leading, spacing: 10) {
                Text("Ollama, LM Studio, or an HTTPS server.")
                    .foregroundStyle(.secondary)
                TextField("Server URL (e.g. http://localhost:11434/v1)", text: $presentation.compatibleURL)
                SecureField("API key (optional)", text: $presentation.compatibleKey)
                TextField("Model name (optional)", text: $presentation.compatibleModel)
                HStack {
                    Button("Connect") {
                        let url = presentation.compatibleURL
                        let key = presentation.compatibleKey; presentation.compatibleKey = ""
                        let model = presentation.compatibleModel
                        Task { await connection.useCompatibleEndpoint(url, apiKey: key, manualModel: model) }
                    }.buttonStyle(.borderedProminent)
                        .disabled(connection.busy || presentation.compatibleURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Spacer()
                    if connection.route == .openAICompatible {
                        Button("Disconnect", role: .destructive) { connection.forgetCompatibleEndpoint() }.disabled(connection.busy)
                    }
                }
            }
        }
    }

    private var openRouterRolesAndCatalog: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup("Smart Roles", isExpanded: $presentation.showsRoles) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Auto-select role by task", isOn: Binding(
                        get: { connection.autoRoleRouting },
                        set: { connection.setAutoRoleRouting($0) }
                    )).toggleStyle(.switch).controlSize(.mini)

                    HStack(spacing: 6) {
                        Text("Preset").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        ForEach(OpenRouterRolePreset.allCases, id: \.self) { preset in
                            Button(preset.label) {
                                connection.applyOpenRouterPreset(preset)
                                presentation.freeOnly = (preset == .free)
                            }
                            .buttonStyle(.bordered).controlSize(.mini)
                            .disabled(connection.busy || connection.models.isEmpty)
                        }
                    }

                    ForEach([TaskRole.fast, .architect, .challenger], id: \.self) { role in
                        let currentID = connection.modelID(for: role)
                        let choice = connection.models.first { $0.id == currentID }
                        HStack(spacing: 6) {
                            Text(role.label).font(.system(size: 11, weight: .semibold)).frame(width: 68, alignment: .leading)
                            Text(choice?.name ?? currentID)
                                .font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if let price = choice?.priceLabel {
                                Text(price).font(.system(size: 9)).foregroundStyle(.secondary)
                            }
                            Button(presentation.assignTarget == role ? "Pick below" : "Set") {
                                presentation.assignTarget = presentation.assignTarget == role ? nil : role
                            }
                            .buttonStyle(.bordered).controlSize(.mini)
                        }
                    }

                    if !routingPreferences.overrides.isEmpty {
                        HStack {
                            Text("\(routingPreferences.overrides.count) learned rule\(routingPreferences.overrides.count == 1 ? "" : "s")")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                            Spacer()
                            Button("Reset learned") { routingPreferences.reset() }
                                .buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.top, 6)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField(presentation.assignTarget == nil ? "Filter \(connection.models.count) models…" : "Pick \(presentation.assignTarget!.label) model…",
                              text: $presentation.modelFilter)
                        .textFieldStyle(.roundedBorder)
                    Toggle("Free", isOn: $presentation.freeOnly)
                        .toggleStyle(.checkbox).controlSize(.mini)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filteredModels.prefix(80)) { model in
                            Button {
                                if let role = presentation.assignTarget {
                                    connection.setRoleModel(model.id, for: role)
                                    presentation.assignTarget = nil
                                } else {
                                    connection.selectedModel = model.id
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    if model.id == connection.selectedModel && presentation.assignTarget == nil {
                                        Image(systemName: "checkmark").font(.system(size: 9))
                                    }
                                    Text(model.name).font(.system(size: 11)).lineLimit(1).truncationMode(.tail)
                                    Spacer()
                                    if let price = model.priceLabel {
                                        Text(price).font(.system(size: 9)).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 6).padding(.vertical, 4)
                                .background(model.id == connection.selectedModel ? Color.primary.opacity(0.08) : .clear,
                                            in: RoundedRectangle(cornerRadius: 5))
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(height: 120)
            }
        }
    }

    private var accountPicker: some View {
        Picker("Account", selection: $connection.selectedAccountID) {
            Text("Choose account").tag("")
            ForEach(Array(connection.accounts.enumerated()), id: \.element.id) { index, account in
                let repeated = connection.accounts.filter { $0.email == account.email }.count > 1
                Text(repeated ? "\(account.email) · #\(index + 1)" : account.email).tag(account.id)
            }
        }.disabled(connection.busy)
    }
}
