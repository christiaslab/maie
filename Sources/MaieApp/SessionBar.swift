import MaieCore
import SwiftUI

private final class PinPresentation: ObservableObject {
    @Published var address = ""
    @Published var configuring = false
    @Published var inspecting = false
}

struct SessionBar: View {
    @ObservedObject var store: ProjectStore
    let project: SavedProject
    @StateObject private var presentation = PinPresentation()
    @Environment(\.colorScheme) private var scheme
    private var theme: MaieTheme { MaieTheme(scheme: scheme) }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                presentation.address = project.pin?.address ?? ""
                presentation.configuring = true
            } label: {
                Label(project.pin?.label ?? "Pin Herdr session", systemImage: project.pin == nil ? "pin" : "pin.fill")
                    .lineLimit(1).truncationMode(.middle)
            }
            .help("Inspect or change the pinned session")
            .disabled(store.isThinking || store.checkingSession)
            .popover(isPresented: $presentation.configuring, arrowEdge: .bottom) { configuration }
            Spacer(minLength: 0)
            if store.checkingSession {
                ProgressView().controlSize(.small)
                Button("Cancel", action: store.cancelSessionRead)
            } else if let excerpt = store.excerpt {
                Button("Review excerpt") { presentation.inspecting = true }
                    .foregroundStyle(theme.accent)
                    .popover(isPresented: $presentation.inspecting, arrowEdge: .bottom) {
                        ScrollView { SessionEvidenceView(excerpt: excerpt).padding() }
                            .frame(width: 336, height: 320)
                    }
                Button(action: store.cancelSessionRead) { Image(systemName: "xmark.circle.fill") }
                    .accessibilityLabel("Remove excerpt").disabled(store.isThinking)
            } else if project.pin != nil {
                Text(store.sessionStatus).foregroundStyle(theme.muted)
                Button("Read once", action: store.readSession)
                    .foregroundStyle(theme.accent).disabled(store.isThinking)
                    .help("Attach recent Claude text and matches for your question to this message only")
            } else {
                Text("Independent chat").foregroundStyle(theme.muted)
            }
        }
        .font(.system(size: MaieType.small)).buttonStyle(.plain)
        .readingColumn().padding(.vertical, 8)
        .background(theme.surface)
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Herdr session").font(.system(size: 20, design: .serif))
            if let folder = project.folder {
                Text(verbatim: folder).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                if let pin = project.pin {
                    Text("Claude · \(pin.session.uuidString)").textSelection(.enabled)
                }
                Text("Use the local terminal address for Claude in this folder. Enable the Maie session hooks once per project with setup-hook.py --herdr and restart Claude.")
                TextField("Terminal address, e.g. t7", text: $presentation.address)
                    .textFieldStyle(.roundedBorder)
                Text("Pinning checks identity only. Read once attaches text for review. Each send rechecks the session.")
                    .foregroundStyle(.secondary)
                HStack {
                    if project.pin != nil {
                        Button("Unpin") { store.unpin(); presentation.configuring = false }
                    }
                    Spacer()
                    Button("Cancel") { presentation.configuring = false }.keyboardShortcut(.cancelAction)
                    Button("Pin session") {
                        store.pin(address: presentation.address.trimmingCharacters(in: .whitespacesAndNewlines), for: project.id)
                        presentation.configuring = false
                    }.keyboardShortcut(.defaultAction).disabled(presentation.address.isEmpty)
                }
            } else {
                Text("Choose Link Local Folder from the project menu first.")
            }
        }.font(.system(size: MaieType.small)).padding(16).frame(width: 330)
    }
}

struct SessionEvidenceView: View {
    let excerpt: SessionExcerpt

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(excerpt.pin.label).fontWeight(.semibold)
            Text(excerpt.note).foregroundStyle(.secondary)
            Text(verbatim: excerpt.text).textSelection(.enabled)
        }.font(.system(size: MaieType.small)).frame(maxWidth: .infinity, alignment: .leading)
    }
}
