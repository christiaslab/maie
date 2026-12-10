import MaieCore
import SwiftUI

struct ModelPicker: View {
    @ObservedObject var connection: OpenAIConnection

    var body: some View {
        Menu {
            Picker("Model", selection: $connection.selectedModel) {
                ForEach(connection.models) { Text($0.name).tag($0.id) }
            }
            if connection.effortChoices.count > 1 {
                Picker("Thinking time", selection: Binding(get: { connection.selectedEffort }, set: connection.selectEffort)) {
                    ForEach(connection.effortChoices, id: \.self) { Text($0.label).tag($0) }
                }
            }
        } label: {
            let modelText = connection.currentModel?.name ?? "Choose model"
            let label = connection.effortChoices.count > 1 ? "\(modelText) · \(connection.selectedEffort.label)" : modelText
            HStack(spacing: 4) {
                Text(label).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 8))
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .font(.system(size: 11))
        .disabled(connection.models.isEmpty || connection.busy)
        .help("Choose a model")
        .accessibilityLabel("Model")
    }
}

final class ConnectionPresentation: ObservableObject {
    @Published var selectedTab: BillingRoute = .chatGPTPlan
    @Published var openAIKey = ""
    @Published var anthropicKey = ""
    @Published var compatibleURL = OpenAICompatibleWire.defaultBaseURL
    @Published var compatibleKey = ""
    @Published var compatibleModel = ""
    @Published var showsCheck = false
}

struct ConnectionView: View {
    @ObservedObject var connection: OpenAIConnection
    @StateObject private var presentation = ConnectionPresentation()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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
                    Text("ChatGPT").tag(BillingRoute.chatGPTPlan)
                    Text("Claude").tag(BillingRoute.anthropicAPI)
                    Text("OpenAI").tag(BillingRoute.openAIAPI)
                    Text("Local").tag(BillingRoute.openAICompatible)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                providerBody

                if connection.busy { ProgressView().controlSize(.small) }
                if connection.signingIn { Button("Cancel sign-in") { connection.cancelSignIn() } }
                if connection.statusIsVisible && !connection.status.isEmpty {
                    Text(connection.status).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }

                if !connection.models.isEmpty {
                    Divider()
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

                Divider()
                DisclosureGroup("Check connection", isExpanded: $presentation.showsCheck) {
                    HStack(spacing: 10) {
                        Button("Reload models") { Task { await connection.refreshModels() } }
                            .disabled(connection.busy || !connection.isConnected)
                        Button("Test reply") { Task { await connection.verify() } }
                            .disabled(connection.busy || connection.models.isEmpty)
                    }.padding(.top, 8)
                }
            }.font(.system(size: 12)).padding(18)
        }.frame(width: 340, height: 430)
        .onAppear {
            presentation.selectedTab = connection.route
            presentation.compatibleURL = connection.compatibleEndpointURL
        }
        .alert("Connected to ChatGPT", isPresented: $connection.welcome) {
            Button("Done") { connection.dismissWelcome() }
        } message: { Text("Requests use your ChatGPT plan.") }
    }

    @ViewBuilder
    private var providerBody: some View {
        switch presentation.selectedTab {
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
            VStack(alignment: .leading, spacing: 10) {
                Text("Uses an Anthropic API key (separate from Claude Pro/Max).")
                    .foregroundStyle(.secondary)
                SecureField("Anthropic API key (sk-ant-…)", text: $presentation.anthropicKey)
                HStack {
                    Button("Connect") {
                        let key = presentation.anthropicKey; presentation.anthropicKey = ""
                        Task { await connection.useAnthropicKey(key) }
                    }.buttonStyle(.borderedProminent).disabled(connection.busy || presentation.anthropicKey.isEmpty)
                    if let url = BillingRoute.anthropicAPI.usageURL {
                        Link("Billing", destination: url)
                    }
                    Spacer()
                    if connection.route == .anthropicAPI {
                        Button("Remove", role: .destructive) { connection.forgetAnthropicKey() }.disabled(connection.busy)
                    }
                }
            }

        case .openAIAPI:
            VStack(alignment: .leading, spacing: 10) {
                Text("Uses an OpenAI API key (separate from ChatGPT).")
                    .foregroundStyle(.secondary)
                SecureField("OpenAI API key (sk-…)", text: $presentation.openAIKey)
                HStack {
                    Button("Connect") {
                        let key = presentation.openAIKey; presentation.openAIKey = ""
                        Task { await connection.useAPIKey(key) }
                    }.buttonStyle(.borderedProminent).disabled(connection.busy || presentation.openAIKey.isEmpty)
                    if let url = BillingRoute.openAIAPI.usageURL {
                        Link("Billing", destination: url)
                    }
                    Spacer()
                    if connection.route == .openAIAPI {
                        Button("Remove", role: .destructive) { connection.forgetAPIKey() }.disabled(connection.busy)
                    }
                }
            }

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
