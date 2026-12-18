import AppKit
import MaieCore
import SwiftUI
import UniformTypeIdentifiers

struct DecisionEditTarget: Identifiable {
    let id = UUID()
    let project: SavedProject
    let existingID: UUID?
    var title: String
    var text: String
}

private final class ProjectChatPresentation: ObservableObject {
    @Published var isDropTargeted = false
}

struct ProjectDiscussionView: View {
    @ObservedObject var store: ProjectStore
    @ObservedObject var connection: OpenAIConnection
    let claudeBusy: Bool
    let liveClaudeNotice: QuestionNotice?
    let onOpenClaudeQuestion: (QuestionNotice) -> Void
    let onRemember: (MemoryTarget) -> Void
    let onPersonalize: () -> Void
    let onEditDecision: (DecisionEditTarget) -> Void

    @StateObject private var presentation = ProjectChatPresentation()
    @FocusState private var composerFocused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var theme: MaieTheme { MaieTheme(scheme: scheme) }

    var body: some View {
        VStack(spacing: 0) {
            if let notice = liveClaudeNotice {
                HStack(spacing: 8) {
                    Circle().fill(theme.accent).frame(width: 6, height: 6)
                    Text(notice.count == 1 ? "Claude is asking a question" : "Claude is asking \(notice.count) questions")
                        .font(.system(size: MaieType.small, weight: .medium))
                    Spacer()
                    Button("Answer") { onOpenClaudeQuestion(notice) }
                        .font(.system(size: MaieType.small, weight: .medium))
                        .foregroundStyle(theme.paper)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(theme.accent, in: Capsule())
                        .buttonStyle(.plain)
                }
                .readingColumn().padding(.vertical, 9)
                .background(theme.accent.opacity(0.08))
                .overlay(alignment: .bottom) { Rectangle().fill(theme.line).frame(height: 1) }
            }
            if let project = store.project {
                if project.folder != nil {
                    SessionBar(store: store, project: project).id(project.id)
                }
                conversation(project)
                if let change = store.lastPreferenceChange {
                    HStack {
                        Text("Saved · \(change.summary)").foregroundStyle(theme.muted)
                        Spacer()
                        Button("Undo", action: store.undoPreferenceChange).disabled(store.isThinking)
                        Button(action: store.dismissPreferenceChange) { Image(systemName: "xmark") }
                            .accessibilityLabel("Dismiss")
                    }.readingColumn().font(.system(size: MaieType.small)).buttonStyle(.plain)
                        .padding(.vertical, 6)
                }
                composer
            }
            if !store.error.isEmpty {
                HStack(alignment: .center, spacing: 10) {
                    Text(store.error).font(.system(size: MaieType.small)).textSelection(.enabled)
                    Spacer()
                    if connection.needsReauth && connection.route == .chatGPTPlan {
                        Button("Sign in again") { Task { await connection.signIn() } }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                    Button { store.error = "" } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }.readingColumn().padding(.vertical, 8).background(Color.orange.opacity(0.08))
            }
        }
        .overlay {
            if presentation.isDropTargeted && store.project != nil {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .background(theme.accent.opacity(0.06))
                    .overlay(Text("Drop image or text file").font(.system(size: MaieType.body, weight: .medium)))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, .image, .plainText], isTargeted: $presentation.isDropTargeted) { providers in
            handleDrop(providers)
        }
        .onReceive(NotificationCenter.default.publisher(for: .maieFocusDiscussion)) { _ in composerFocused = true }
        .onDisappear { if !store.isThinking { store.cancelSessionRead() } }
    }

    private func conversation(_ project: SavedProject) -> some View {
        let messages = store.discussion.messages
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if messages.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("What are you working through?")
                                .font(.system(size: 22, design: .serif))
                            let briefCount = (project.brief.isEmpty ? 0 : 1) + project.pinnedFiles.count
                            let decisionCount = store.includedDecisions(for: project).count
                            let hasMemory = project.recallHistory == true || store.memory(for: project.id).hasContent
                            if briefCount == 0 && decisionCount == 0 && !hasMemory {
                                Text(project.folder == nil ? "Ask a question, paste a screenshot or drop a note." : "Pin a session and read an exchange, or ask independently.")
                                    .font(.system(size: MaieType.text)).foregroundStyle(theme.muted)
                            } else {
                                let parts = [
                                    hasMemory ? "Project memory" : nil,
                                    briefCount > 0 ? "Brief active" : nil,
                                    decisionCount > 0 ? "\(decisionCount) decision\(decisionCount == 1 ? "" : "s") active" : nil
                                ].compactMap { $0 }.joined(separator: " · ")
                                Text(parts).font(.system(size: MaieType.text)).foregroundStyle(theme.muted)
                            }
                            HStack {
                                Button("Personalize Maie…", action: onPersonalize)
                                if !project.isGeneral {
                                    Button("Set up project memory…") { onRemember(MemoryTarget(project: project)) }
                                }
                            }.controlSize(.small).padding(.top, 6).disabled(store.isThinking || claudeBusy)
                        }
                        .padding(.top, 14)
                    }
                    ForEach(messages) { message in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                if message.role == "user" {
                                    Text("You")
                                } else if message.isSecondOpinion == true {
                                    Text(message.modelLabel.map { "second opinion · \($0)" } ?? "second opinion")
                                } else {
                                    Text(message.modelLabel.map { "maie · \($0)" } ?? "maie")
                                }
                                Spacer()
                                let suggestion = ProjectMemory.candidate(message.text)
                                QuietAction(always: suggestion != nil) {
                                    Button(suggestion == nil ? "Remember…" : "Review memory suggestion…") {
                                        store.error = ""
                                        let source = "Project chat · \(message.role) · \(message.id.uuidString.prefix(8))"
                                        onRemember(MemoryTarget(project: project, excerpt: source + "\n" + (suggestion ?? message.text)))
                                    }.buttonStyle(.plain).foregroundStyle(theme.muted).disabled(store.isThinking)
                                }
                                if message.role != "user" {
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(message.text, forType: .string)
                                    } label: {
                                        Image(systemName: "doc.on.doc").font(.system(size: MaieType.caption))
                                    }.buttonStyle(.plain).foregroundStyle(theme.muted).help("Copy reply")
                                }
                            }
                            .font(.system(size: MaieType.caption, weight: .medium))
                            .foregroundStyle(message.role == "user" ? theme.muted : theme.accent)

                            if message.role == "user" {
                                Text(message.text).font(.system(size: MaieType.body)).lineSpacing(4).textSelection(.enabled)
                            } else {
                                MarkdownView(source: message.text, proposedPrompt: message.proposedPrompt)
                            }
                            if let source = message.sessionSource {
                                Label(source, systemImage: "pin").font(.system(size: MaieType.caption)).foregroundStyle(theme.muted)
                            }
                            if let sources = message.memorySources { MemorySources(text: sources) }
                            if !message.checkpoint.isEmpty {
                                DisclosureGroup("Attached note") {
                                    Text(message.checkpoint).font(.system(size: MaieType.text)).textSelection(.enabled)
                                }.font(.system(size: MaieType.small)).foregroundStyle(theme.muted)
                            }
                            if message.sentScreenshot {
                                Label("Image sent", systemImage: "photo")
                                    .font(.system(size: MaieType.small)).foregroundStyle(theme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(message.role == "user" ? 12 : 0)
                        .background(message.role == "user" ? theme.surface : .clear, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                        .modifier(RevealsQuietActionsOnHover())
                    }
                    if let suggestion = store.suggestedDecision, suggestion.projectID == project.id {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Suggested decision").font(.system(size: MaieType.small, weight: .medium)).foregroundStyle(theme.accent)
                            if !suggestion.title.isEmpty {
                                Text(suggestion.title).font(.system(size: MaieType.body, weight: .semibold))
                            }
                            Text(suggestion.text).font(.system(size: MaieType.body)).lineSpacing(3).textSelection(.enabled)
                            HStack(spacing: 10) {
                                Button("Review & Save") {
                                    onEditDecision(DecisionEditTarget(project: project, existingID: nil,
                                        title: suggestion.title, text: suggestion.text))
                                }.buttonStyle(.borderedProminent).controlSize(.small)
                                Button("Dismiss") { store.dismissSuggestedDecision() }
                                    .buttonStyle(.plain).foregroundStyle(theme.muted)
                            }.font(.system(size: MaieType.small))
                        }
                        .padding(12)
                        .background(theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.accent.opacity(0.22), lineWidth: 1))
                    }
                    if store.isThinking {
                        VStack(alignment: .leading, spacing: 8) {
                            if !store.streamingReply.isEmpty {
                                Text("maie").font(.system(size: MaieType.caption, weight: .medium)).foregroundStyle(theme.accent)
                                MarkdownView(source: store.streamingReply)
                            }
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(store.streamingReply.isEmpty ? "Thinking…" : "Replying…")
                                    .font(.system(size: MaieType.small)).foregroundStyle(theme.muted)
                                Button("Stop", action: store.stopResponse)
                                    .font(.system(size: MaieType.small)).buttonStyle(.plain).foregroundStyle(theme.accent)
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("project-discussion-end")
                }.readingColumn().padding(.top, 12).padding(.bottom, 14)
            }.frame(maxHeight: .infinity)
                .onChange(of: store.discussion.messages.last?.id) { messageID in
                    guard messageID != nil else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        reader.scrollTo("project-discussion-end", anchor: .bottom)
                    }
                }
                .onChange(of: store.streamingReply.count) { count in
                    guard count > 0 else { return }
                    reader.scrollTo("project-discussion-end", anchor: .bottom)
                }
        }
    }

    private var canSend: Bool {
        !store.isThinking && !store.checkingSession && !connection.busy && !claudeBusy &&
        !store.discussion.composer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ModelPicker(connection: connection).disabled(store.isThinking || claudeBusy)
                Spacer()
                Button(action: pasteAttachment) { Label("Paste", systemImage: "paperclip") }
                    .buttonStyle(.borderless).foregroundStyle(theme.muted).disabled(store.isThinking)
                    .help("Paste a screenshot, copied image file, or text note (or drag & drop)")
            }.font(.system(size: MaieType.small))
            if let screenshot = store.discussion.screenshot {
                HStack(spacing: 10) {
                    ProjectScreenshotPreview(screenshot: screenshot, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Image attached").font(.system(size: MaieType.small, weight: .medium))
                        Text("Will ask for review before sending").font(.system(size: MaieType.caption)).foregroundStyle(theme.muted)
                    }
                    Spacer()
                    Button(action: store.removeScreenshot) { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(theme.muted)
                        .accessibilityLabel("Remove image").disabled(store.isThinking)
                }
                .padding(8)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.line, lineWidth: 1))
            }
            if !store.discussion.checkpoint.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "doc.text").font(.system(size: MaieType.small)).foregroundStyle(theme.accent).padding(.top, 2)
                    Text(store.discussion.checkpoint).font(.system(size: MaieType.small)).lineLimit(2).foregroundStyle(theme.muted)
                    Spacer()
                    Button(action: store.removeCheckpoint) { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(theme.muted)
                        .accessibilityLabel("Remove note").disabled(store.isThinking)
                }
                .padding(8)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.line, lineWidth: 1))
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask Maie…", text: Binding(get: { store.discussion.composer }, set: editComposer), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: MaieType.body)).lineLimit(1...4).focused($composerFocused)
                    .accessibilityLabel("Ask Maie").disabled(store.isThinking)
                    .onSubmit { if canSend { store.requestSend() } }
                Button(action: store.prepare) {
                    Image(systemName: "eye").font(.system(size: MaieType.small)).frame(width: 24, height: 24)
                }.buttonStyle(.plain).foregroundStyle(theme.muted)
                    .help("Preview before sending")
                    .disabled(!canSend)
                Button(action: store.requestSend) {
                    Image(systemName: "arrow.up").font(.system(size: MaieType.text, weight: .semibold))
                        .foregroundStyle(canSend ? theme.paper : theme.muted)
                        .frame(width: 26, height: 26)
                        .background(canSend ? theme.accent : theme.ink.opacity(0.08), in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("Send")
                    .disabled(!canSend)
                    .popover(isPresented: Binding(get: { store.preview != nil }, set: { if !$0 { store.preview = nil } }),
                             arrowEdge: .top) {
                        if let preview = store.preview {
                            ProjectPayloadView(preview: preview, modelName: preview.modelLabel, usage: connection.usageLabel(for: preview.model),
                                send: store.sendPreview, sendOnly: store.sendWithoutPreferenceChange, cancel: { store.preview = nil })
                                .disabled(claudeBusy)
                        }
                    }
            }
            .padding(.horizontal, 11).padding(.vertical, 9)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 1))
        }
        .readingColumn().padding(.vertical, 10)
        .background(theme.paper)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func editComposer(_ text: String) {
        let event = NSApp.currentEvent
        let typed = event?.type == .keyDown &&
            event?.modifierFlags.intersection([.command, .control]).isEmpty == true
        store.editComposer(text, directKeyEvent: typed)
    }

    private func pasteAttachment() {
        let clipboard = NSPasteboard.general
        if let type = clipboard.availableType(from: [.png, .tiff]), let image = clipboard.data(forType: type) {
            store.pasteScreenshot(image)
        } else if let urls = clipboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
                  let first = urls.first {
            store.attachFile(first)
        } else if let text = clipboard.string(forType: .string) {
            store.pasteCheckpoint(text)
        } else {
            store.error = "Copy an image or text first."
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard store.project != nil, !store.isThinking else { return false }
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                    else if let direct = item as? URL { url = direct }
                    else { url = nil }
                    if let url { Task { @MainActor in store.attachFile(url) } }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    if let data { Task { @MainActor in store.pasteScreenshot(data) } }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    let text: String?
                    if let string = item as? String { text = string }
                    else if let data = item as? Data { text = String(data: data, encoding: .utf8) }
                    else { text = nil }
                    if let text { Task { @MainActor in store.pasteCheckpoint(text) } }
                }
                return true
            }
        }
        return false
    }
}

private final class DecisionEditorFields: ObservableObject {
    @Published var title: String
    @Published var text: String
    init(title: String, text: String) { self.title = title; self.text = text }
}

struct ProjectDecisionEditor: View {
    let target: DecisionEditTarget
    @ObservedObject var store: ProjectStore
    @StateObject private var fields: DecisionEditorFields
    @Environment(\.dismiss) private var dismiss

    init(target: DecisionEditTarget, store: ProjectStore) {
        self.target = target
        self.store = store
        _fields = StateObject(wrappedValue: DecisionEditorFields(title: target.title, text: target.text))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(target.existingID == nil ? "New Decision" : "Edit Decision")
                .font(.system(size: 20, design: .serif))
            TextField("Short title", text: $fields.title)
                .textFieldStyle(.roundedBorder).font(.system(size: MaieType.body))
            TextEditor(text: $fields.text).font(.system(size: MaieType.body)).frame(minHeight: 128)
                .accessibilityLabel("Decision and reasoning")
                .border(.secondary.opacity(0.3))
            if !store.error.isEmpty { Text(store.error).font(.system(size: MaieType.small)).foregroundStyle(.orange) }
            HStack {
                if let existingID = target.existingID {
                    Button("Remove", role: .destructive) {
                        if store.removeDecision(existingID, for: target.project.id) { dismiss() }
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if store.saveDecision(id: target.existingID, title: fields.title, text: fields.text, for: target.project.id) {
                        dismiss()
                    }
                }.keyboardShortcut(.defaultAction)
                    .disabled(fields.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20).frame(width: 380)
    }
}

private struct ProjectPayloadView: View {
    let preview: ProjectSendPreview
    let modelName: String
    let usage: String
    let send: () -> Void
    let sendOnly: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Review before sending").font(.system(size: 20, design: .serif))
            Text("\(modelName) · \(preview.billing)")
                .font(.system(size: MaieType.small)).foregroundStyle(.secondary)
            Text("\(preview.effort.label) · \(usage)").font(.system(size: MaieType.caption)).foregroundStyle(.secondary)
            Text("Sends \(preview.history.count) recent messages and \(preview.decisions.count) saved decision\(preview.decisions.count == 1 ? "" : "s")\(preview.briefContext.isEmpty ? "" : " + project brief").")
                .font(.system(size: MaieType.small)).foregroundStyle(.secondary)
            if !preview.memoryContext.isEmpty {
                Text("Review the included memory sources below.").font(.system(size: MaieType.caption))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let excerpt = preview.excerpt {
                        SessionEvidenceView(excerpt: excerpt)
                        Divider()
                    }
                    if !preview.memoryContext.isEmpty { MemorySources(text: preview.memoryContext) }
                    Text(preview.message.inputText).textSelection(.enabled)
                    if let screenshot = preview.screenshot {
                        ProjectScreenshotPreview(screenshot: screenshot, height: 140)
                    }
                    DisclosureGroup("Full text sent to \(preview.providerName)") {
                        Text(([preview.instructions, preview.context] + preview.history.map {
                            "\($0.role): \($0.inputText)"
                        } + [preview.message.inputText]).joined(separator: "\n\n"))
                            .font(.system(size: MaieType.small)).textSelection(.enabled).padding(.top, 8)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.font(.system(size: MaieType.body))
            if let change = preview.preferenceChange {
                Text("After a successful reply, save this preference?").font(.system(size: MaieType.small))
                Text(change.summary).font(.system(size: MaieType.small, weight: .medium))
            }
            HStack {
                Button("Back", action: cancel)
                Spacer()
                if preview.preferenceChange != nil { Button("Send only", action: sendOnly) }
                Button(preview.preferenceChange == nil ? "Send" : "Send & save", action: send).buttonStyle(.borderedProminent)
            }
        }.padding(16).frame(width: 360, height: preview.excerpt == nil && preview.preferenceChange == nil ? 320 : 420)
    }
}

private struct ProjectScreenshotPreview: View {
    let screenshot: ProjectScreenshot
    let height: CGFloat

    var body: some View {
        if let image = NSImage(data: screenshot.jpeg) {
            Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: height)
                .accessibilityLabel("Attached image")
        }
    }
}
