import AppKit
import MaieCore
import SwiftUI

@MainActor private final class PersonalFields: ObservableObject {
    @Published var note = PersonalNote.preferences
    @Published var draft: PersonalDraft?
    @Published var text = ""
    @Published var revisions: [PersonalRevision] = []
    @Published var conflict: PersonalDraft?
    @Published var interviewing = false
    @Published var notice = ""

    var edited: Bool {
        guard let draft else { return false }
        if draft.original == nil && text.isEmpty { return false }
        return !text.utf8.elementsEqual((draft.original ?? "").utf8)
    }

    func load(_ note: PersonalNote, from memory: PersonalMemory) {
        self.note = note
        draft = nil
        conflict = nil
        text = ""
        revisions = []
        notice = ""
        do {
            let snapshot = try memory.draft(note)
            draft = snapshot
            text = snapshot.original ?? ""
            revisions = try memory.revisions(note)
        } catch { notice = error.localizedDescription }
    }
}

struct PersonalMemoryView: View {
    @ObservedObject var store: ProjectStore
    @StateObject private var fields = PersonalFields()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Personalization").font(.system(size: 21, design: .serif))
                Spacer()
                Menu("History") {
                    ForEach(fields.revisions) { revision in
                        Button(revision.date.formatted(date: .abbreviated, time: .standard)) {
                            fields.text = revision.text
                            fields.notice = "Review this previous version before saving."
                        }
                    }
                }.fixedSize().disabled(fields.revisions.isEmpty || fields.edited || fields.conflict != nil)
            }
            Picker("Note", selection: Binding(get: { fields.note }, set: { fields.load($0, from: store.personalMemory) })) {
                Text("Preferences").tag(PersonalNote.preferences)
                Text("Personality").tag(PersonalNote.personality)
            }.pickerStyle(.segmented).labelsHidden().disabled(fields.edited || fields.conflict != nil)
            Text(fields.note == .preferences
                 ? "What should Maie know about you? These preferences apply to General and every project chat."
                 : "Describe how Maie should collaborate, explain and challenge ideas in all chats. Only you can save changes here.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            HStack {
                Text(fields.note.filename).font(.headline)
                Spacer()
                if fields.note == .preferences {
                    Button("Personal interview…") { fields.interviewing = true }.disabled(fields.draft == nil || fields.conflict != nil)
                }
                Text("\(fields.text.utf8.count) / \(PersonalNote.limit) B")
                    .foregroundStyle(fields.text.utf8.count > PersonalNote.limit ? Color.orange : .secondary)
            }
            TextEditor(text: $fields.text).font(.system(size: MaieType.text, design: .monospaced))
                .accessibilityLabel(fields.note.filename).border(.secondary.opacity(0.25))
                .disabled(fields.draft == nil)
            if let conflict = fields.conflict {
                Text("Current version on disk").fontWeight(.medium)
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
                }.frame(height: 76)
                HStack {
                    Button("Load disk version") { fields.load(fields.note, from: store.personalMemory) }
                    Button("Keep editing my draft") {
                        fields.draft = conflict
                        fields.conflict = nil
                        fields.notice = "Merge any changes you want to keep. Saving will replace the version you reviewed."
                    }
                }
            } else {
                storage
            }
            if store.personalMemory.folder != nil, let warning = MarkdownFolder.sensitiveDataWarning(in: fields.text) {
                Text(warning).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if !fields.notice.isEmpty { Text(fields.notice).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save changes", action: save).buttonStyle(.borderedProminent)
                    .disabled(store.isThinking || !fields.edited || fields.draft == nil || fields.conflict != nil ||
                              fields.text.utf8.count > PersonalNote.limit)
            }
        }
        .font(.system(size: MaieType.text)).padding(18).frame(width: 440, height: 540)
        .onAppear { if fields.draft == nil { fields.load(fields.note, from: store.personalMemory) } }
        .sheet(isPresented: $fields.interviewing) {
            MemoryInterviewView(.personal, draft: $fields.text)
        }
    }

    private var storage: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(store.personalMemory.folder?.path ?? "Private app storage")
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                Button("Choose folder…") { chooseFolder() }
                if store.personalMemory.folder != nil {
                    Button("Disconnect") { switchFolder(nil) }
                }
            }.disabled(fields.edited || fields.conflict != nil || store.isThinking)
            Text("A dedicated folder holds preferences, personality and project notes. Switching folders leaves files in place. Keep credentials, transcripts and work data out.")
                .font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose a dedicated Maie folder"
        panel.message = "Maie will use preferences.md, personality.md and project notes here. Existing files are never migrated automatically."
        panel.prompt = "Use folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.resolvesAliases = false
        if panel.runModal() == .OK, let url = panel.url { switchFolder(url) }
    }

    private func switchFolder(_ folder: URL?) {
        do {
            try store.chooseMarkdownFolder(folder)
            fields.load(fields.note, from: store.personalMemory)
        } catch { fields.notice = error.localizedDescription }
    }

    private func save() {
        guard let draft = fields.draft else { return }
        do {
            try store.savePersonalNote(fields.text, replacing: draft)
            fields.load(fields.note, from: store.personalMemory)
            if fields.notice.isEmpty { fields.notice = "Saved. Review the updated context on your next send." }
        } catch {
            fields.notice = error.localizedDescription
            if let current = try? store.personalMemory.draft(fields.note), current != draft {
                fields.conflict = current
            }
        }
    }
}
