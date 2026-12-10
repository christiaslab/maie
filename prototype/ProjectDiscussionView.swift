import AppKit
import SwiftUI

private final class ProjectDecisionPresentation: ObservableObject {
    @Published var project: SavedProject?
    @Published var text = ""
}

struct ProjectDiscussionView: View {
    @ObservedObject var store: ProjectStore
    @ObservedObject var connection: OpenAIConnection
    let claudeBusy: Bool
    @StateObject private var decisionEditor = ProjectDecisionPresentation()
    @FocusState private var composerFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                projectMenu
                Spacer()
                if let project = store.project {
                    Button("Decision") {
                        store.error = ""
                        decisionEditor.text = project.decision?.text ?? ""
                        decisionEditor.project = project
                    }.disabled(store.isThinking)
                    Button("New Discussion") {
                        store.newDiscussion()
                        composerFocused = true
                    }.disabled(!store.discussion.hasContent)
                }
            }.buttonStyle(.borderless).font(.system(size: 12)).padding(16)
            Divider()
            if let project = store.project {
                conversation(project)
                Divider()
                composer
            } else {
                Spacer()
                VStack(alignment: .leading, spacing: 12) {
                    Text("Discuss a project").font(.system(size: 25, design: .serif))
                    Text("Bring a screenshot or checkpoint and think it through with Maie.")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                    Button("Choose Folder…", action: chooseFolder).buttonStyle(.bordered)
                }.readingColumn()
                Spacer()
            }
            if !store.error.isEmpty {
                Text(store.error).font(.system(size: 11)).textSelection(.enabled)
                    .readingColumn().padding(.vertical, 8).background(Color.orange.opacity(0.08))
            }
        }
        .sheet(item: $decisionEditor.project) { project in
            ProjectDecisionEditor(project: project, store: store, text: $decisionEditor.text)
        }
        .onReceive(NotificationCenter.default.publisher(for: .maieFocusDiscussion)) { _ in composerFocused = true }
        .onDisappear { store.preview = nil }
    }

    private var projectMenu: some View {
        Menu {
            ForEach(store.projects) { project in
                Button(project.folder) { store.select(project.id) }
            }
            if !store.projects.isEmpty { Divider() }
            Button("Choose Folder…", action: chooseFolder)
        } label: {
            Text(store.project?.name ?? "Projects").lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .help(store.project?.folder ?? "Choose a project folder")
        .accessibilityLabel("Project folder")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Project Folder"
        panel.prompt = "Open Project"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window) { response in
                if response == .OK, let url = panel.url { store.open(url) }
            }
        } else {
            panel.begin { response in
                if response == .OK, let url = panel.url { store.open(url) }
            }
        }
    }

    private func conversation(_ project: SavedProject) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let decision = project.decision {
                        VStack(alignment: .leading, spacing: 6) {
                            Toggle("Include saved decision", isOn: Binding(
                                get: { store.discussion.includesDecision }, set: store.setIncludesDecision))
                                .toggleStyle(.switch).controlSize(.mini).disabled(store.isThinking)
                            Text(decision.text).font(.system(size: 13)).textSelection(.enabled)
                        }.font(.system(size: 11))
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if store.discussion.messages.isEmpty {
                        Text("What would you like to think through?")
                            .font(.system(size: 20, design: .serif))
                    }
                    ForEach(store.discussion.messages) { message in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(message.role == "user" ? "You" : "Maie")
                                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                            let text = message.role == "user" ? AttributedString(message.text) : DiscussionGuidance.displayText(message.text)
                            Text(text).font(.system(size: 13)).textSelection(.enabled)
                            if !message.checkpoint.isEmpty {
                                DisclosureGroup("Pasted checkpoint") {
                                    Text(message.checkpoint).font(.system(size: 12)).textSelection(.enabled)
                                }.font(.system(size: 11))
                            }
                            if message.sentScreenshot {
                                Label("Screenshot sent", systemImage: "photo")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                            .padding(message.role == "user" ? 10 : 0)
                            .background(.primary.opacity(message.role == "user" ? 0.035 : 0), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if store.isThinking {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("Thinking…").font(.system(size: 11))
                            Button("Stop", action: store.stopResponse)
                        }
                    }
                    Color.clear.frame(height: 1).id("project-discussion-end")
                }.readingColumn().padding(.top, 16)
            }.frame(maxHeight: .infinity)
                .onChange(of: store.discussion.messages.last?.id) { messageID in
                    guard messageID != nil else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        reader.scrollTo("project-discussion-end", anchor: .bottom)
                    }
                }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ModelPicker(connection: connection).disabled(store.isThinking || claudeBusy)
                Spacer()
                Button(action: pasteAttachment) { Label("Paste Attachment", systemImage: "clipboard") }
                    .buttonStyle(.borderless).disabled(store.isThinking)
                    .help("Paste a copied screenshot or a text checkpoint")
            }.font(.system(size: 11))
            if let screenshot = store.discussion.screenshot {
                attachmentLabel("Screenshot", icon: "photo", remove: store.removeScreenshot)
                ProjectScreenshotPreview(screenshot: screenshot, height: 76)
            }
            if !store.discussion.checkpoint.isEmpty {
                attachmentLabel("Pasted checkpoint", icon: "doc.text", remove: store.removeCheckpoint)
                Text(store.discussion.checkpoint).font(.system(size: 11)).lineLimit(2)
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom) {
                TextField("Ask Maie…", text: Binding(get: { store.discussion.composer }, set: store.setComposer), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...4).focused($composerFocused)
                    .accessibilityLabel("Ask Maie").disabled(store.isThinking)
                    .onSubmit { if !claudeBusy { store.prepare() } }
                Button(action: store.prepare) {
                    Image(systemName: "arrow.up").frame(width: 24, height: 24)
                }.buttonStyle(.borderless).accessibilityLabel("Review message")
                    .disabled(store.isThinking || connection.busy || claudeBusy ||
                        store.discussion.composer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .popover(isPresented: Binding(get: { store.preview != nil }, set: { if !$0 { store.preview = nil } }),
                             arrowEdge: .top) {
                        if let preview = store.preview {
                            ProjectPayloadView(preview: preview, modelName: connection.currentModel?.name ?? preview.model,
                                send: store.sendPreview, cancel: { store.preview = nil })
                                .disabled(claudeBusy)
                        }
                    }
            }.padding(9).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
        }.readingColumn().padding(.vertical, 10)
    }

    private func attachmentLabel(_ title: String, icon: String, remove: @escaping () -> Void) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Button(action: remove) { Image(systemName: "xmark.circle") }
                .buttonStyle(.borderless).accessibilityLabel("Remove \(title.lowercased())")
                .disabled(store.isThinking)
        }.font(.system(size: 11))
    }

    private func pasteAttachment() {
        let clipboard = NSPasteboard.general
        if let type = clipboard.availableType(from: [.png, .tiff]), let image = clipboard.data(forType: type) {
            store.pasteScreenshot(image)
        } else if let text = clipboard.string(forType: .string) {
            store.pasteCheckpoint(text)
        } else {
            store.error = "Copy a screenshot or a text checkpoint first."
        }
    }
}

private struct ProjectDecisionEditor: View {
    let project: SavedProject
    @ObservedObject var store: ProjectStore
    @Binding var text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Project Decision").font(.system(size: 22, design: .serif))
            Text(project.name).font(.system(size: 12)).foregroundStyle(.secondary)
            Text("Write what you decided and why. Maie can recall this in a new discussion.")
                .font(.system(size: 12))
            TextEditor(text: $text).font(.system(size: 13)).frame(minHeight: 128)
                .accessibilityLabel("Decision and reasoning")
                .border(.secondary.opacity(0.3))
            if !store.error.isEmpty { Text(store.error).font(.system(size: 11)).foregroundStyle(.secondary) }
            HStack {
                if project.decision != nil {
                    Button("Remove Decision", role: .destructive) { save("") }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Decision") { save(text) }.keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20).frame(width: 380)
    }

    private func save(_ value: String) {
        if store.saveDecision(value, for: project.id) { dismiss() }
    }
}

private struct ProjectPayloadView: View {
    let preview: ProjectSendPreview
    let modelName: String
    let send: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Review Message").font(.system(size: 22, design: .serif))
            Text("\(modelName) · \(preview.effort.label) · \(preview.billing)")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("Includes \(preview.history.count) recent messages. \(preview.decision == nil ? "Saved decision record not included." : "Saved decision record included.")")
                Text("Turning off **Include saved decision** excludes only the saved record. Recent messages may still contain the decision.")
            }.font(.system(size: 11)).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(preview.message.inputText).textSelection(.enabled)
                    if let screenshot = preview.screenshot {
                        ProjectScreenshotPreview(screenshot: screenshot, height: 140)
                    }
                    DisclosureGroup("View all text sent to OpenAI") {
                        Text(([ProjectStore.instructions, preview.context] + preview.history.map {
                            "\($0.role): \($0.inputText)"
                        } + [preview.message.inputText]).joined(separator: "\n\n"))
                            .font(.system(size: 11)).textSelection(.enabled).padding(.top, 8)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.font(.system(size: 13))
            HStack {
                Button("Back", action: cancel)
                Spacer()
                Button("Send to OpenAI", action: send).buttonStyle(.borderedProminent)
            }
        }.padding(16).frame(width: 360, height: 320)
    }
}

private struct ProjectScreenshotPreview: View {
    let screenshot: ProjectScreenshot
    let height: CGFloat

    var body: some View {
        if let image = NSImage(data: screenshot.jpeg) {
            Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: height)
                .accessibilityLabel("Attached screenshot")
        }
    }
}
