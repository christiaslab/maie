import AppKit
import MaieCore
import SwiftUI
import UniformTypeIdentifiers

struct MemorySources: View {
    let text: String
    var body: some View {
        DisclosureGroup("Memory supplied") {
            Text(text).font(.system(size: MaieType.small)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        }.font(.system(size: MaieType.small)).foregroundStyle(.secondary)
    }
}

struct MemoryTarget: Identifiable {
    let id = UUID()
    let project: SavedProject
    var excerpt: String = ""
}

@MainActor private final class MemoryFields: ObservableObject {
    @Published var text = ""
    @Published var draft: ProjectMemoryDraft?
    @Published var conflict: ProjectMemoryDraft?
    @Published var archive: ProjectArchive?
    @Published var messages: [ProjectMessage] = []
    @Published var readError = ""
    @Published var notice = ""
    @Published var copied = false
    @Published var interviewing = false

    var normalizedText: String { text == ProjectMemory.template ? "" : text }
    var edited: Bool {
        guard let draft else { return false }
        if draft.original == nil && normalizedText.isEmpty { return false }
        return !normalizedText.utf8.elementsEqual((draft.original ?? "").utf8)
    }

    init(local: ProjectMemory, target: MemoryTarget) {
        load(from: local, excerpt: target.excerpt)
    }

    func load(from local: ProjectMemory, excerpt: String = "") {
        draft = nil
        conflict = nil
        readError = ""
        notice = ""
        do {
            let snapshot = try local.draft()
            draft = snapshot
            let body = snapshot.original ?? ""
            text = body.isEmpty ? ProjectMemory.template : body
            if !excerpt.isEmpty {
                // A model reply is only a candidate, even when it contains Markdown headings.
                let quote = excerpt.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
                if let range = text.range(of: "## Exploring\n") {
                    text.insert(contentsOf: "\n" + quote + "\n", at: range.upperBound)
                } else {
                    text += "\n\n## Exploring\n\n" + quote + "\n"
                }
                notice = "Review and shorten the quoted passage before saving."
            }
        } catch { readError = error.localizedDescription }
    }

    func show(_ record: ProjectArchive?, from local: ProjectMemory) {
        notice = ""
        do {
            messages = try record.map { try local.messages($0) } ?? []
            archive = record
        } catch { notice = "Could not read the selected archive." }
    }
}

struct ProjectMemoryView: View {
    @ObservedObject var store: ProjectStore
    let target: MemoryTarget
    @StateObject private var fields: MemoryFields
    @Environment(\.dismiss) private var dismiss

    private var liveProject: SavedProject {
        store.projects.first { $0.id == target.project.id } ?? target.project
    }

    private var local: ProjectMemory {
        store.memory(for: target.project.id)
    }

    init(store: ProjectStore, target: MemoryTarget) {
        self.store = store
        self.target = target
        let initial = store.memory(for: target.project.id)
        _fields = StateObject(wrappedValue: MemoryFields(local: initial, target: target))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(liveProject.name).font(.system(size: 19, design: .serif)).lineLimit(1)
                Spacer()
                Menu {
                    Button(local.document.lastPathComponent) { fields.show(nil, from: local) }
                    Divider()
                    ForEach(liveProject.archives.reversed()) { record in
                        Button("\(record.date.formatted()) · \(record.title)") {
                            fields.show(record, from: local)
                        }
                    }
                } label: { Text("History (\(liveProject.archives.count))") }
                    .fixedSize().disabled(liveProject.archives.isEmpty)
            }
            if let archive = fields.archive {
                HStack {
                    Text(archive.date.formatted()).foregroundStyle(.secondary)
                    Spacer()
                    if archive.revision, let previous = fields.messages.first?.text {
                        Button("Load into draft") {
                            fields.text = previous.isEmpty ? ProjectMemory.template : previous
                            fields.archive = nil
                            fields.notice = "Review this previous version before saving."
                        }.disabled(fields.edited || fields.conflict != nil)
                    }
                    Button("Back to memory") { fields.show(nil, from: local) }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(fields.messages) { message in
                            Text(archive.revision ? archive.title :
                                 "\(message.role == "user" ? "You" : "Maie") · \(message.id.uuidString.prefix(8))")
                                .font(.system(size: MaieType.caption)).foregroundStyle(.secondary)
                            Text(message.inputText).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            if let sources = message.memorySources { MemorySources(text: sources) }
                            Divider()
                        }
                    }
                }.id(archive.id)
            } else if !fields.readError.isEmpty {
                Text(fields.readError).foregroundStyle(.orange)
                Spacer()
            } else {
                editor
            }
            if let conflict = fields.conflict {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Current version on disk (\(conflict.url.lastPathComponent))").fontWeight(.medium)
                    ScrollView {
                        if let disk = conflict.original {
                            if disk.isEmpty {
                                Text("Empty file").foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                Text(verbatim: disk).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            Text("File removed or not yet created").foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.frame(height: 82)
                    HStack {
                        Button("Load disk version") {
                            store.error = ""
                            fields.load(from: local)
                        }
                        Button("Keep editing my draft") {
                            store.error = ""
                            fields.draft = conflict
                            fields.conflict = nil
                            fields.notice = "Merge any changes you want to keep. Saving will replace the version you reviewed."
                        }
                    }
                }
            }
            if local.isPortable, let warning = MarkdownFolder.sensitiveDataWarning(in: fields.text) {
                Text(warning).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if !fields.notice.isEmpty { Text(fields.notice).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if !store.error.isEmpty { Text(store.error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([local.document]) }
                    .disabled(!local.hasDocument)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save memory", action: save).buttonStyle(.borderedProminent)
                    .disabled(store.isThinking || fields.archive != nil || !fields.readError.isEmpty ||
                              fields.draft == nil || fields.conflict != nil || !fields.edited ||
                              fields.text.utf8.count > ProjectMemory.limit)
            }
        }.font(.system(size: MaieType.text)).padding(18).frame(width: 460, height: 580)
    }

    private func save() {
        guard let snapshot = fields.draft else { return }
        let text = fields.normalizedText
        if store.saveMemory(text, replacing: snapshot, recall: liveProject.recallHistory == true) {
            dismiss()
        } else if let current = try? local.draft(), current != snapshot {
            fields.conflict = current
        }
    }

    private func importHandoff() {
        let panel = NSOpenPanel()
        panel.title = "Review a Markdown handoff"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.resolvesAliases = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            fields.text = try ProjectMemory.handoff(from: url, addingTo: fields.text)
            fields.notice = "Added \(url.lastPathComponent) to this draft. Remove any sensitive details before saving."
        } catch { fields.notice = error.localizedDescription }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(local.isPortable ? "Project notes" : "Memory.md").font(.headline)
                Spacer()
                if !liveProject.isGeneral {
                    Button("Import handoff…", action: importHandoff).disabled(fields.conflict != nil)
                    Button("Project interview…") { fields.interviewing = true }.disabled(fields.conflict != nil)
                }
            }
            .sheet(isPresented: $fields.interviewing) {
                MemoryInterviewView(.project, draft: $fields.text)
            }
            if local.isPortable {
                Text(verbatim: local.document.lastPathComponent).font(.caption).textSelection(.enabled)
                Text("Saved in your selected folder. Exclude credentials, transcripts and employer or client data.").foregroundStyle(.secondary)
            }
            Text("Chat uses Active and Exploring. Keep old decisions under ## Superseded for local review. Claude questions use memory only with project context enabled.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(fields.copied ? "Copied ✓" : "Copy handoff prompt") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(DiscussionGuidance.handoff, forType: .string)
                    fields.copied = true
                    fields.notice = "Paste the prompt into your existing chat. Review its reply here before saving."
                }
                Spacer()
                Text("\(fields.text.utf8.count) / \(ProjectMemory.limit) B")
                    .foregroundStyle(fields.text.utf8.count > ProjectMemory.limit ? Color.orange : .secondary)
            }
            TextEditor(text: $fields.text).font(.system(size: MaieType.text, design: .monospaced))
                .accessibilityLabel("Project memory Markdown")
                .border(.secondary.opacity(0.25))
        }
    }
}
