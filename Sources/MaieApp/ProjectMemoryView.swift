import AppKit
import MaieCore
import SwiftUI

struct MemorySources: View {
    let text: String
    var body: some View {
        DisclosureGroup("Project memory supplied") {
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

private final class MemoryFields: ObservableObject {
    @Published var text = ""
    @Published var original = ""
    @Published var archive: ProjectArchive?
    @Published var messages: [ProjectMessage] = []
    @Published var readError = ""
    @Published var notice = ""
    @Published var copied = false

    init(local: ProjectMemory, target: MemoryTarget) {
        do {
            original = try local.read()
            text = original.isEmpty ? ProjectMemory.template : original
            if !target.excerpt.isEmpty {
                // A model reply is only a candidate, even when it contains Markdown headings.
                let quote = target.excerpt.components(separatedBy: .newlines).map { "> " + $0 }.joined(separator: "\n")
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
    let local: ProjectMemory
    @StateObject private var fields: MemoryFields
    @Environment(\.dismiss) private var dismiss

    init(store: ProjectStore, target: MemoryTarget) {
        self.store = store
        self.target = target
        let local = store.memory(for: target.project.id)
        self.local = local
        _fields = StateObject(wrappedValue: MemoryFields(local: local, target: target))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(target.project.name).font(.system(size: 19, design: .serif)).lineLimit(1)
                Spacer()
                Menu {
                    Button("Memory.md") { fields.show(nil, from: local) }
                    Divider()
                    ForEach(target.project.archives.reversed()) { record in
                        Button("\(record.date.formatted()) · \(record.title)") {
                            fields.show(record, from: local)
                        }
                    }
                } label: { Text("History (\(target.project.archives.count))") }
                    .fixedSize().disabled(target.project.archives.isEmpty)
            }
            if let archive = fields.archive {
                HStack {
                    Text(archive.date.formatted()).foregroundStyle(.secondary)
                    Spacer()
                    Button("Back to memory") { fields.show(nil, from: local) }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(fields.messages) { message in
                            Text(archive.revision ? "Earlier Memory.md" :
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
            if !fields.notice.isEmpty { Text(fields.notice).foregroundStyle(.secondary) }
            if !store.error.isEmpty { Text(store.error).foregroundStyle(.orange) }
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([local.document]) }
                    .disabled(!FileManager.default.fileExists(atPath: local.document.path))
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save memory") {
                    let text = fields.text == ProjectMemory.template ? "" : fields.text
                    if store.saveMemory(text, replacing: fields.original, recall: false, for: target.project.id) {
                        dismiss()
                    }
                }.buttonStyle(.borderedProminent)
                    .disabled(store.isThinking || fields.archive != nil || !fields.readError.isEmpty ||
                              fields.text.utf8.count > ProjectMemory.limit)
            }
        }.font(.system(size: MaieType.text)).padding(18).frame(width: 460, height: 560)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Memory.md").font(.headline)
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
