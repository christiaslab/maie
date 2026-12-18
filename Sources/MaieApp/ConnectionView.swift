import MaieCore
import SwiftUI

struct ModelPicker: View {
    @ObservedObject var connection: OpenAIConnection

    var body: some View {
        Menu {
            Picker("Model", selection: $connection.selectedModel) {
                if connection.currentModel == nil { Text("Choose model").tag("") }
                ForEach(connection.models) { Text($0.name).tag($0.id) }
            }
            if connection.effortChoices.count > 1 {
                Picker("Reasoning", selection: Binding(get: { connection.selectedEffort }, set: connection.selectEffort)) {
                    ForEach(connection.effortChoices, id: \.self) { Text($0.label).tag($0) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(connection.currentModel?.name ?? "Choose model").lineLimit(1).truncationMode(.middle)
                if connection.currentModel != nil {
                    Text("· \(connection.selectedEffort.label)").fixedSize()
                }
                Image(systemName: "chevron.down").font(.system(size: MaieType.caption))
            }.font(.system(size: MaieType.small, weight: .medium)).foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .disabled(connection.models.isEmpty || connection.busy)
        .help("Choose a ChatGPT model and reasoning effort")
        .accessibilityLabel("Model and reasoning")
    }
}

struct ConnectionView: View {
    @ObservedObject var connection: OpenAIConnection

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("ChatGPT plan").font(.system(size: 22, design: .serif))
                account
                if connection.busy { ProgressView().controlSize(.small) }
                if connection.signingIn { Button("Cancel sign-in") { connection.cancelSignIn() } }
                if connection.statusIsVisible && !connection.status.isEmpty {
                    Text(connection.status).font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                if connection.isConnected {
                    Divider()
                    Text("Model and reasoning").fontWeight(.medium)
                    ModelPicker(connection: connection)
                    Button("Refresh models") { Task { await connection.refreshModels() } }
                        .disabled(connection.busy)
                }
                Text("Only models available to this account are listed. Signing in does not import your ChatGPT history.")
                    .font(.system(size: MaieType.small)).foregroundStyle(.secondary)
            }.font(.system(size: MaieType.text)).padding(18).frame(width: 350, alignment: .leading)
        }.frame(width: 350, height: 390)
        .alert("Connected to ChatGPT", isPresented: $connection.welcome) {
            Button("Done") { connection.dismissWelcome() }
        } message: { Text("Requests use your ChatGPT plan.") }
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: 10) {
            if connection.route == .chatGPTPlan && connection.isConnected {
                Text(connection.accountDescription).font(.system(size: MaieType.body, weight: .medium)).textSelection(.enabled)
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
