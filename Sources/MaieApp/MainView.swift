import AppKit
import MaieCore
import SwiftUI

extension Notification.Name {
    static let maieFocusDiscussion = Notification.Name("maie.focusDiscussion")
    static let maieNewChat = Notification.Name("maie.newChat")
}

private struct ConversationScrollState: Equatable {
    let requestID: UUID
    let messageCount: Int
    let streamingLength: Int
    let proposal: String?
    let isThinking: Bool
    let isExpanded: Bool
    let isWaiting: Bool
    let revealID: UUID
}

private struct ConversationEnd: NSViewRepresentable {
    let state: ConversationScrollState

    final class EndView: NSView {
        var scrollState: ConversationScrollState?
        var scrollToQuestion = false
        var animateScroll = false
        private var needsScroll = false
        private var scrollScheduled = false
        private var followsBottom = false
        private var isScrolling = false
        private var scrolledOrigin: NSPoint?
        private weak var observedDocument: NSView?

        func requestScroll() {
            needsScroll = true
            followsBottom = !scrollToQuestion
            scheduleScroll()
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observeDocument()
            if window != nil { scheduleScroll() }
        }
        override func layout() {
            super.layout()
            observeDocument()
            scheduleScroll()
        }
        private func observeDocument() {
            guard let scroll = enclosingScrollView, let document = scroll.documentView, document !== observedDocument else { return }
            NotificationCenter.default.removeObserver(self)
            observedDocument = document
            document.postsFrameChangedNotifications = true
            scroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(documentResized),
                                                   name: NSView.frameDidChangeNotification, object: document)
            NotificationCenter.default.addObserver(self, selector: #selector(clipMoved),
                                                   name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        }
        @objc private func documentResized() {
            guard followsBottom else { return }
            needsScroll = true
            scheduleScroll()
        }
        @objc private func clipMoved() {
            guard followsBottom, !isScrolling, let scroll = enclosingScrollView, let document = scroll.documentView else { return }
            let clip = scroll.contentView.bounds
            let gap = document.isFlipped ? document.bounds.maxY - clip.maxY : clip.minY - document.bounds.minY
            if clip.origin != scrolledOrigin && gap > 2 { followsBottom = false }
        }
        private func scheduleScroll() {
            guard needsScroll, !scrollScheduled, window != nil else { return }
            scrollScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scrollScheduled = false
                guard self.needsScroll, let scroll = self.enclosingScrollView,
                      let document = scroll.documentView else { return }
                self.needsScroll = false
                scroll.layoutSubtreeIfNeeded()
                document.layoutSubtreeIfNeeded()
                let clip = scroll.contentView
                let start = document.isFlipped ? document.bounds.minY
                    : max(document.bounds.minY, document.bounds.maxY - clip.bounds.height)
                let end = document.isFlipped ? max(document.bounds.minY, document.bounds.maxY - clip.bounds.height)
                    : document.bounds.minY
                let point = NSPoint(x: clip.bounds.minX, y: self.scrollToQuestion ? start : end)
                self.isScrolling = true
                if self.animateScroll && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.18
                        clip.animator().setBoundsOrigin(point)
                    }
                } else { clip.scroll(to: point) }
                scroll.reflectScrolledClipView(clip)
                self.scrolledOrigin = clip.bounds.origin
                self.isScrolling = false
            }
        }
    }
    func makeNSView(context: Context) -> EndView { EndView() }
    func updateNSView(_ view: EndView, context: Context) {
        guard view.scrollState != state else { return }
        let previous = view.scrollState
        view.scrollToQuestion = previous.map { $0.requestID != state.requestID || $0.revealID != state.revealID } ?? state.isWaiting
        view.animateScroll = previous != nil && view.scrollToQuestion
        view.scrollState = state
        view.requestScroll()
    }
}

final class MainPresentation: ObservableObject {
    @Published var showsSessions = false
    @Published var showsConnection = false
    @Published var showsDecisions = false
    @Published var memoryTarget: MemoryTarget?
    @Published var decisionsTab = 0
    @Published var briefDraft = ""
    @Published var showsContext = false
    @Published var showsDetails = false
    @Published var showsPreview = false
    @Published var showsFullPayload = false
    @Published var showsNewProject = false
    @Published var newProjectName = ""
    @Published var renamingProjectID: UUID?
    @Published var editDecision: DecisionEditTarget?
    @Published var confirmsRemoveProject = false
    @Published var confirmsDelete = false
    @Published var deletionTargetID: String?
    @Published var deletionTargetLabel = ""
    @Published var discussionOpen = true
    @Published var height = CGFloat.infinity
    @Published var initializedMode = false
}

struct MainView: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var projects: ProjectStore
    @ObservedObject var connection: OpenAIConnection
    let resize: (Bool) -> Void
    var automaticallyShowConnection = true

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var presentation = MainPresentation()
    @FocusState private var focus: Input?

    private enum Input { case draft, discussion }
    private var compact: Bool { presentation.height < maieCompactHeight }
    private var theme: MaieTheme { MaieTheme(scheme: scheme) }

    /// The project associated with the current view: either the selected project,
    /// or the project whose folder matches the active Claude session.
    private var currentProject: SavedProject? {
        if store.showsProjectDiscussion { return projects.project }
        return store.activeRequest.flatMap { projects.projectMatching(folder: $0.cwd) }
    }

    /// Claude sessions belonging to the currently selected project folder (if any).
    private var currentProjectClaudeSessions: [SavedSession] {
        guard let folder = currentProject?.folder else { return [] }
        return store.sessionsMatching(folder: folder)
    }

    /// Claude sessions whose folder does not match any saved Project yet.
    private var unlinkedClaudeSessions: [SavedSession] {
        store.sessions.filter { session in
            guard let cwd = session.cwd else { return true }
            return projects.projectMatching(folder: cwd) == nil
        }
    }

    private var currentProjectLiveNotice: QuestionNotice? {
        guard let folder = projects.project?.folder else { return nil }
        return store.pendingQuestionsMatching(folder: folder).first
    }

    private var workspaceTitle: String {
        if store.showsProjectDiscussion, let project = projects.project {
            return project.name
        }
        if !store.showsProjectDiscussion, let session = store.activeSession {
            if let matched = currentProject {
                return matched.name
            }
            return store.sessionLabel(session)
        }
        return projects.project?.name ?? "Choose project"
    }

    private var hasActiveWorkspace: Bool {
        projects.project != nil || store.activeRequest != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(theme.line).frame(height: 1)

            if let notice = store.questionNotice, !isViewing(notice),
               !store.showsProjectDiscussion || currentProjectLiveNotice?.id != notice.id {
                globalNoticeBanner(notice)
            }

            if hasActiveWorkspace {
                workspaceBar
                Rectangle().fill(theme.line).frame(height: 1)
            }

            if store.showsProjectDiscussion, projects.project != nil {
                ProjectDiscussionView(
                    store: projects,
                    connection: connection,
                    claudeBusy: !store.busySessionIDs.isEmpty,
                    liveClaudeNotice: currentProjectLiveNotice,
                    onOpenClaudeQuestion: { notice in
                        _ = store.showPendingQuestion(notice)
                    },
                    onRemember: { target in presentation.memoryTarget = target },
                    onEditDecision: { target in
                        presentation.editDecision = target
                    }
                )
            } else if !store.showsProjectDiscussion, let request = store.activeRequest, let session = store.activeSession {
                claudeSubheader(request, session: session)
                if store.reviewingGroupID == request.bridgeID && store.activeGroup.count > 1 {
                    answerReview(request)
                } else {
                    workingContent(request, session: session)
                }
            } else {
                emptyWelcome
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
                }.readingColumn().padding(.vertical, 10).background(Color.orange.opacity(0.08))
            }

            footer
        }
        .foregroundStyle(theme.ink).background(theme.paper).tint(theme.accent)
        .background(heightReader)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: store.questionNotice?.id)
        .task(id: store.questionNotice?.id) {
            guard let notice = store.questionNotice, notice.id == store.activeRequest?.bridgeID else { return }
            do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            if store.questionNotice?.id == notice.id { store.dismissQuestionNotice() }
        }
        .onAppear {
            if !presentation.initializedMode {
                presentation.initializedMode = true
                // Open directly into a live Claude question if one is waiting; otherwise the last active project.
                if store.pendingQuestions.isEmpty && projects.project != nil {
                    store.showsProjectDiscussion = true
                }
            }
            if automaticallyShowConnection && !connection.isConnected {
                presentation.showsConnection = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .maieFocusDiscussion)) { _ in
            guard !store.showsProjectDiscussion else { return }
            presentation.discussionOpen = true; focus = .discussion
        }
        .onReceive(NotificationCenter.default.publisher(for: .maieNewChat)) { _ in
            if store.showsProjectDiscussion && projects.discussion.hasContent {
                projects.newDiscussion()
            }
        }
        .onChange(of: store.showsProjectDiscussion) { _ in store.preview = nil; focus = nil }
        .onChange(of: store.activeRequestID) { _ in focus = nil }
        .onChange(of: focus) { store.editorFocused = $0 != nil }
        .onDisappear { store.editorFocused = false }
        .onChange(of: connection.selectedModel) { _ in store.preview = nil; projects.preview = nil }
        .onChange(of: connection.selectedEffort) { _ in store.preview = nil; projects.preview = nil }
        .onChange(of: connection.authorizationRevision) { _ in store.preview = nil; projects.preview = nil }
        .onChange(of: connection.route) { _ in store.preview = nil; projects.preview = nil }
        .onChange(of: store.preview?.text) { value in
            presentation.showsFullPayload = false
            presentation.showsPreview = value != nil
        }
        .onChange(of: presentation.showsPreview) { value in if !value { store.preview = nil } }
        .popover(isPresented: $presentation.showsPreview, arrowEdge: .trailing) { payloadPreview }
        .sheet(item: $presentation.memoryTarget) { target in
            ProjectMemoryView(store: projects, target: target)
        }
        .sheet(item: $presentation.editDecision) { target in
            ProjectDecisionEditor(target: target, store: projects)
        }
        .sheet(isPresented: $presentation.showsNewProject, onDismiss: { presentation.renamingProjectID = nil }) { newProjectSheet }
        .alert("Remove project?", isPresented: $presentation.confirmsRemoveProject) {
            Button("Remove", role: .destructive) {
                if let id = projects.project?.id { _ = projects.removeProject(id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes \(projects.project?.name ?? "this project") and its decisions, Memory.md, chats and archives. Linked folders and pinned files are kept.")
        }
        .alert("Delete this session?", isPresented: $presentation.confirmsDelete) {
            Button("Delete session", role: .destructive) {
                if let target = presentation.deletionTargetID { store.deleteSession(target) }
                presentation.deletionTargetID = nil
            }
            Button("Keep session", role: .cancel) { presentation.deletionTargetID = nil }
        } message: {
            Text("Deletes \(presentation.deletionTargetLabel)’s Maie history and drafts, and cancels its pending questions. Claude’s history is kept.")
        }
    }

    private func isViewing(_ notice: QuestionNotice) -> Bool {
        !store.showsProjectDiscussion && store.activeRequest?.bridgeID == notice.id
    }

    private var heightReader: some View {
        GeometryReader { proxy in
            Color.clear.onAppear { presentation.height = proxy.size.height }
                .onChange(of: proxy.size.height) { presentation.height = $0 }
        }
    }

    // MARK: - Unified Chrome

    private var header: some View {
        HStack(spacing: 9) {
            Color.clear.frame(width: 64, height: 26).accessibilityHidden(true)
            MaieMark().stroke(theme.accent, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .frame(width: 20, height: 25).accessibilityHidden(true)
            Text("maie").font(.system(size: 23, design: .serif)).tracking(-0.8)
            WindowDragRegion().frame(maxWidth: .infinity).frame(height: 36)
                .help("Drag window")
            if !store.pendingQuestions.isEmpty {
                liveQuestionsPill
            }
            Button { presentation.showsConnection.toggle() } label: {
                let icon: String = {
                    if connection.needsReauth { return "person.crop.circle.badge.exclamationmark" }
                    if connection.verified { return "person.crop.circle.badge.checkmark" }
                    return "person.crop.circle"
                }()
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundStyle(connection.needsReauth ? .orange : theme.ink)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help(connection.needsReauth ? "Sign in again" : "Connection")
            .accessibilityLabel("Connection")
            .popover(isPresented: $presentation.showsConnection, arrowEdge: .bottom) {
                ConnectionView(connection: connection)
                    .disabled(!store.busySessionIDs.isEmpty || projects.isThinking)
            }
        }
        .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 8)
    }

    @ViewBuilder
    private var liveQuestionsPill: some View {
        let pending = store.pendingQuestions
        if pending.count == 1, let only = pending.first {
            Button {
                if let cwd = store.sessions.first(where: { $0.id == only.sessionID })?.cwd,
                   let matched = projects.projectMatching(folder: cwd) {
                    projects.select(matched.id)
                }
                _ = store.showPendingQuestion(only)
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(theme.accent).frame(width: 6, height: 6)
                    Text("Claude asking").font(.system(size: MaieType.small, weight: .medium)).fixedSize()
                }
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(theme.accent.opacity(0.14), in: Capsule())
                .foregroundStyle(theme.accent)
            }.buttonStyle(.plain)
        } else {
            Menu {
                ForEach(pending) { target in
                    Button("\(target.title) (\(target.count))") {
                        if let cwd = store.sessions.first(where: { $0.id == target.sessionID })?.cwd,
                           let matched = projects.projectMatching(folder: cwd) {
                            projects.select(matched.id)
                        }
                        _ = store.showPendingQuestion(target)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Circle().fill(theme.accent).frame(width: 6, height: 6)
                    Text("\(pending.count) waiting").font(.system(size: MaieType.small, weight: .medium))
                }
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(theme.accent.opacity(0.14), in: Capsule())
                .foregroundStyle(theme.accent)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private func globalNoticeBanner(_ notice: QuestionNotice) -> some View {
        HStack(spacing: 8) {
            Circle().fill(theme.accent).frame(width: 5, height: 5)
            Text(notice.count == 1 ? "New Claude question" : "\(notice.count) new Claude questions").fontWeight(.medium)
            Text(notice.title).foregroundStyle(theme.muted).lineLimit(1)
            Spacer(minLength: 4)
            Button("Answer") { store.showNewQuestions() }.foregroundStyle(theme.accent)
            Button { store.dismissQuestionNotice() } label: { Image(systemName: "xmark") }
                .help("Dismiss")
        }
        .font(.system(size: MaieType.small)).buttonStyle(.plain)
        .readingColumn().padding(.vertical, 9).background(theme.accent.opacity(0.08))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var workspaceBar: some View {
        HStack(spacing: 10) {
            unifiedProjectMenu
            Spacer(minLength: 6)

            // Show Chat | Claude toggle only when this workspace actually has Claude sessions (or we're in a Claude session).
            if let project = currentProject, !currentProjectClaudeSessions.isEmpty {
                let waitingHere = !store.pendingQuestionsMatching(folder: project.folder ?? "").isEmpty
                HStack(spacing: 2) {
                    subModeButton("Chat", active: store.showsProjectDiscussion, dot: false) {
                        projects.select(project.id)
                        store.showsProjectDiscussion = true
                    }
                    subModeButton("Claude", active: !store.showsProjectDiscussion, dot: waitingHere) {
                        if let live = store.pendingQuestionsMatching(folder: project.folder ?? "").first {
                            _ = store.showPendingQuestion(live)
                        } else if let latest = currentProjectClaudeSessions.last {
                            store.showsProjectDiscussion = false
                            store.selectSession(latest.id)
                        }
                    }
                }
                .padding(2)
                .background(theme.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            } else if !store.showsProjectDiscussion, let cwd = store.activeRequest?.cwd {
                // Claude-only folder: one click promotes it to a Project so the user can chat or save decisions.
                Button("Open Chat") {
                    projects.open(URL(fileURLWithPath: cwd))
                    store.showsProjectDiscussion = true
                }
                .buttonStyle(.plain).font(.system(size: MaieType.small)).foregroundStyle(theme.accent)
            }

            if let project = currentProject {
                Button("Memory") {
                    projects.select(project.id)
                    projects.error = ""
                    presentation.memoryTarget = MemoryTarget(project: project)
                }.buttonStyle(.plain).font(.system(size: MaieType.small, weight: .medium)).foregroundStyle(theme.accent)
                    .disabled(projects.isThinking)
                // Memory replaces the brief and decisions; the editor stays only for projects that still have them.
                if !project.brief.isEmpty || !project.pinnedFiles.isEmpty || !project.decisions.isEmpty {
                    Button {
                        projects.select(project.id)
                        presentation.briefDraft = project.brief
                        presentation.showsDecisions.toggle()
                    } label: {
                        let included = projects.includedDecisions(for: project).count
                        let total = project.decisions.count
                        let hasBrief = !project.brief.isEmpty || !project.pinnedFiles.isEmpty
                        Image(systemName: "doc.text")
                            .accessibilityLabel("Brief and decisions")
                            .help("Brief and decisions (\(included) included)")
                            .foregroundStyle((total > 0 || hasBrief) ? theme.ink : theme.muted)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $presentation.showsDecisions, arrowEdge: .bottom) {
                        decisionsPopover(project)
                    }
                }
            }

            if store.showsProjectDiscussion && projects.discussion.hasContent {
                Button("New chat") { projects.newDiscussion() }
                    .disabled(projects.isThinking || projects.discussion.messages.isEmpty)
                    .buttonStyle(.plain).font(.system(size: MaieType.small)).foregroundStyle(theme.muted)
                    .help("Archive this chat (⌘N)")
            } else if !store.showsProjectDiscussion {
                Button { presentation.showsSessions.toggle() } label: {
                    HStack(spacing: 3) {
                        Text("Sessions")
                        Image(systemName: "chevron.down").font(.system(size: MaieType.caption))
                    }.font(.system(size: MaieType.small)).foregroundStyle(theme.muted)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $presentation.showsSessions) { sessionsPopover }
            }
        }
        .readingColumn().padding(.vertical, 9)
    }

    private func subModeButton(_ title: String, active: Bool, dot: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: MaieType.small, weight: active ? .semibold : .regular))
                if dot { Circle().fill(theme.accent).frame(width: 5, height: 5) }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(active ? theme.paper : .clear, in: RoundedRectangle(cornerRadius: 5))
            .foregroundStyle(active ? theme.ink : theme.muted)
        }.buttonStyle(.plain)
    }

    private var unifiedProjectMenu: some View {
        Menu {
            if !projects.projects.isEmpty {
                Section("Projects") {
                    ForEach(projects.projects) { project in
                        let waiting = project.folder.map { !store.pendingQuestionsMatching(folder: $0).isEmpty } ?? false
                        let isSelected = currentProject?.id == project.id && (store.showsProjectDiscussion || project.folder != nil)
                        Button {
                            projects.select(project.id)
                            store.showsProjectDiscussion = true
                        } label: {
                            let suffix = waiting ? " · Claude asking" : ""
                            if isSelected {
                                Label(project.name + suffix, systemImage: "checkmark")
                            } else {
                                Text(project.name + suffix)
                            }
                        }
                    }
                }
            }

            if !unlinkedClaudeSessions.isEmpty {
                Section("Claude Sessions") {
                    ForEach(unlinkedClaudeSessions) { session in
                        let waiting = store.pendingQuestions.contains { $0.sessionID == session.id }
                        Button {
                            store.showsProjectDiscussion = false
                            store.selectSession(session.id)
                        } label: {
                            let label = store.sessionLabel(session) + (waiting ? " · waiting" : "")
                            if !store.showsProjectDiscussion && store.activeSessionID == session.id {
                                Label(label, systemImage: "checkmark")
                            } else {
                                Text(label)
                            }
                        }
                    }
                }
            }

            Divider()
            Button("New Project…") {
                presentation.newProjectName = ""
                presentation.showsNewProject = true
            }
            Button("Add Folder…", action: chooseFolderToAdd)
            if let project = projects.project, store.showsProjectDiscussion {
                Button("Rename Project…") {
                    presentation.newProjectName = project.name
                    presentation.renamingProjectID = project.id
                    presentation.showsNewProject = true
                }
                Button(project.folder == nil ? "Link Local Folder…" : "Change Linked Folder…") {
                    chooseFolderToLink(to: project.id)
                }
            }
            if store.showsProjectDiscussion && projects.project != nil {
                Divider()
                Button("Remove Project…", role: .destructive) { presentation.confirmsRemoveProject = true }
            }
        } label: {
            Text(workspaceTitle).font(.system(size: MaieType.text, weight: .semibold)).lineLimit(1)
        }
        .menuStyle(.borderlessButton).frame(maxWidth: 180, alignment: .leading)
        .help(currentProject?.folder ?? workspaceTitle)
    }

    private var emptyWelcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Text("Room to think.").font(.system(size: 28, design: .serif))
            Text("Create a project for notes and decisions, or open a local folder to pair with Claude Code.")
                .font(.system(size: MaieType.body)).foregroundStyle(theme.muted)
            HStack(spacing: 10) {
                Button("New Project…") {
                    presentation.newProjectName = ""
                    presentation.showsNewProject = true
                }.buttonStyle(.borderedProminent)
                Button("Add Folder…", action: chooseFolderToAdd).buttonStyle(.bordered)
            }
            Spacer()
        }.readingColumn()
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text(connection.isConnected ? connection.billing : "Not connected")
            if connection.isConnected, let url = connection.usageURL {
                Text("·")
                Link("Manage usage", destination: url)
            }
        }
        .font(.system(size: MaieType.caption)).foregroundStyle(theme.muted)
        .padding(.top, compact ? 5 : 10).padding(.bottom, compact ? 7 : 10)
    }

    // MARK: - Project Sheets & Popovers

    private var newProjectSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            let renaming = presentation.renamingProjectID != nil
            Text(renaming ? "Rename Project" : "New Project").font(.system(size: 20, design: .serif))
            Text(renaming ? "The linked folder, memory and chats stay the same." :
                 "Give your project a name. You can link a local folder later if you want.")
                .font(.system(size: MaieType.text)).foregroundStyle(.secondary)
            TextField("Project name (e.g. PAES)", text: $presentation.newProjectName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { createNamedProject() }
            HStack {
                Spacer()
                Button("Cancel") { presentation.showsNewProject = false }.keyboardShortcut(.cancelAction)
                Button(renaming ? "Rename" : "Create") { createNamedProject() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(presentation.newProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20).frame(width: 340)
    }

    private func createNamedProject() {
        if let id = presentation.renamingProjectID {
            if projects.renameProject(id, to: presentation.newProjectName) { presentation.showsNewProject = false }
            return
        }
        if projects.createProject(named: presentation.newProjectName) {
            presentation.newProjectName = ""
            presentation.showsNewProject = false
            store.showsProjectDiscussion = true
        }
    }

    private func chooseFolderToAdd() {
        let panel = NSOpenPanel()
        panel.title = "Add Project Folder"
        panel.prompt = "Add"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url {
                projects.open(url)
                store.showsProjectDiscussion = true
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: finish) }
        else { panel.begin(completionHandler: finish) }
    }

    private func chooseFolderToLink(to projectID: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Link Local Folder"
        panel.prompt = "Link"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url {
                _ = projects.linkFolder(url, to: projectID)
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: finish) }
        else { panel.begin(completionHandler: finish) }
    }

    private func decisionsPopover(_ project: SavedProject) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Section", selection: $presentation.decisionsTab) {
                Text("Decisions").tag(0)
                Text("Brief & Docs").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if presentation.decisionsTab == 0 {
                HStack {
                    Text("Decisions").font(.system(size: 18, design: .serif))
                    Spacer()
                    Button("+ New") {
                        projects.error = ""
                        presentation.showsDecisions = false
                        presentation.editDecision = DecisionEditTarget(project: project, existingID: nil, title: "", text: "")
                    }.disabled(projects.isThinking)
                }
                if project.decisions.isEmpty {
                    Text("Save key decisions and why you made them so Maie remembers them across chats.")
                        .font(.system(size: MaieType.text)).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(project.decisions) { decision in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Toggle(isOn: Binding(
                                            get: { projects.isDecisionIncluded(decision.id) },
                                            set: { projects.setDecisionIncluded(decision.id, included: $0) }
                                        )) {
                                            Text(decision.displayTitle).font(.system(size: MaieType.text, weight: .medium)).lineLimit(1)
                                        }.toggleStyle(.switch).controlSize(.small).disabled(projects.isThinking)
                                        Spacer()
                                        Button("Edit") {
                                            projects.error = ""
                                            presentation.showsDecisions = false
                                            presentation.editDecision = DecisionEditTarget(project: project, existingID: decision.id,
                                                title: decision.title, text: decision.text)
                                        }.buttonStyle(.plain).font(.system(size: MaieType.caption)).foregroundStyle(.secondary)
                                    }
                                    Text(decision.text).font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                                        .lineLimit(3).textSelection(.enabled)
                                }
                                if decision.id != project.decisions.last?.id { Divider() }
                            }
                        }
                    }.frame(maxHeight: 220)
                }
            } else {
                Text("Architecture Brief").font(.system(size: 18, design: .serif))
                Text("Paste architecture principles or roadmap notes. Kept locally and shared when active.")
                    .font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                TextEditor(text: $presentation.briefDraft)
                    .font(.system(size: MaieType.text)).frame(height: 130)
                    .border(.secondary.opacity(0.25))
                HStack {
                    Spacer()
                    Button("Save Brief") {
                        _ = projects.saveBrief(presentation.briefDraft, for: project.id)
                    }.buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(projects.isThinking || presentation.briefDraft.trimmingCharacters(in: .whitespacesAndNewlines) == project.brief)
                }
                Divider()
                HStack {
                    Text("Pinned .md docs (\(project.pinnedFiles.count)/\(ProjectStore.maxPinnedFiles))")
                        .font(.system(size: MaieType.small, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button("+ Pin file…") { chooseFileToPin(to: project.id) }
                        .controlSize(.small)
                        .disabled(projects.isThinking || project.pinnedFiles.count >= ProjectStore.maxPinnedFiles)
                }
                if !project.pinnedFiles.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(project.pinnedFiles, id: \.self) { path in
                            HStack(spacing: 6) {
                                Image(systemName: "doc.text").font(.system(size: MaieType.caption)).foregroundStyle(.secondary)
                                Text(URL(fileURLWithPath: path).lastPathComponent)
                                    .font(.system(size: MaieType.small)).lineLimit(1).truncationMode(.middle)
                                    .help(path)
                                Spacer()
                                Button {
                                    _ = projects.unpinFile(path, for: project.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }.font(.system(size: MaieType.text)).padding(18).frame(width: 360)
    }

    private func chooseFileToPin(to projectID: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Pin Markdown or Text Document"
        panel.prompt = "Pin"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url {
                _ = projects.pinFile(url, for: projectID)
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: finish) }
        else { panel.begin(completionHandler: finish) }
    }

    // MARK: - Claude Question Card

    private func claudeSubheader(_ request: SavedRequest, session: SavedSession) -> some View {
        HStack(spacing: 8) {
            if let index = request.questionIndex, let count = request.questionCount {
                Menu {
                    ForEach(store.activeGroup) { item in
                        Button {
                            store.selectRequest(item.id)
                        } label: {
                            let name = "Q\((item.questionIndex ?? 0) + 1)  \(String(item.question.prefix(80)))"
                            if item.hasAnswer { Label(name, systemImage: "checkmark") }
                            else { Text(name) }
                        }
                    }
                } label: {
                    Text("Q\(index + 1) / \(count)").font(.system(size: MaieType.small, weight: .semibold))
                }.menuStyle(.borderlessButton).fixedSize().help("Jump to a question")
            }
            Text(statusText(request.status)).font(.system(size: MaieType.small)).foregroundStyle(theme.muted)
            Text("·").foregroundStyle(theme.muted)
            Button("Details") { presentation.showsDetails.toggle() }
                .font(.system(size: MaieType.small)).buttonStyle(.plain).foregroundStyle(theme.muted)
                .popover(isPresented: $presentation.showsDetails) { requestDetails(request, session: session) }
            Spacer()
            if request.status == .waiting {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let remaining = max(0, Int(request.expiresAt.timeIntervalSince(timeline.date)))
                    Text("\(remaining / 60):\(String(format: "%02d", remaining % 60)) left")
                        .font(.system(size: MaieType.caption).monospacedDigit()).foregroundStyle(theme.muted)
                }
            }
        }.readingColumn().padding(.top, 10).padding(.bottom, 6)
    }

    private func requestDetails(_ request: SavedRequest, session: SavedSession) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Details").font(.system(size: 19, design: .serif))
                Text("Folder").font(.system(size: MaieType.small, weight: .medium))
                Text(request.cwd).textSelection(.enabled)
                Text("Session ID").font(.system(size: MaieType.small, weight: .medium))
                Text(session.id).textSelection(.enabled)
                Text("Request ID").font(.system(size: MaieType.small, weight: .medium))
                Text(request.toolUseID).textSelection(.enabled)
                Text("Received \(request.created.formatted())")
                Text("Deadline \(request.expiresAt.formatted())")
            }.font(.system(size: MaieType.text)).padding(20)
        }.frame(width: 340, height: 320)
    }

    private func workingContent(_ request: SavedRequest, session: SavedSession) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(request.question).font(.system(size: 22, design: .serif)).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(request.allowsMultiple ? "Choose one or more, or write your own answer." : "Choose an option or write your own answer.")
                            .font(.system(size: MaieType.small)).foregroundStyle(theme.muted)
                        ForEach(request.options) { option in
                            Button { store.choose(option) } label: {
                                let selected = request.selectedOptions?.contains(option.title) == true
                                HStack(alignment: .top, spacing: 9) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: MaieType.body)).foregroundStyle(selected ? theme.accent : theme.muted)
                                        .padding(.top, 1)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(option.title).font(.system(size: MaieType.text, weight: .medium))
                                        Text(option.detail).font(.system(size: MaieType.small)).foregroundStyle(theme.muted)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(10)
                                .background(selected ? theme.accent.opacity(0.08) : theme.surface, in: RoundedRectangle(cornerRadius: 11))
                                .overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? theme.accent.opacity(0.35) : theme.line, lineWidth: 1))
                            }.buttonStyle(.plain).disabled(request.status == .sending || request.status == .submitted)
                                .help("Use this option as an editable draft")
                        }
                    }
                    contextControls(session)
                    if presentation.discussionOpen { discussion(session, request: request) }
                    if let proposal = request.proposal {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Proposed answer").font(.system(size: MaieType.small, weight: .medium)).foregroundStyle(theme.accent)
                            Text(proposal).font(.system(size: MaieType.body)).textSelection(.enabled)
                            HStack(spacing: 10) {
                                Button("Use in draft") { store.acceptProposal() }
                                    .buttonStyle(.borderedProminent).controlSize(.small)
                                    .disabled(request.status == .submitted || request.status == .sending)
                                Button("Dismiss") { store.discardProposal() }
                                    .buttonStyle(.plain).foregroundStyle(theme.muted)
                            }.font(.system(size: MaieType.small))
                        }
                        .padding(12)
                        .background(theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.accent.opacity(0.22), lineWidth: 1))
                        .id("proposal-\(request.id)")
                    }
                    ConversationEnd(state: ConversationScrollState(requestID: request.id,
                        messageCount: store.discussionMessages(for: request).count,
                        streamingLength: store.discussionStream?.count ?? 0,
                        proposal: request.proposal,
                        isThinking: store.isThinking(request.id),
                        isExpanded: presentation.discussionOpen, isWaiting: request.status == .waiting,
                        revealID: store.questionRevealID))
                        .frame(height: 1).accessibilityHidden(true)
                }.readingColumn().padding(.bottom, 16)
            }
            if presentation.discussionOpen { composer(request, session: session) }
            draftEditor(request, session: session)
            HStack(spacing: 10) {
                Button {
                    presentation.discussionOpen.toggle(); resize(presentation.discussionOpen)
                } label: {
                    Label(presentation.discussionOpen ? "Collapse" : "Discuss ⌘J", systemImage: "bubble.left")
                        .font(.system(size: MaieType.text)).foregroundStyle(theme.muted)
                }.buttonStyle(.plain)
                Spacer()
                if store.activeGroup.count > 1 {
                    Button("Previous") { store.moveQuestion(-1) }
                        .buttonStyle(.plain).font(.system(size: MaieType.text)).foregroundStyle(theme.muted)
                        .disabled(request.questionIndex == 0)
                    let last = request.questionIndex == store.activeGroup.count - 1
                    primaryAction(last ? "Review answers" : "Next", enabled: !last || store.canReviewAnswers) {
                        if last { store.beginAnswerReview() } else { store.moveQuestion(1) }
                    }
                } else {
                    primaryAction("Send to Claude", enabled: store.canSubmit) { store.submit() }
                        .help("Send this draft to Claude")
                }
                // No Return/default shortcut can submit the final answer.
            }.readingColumn().padding(.top, compact ? 8 : 12)
        }
    }

    private func primaryAction(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: MaieType.text, weight: .medium)).foregroundStyle(enabled ? theme.paper : theme.muted)
                .padding(.horizontal, 14).padding(.vertical, compact ? 8 : 10)
                .background(enabled ? theme.accent : theme.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).disabled(!enabled)
    }

    private func answerReview(_ request: SavedRequest) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Your answers").font(.system(size: 22, design: .serif))
                    Text("Review all answers before sending them together.")
                        .font(.system(size: MaieType.text)).foregroundStyle(theme.muted)
                    ForEach(store.activeGroup) { saved in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top) {
                                Text(saved.question).font(.system(size: MaieType.body, weight: .medium))
                                Spacer()
                                Button("Edit") { store.selectRequest(saved.id) }
                                    .font(.system(size: MaieType.small)).buttonStyle(.plain).foregroundStyle(theme.accent)
                            }
                            Text(saved.draft).font(.system(size: MaieType.body)).lineSpacing(3).textSelection(.enabled)
                            Rectangle().fill(theme.line).frame(height: 1).padding(.top, 8)
                        }
                    }
                }.readingColumn().padding(.vertical, 20)
            }
            HStack {
                Button("Back") { store.endAnswerReview() }.buttonStyle(.plain)
                Spacer()
                primaryAction("Send to Claude", enabled: store.canSubmit) { store.submit() }
            }.font(.system(size: MaieType.text)).readingColumn().padding(.top, 12)
        }
    }

    private func contextControls(_ session: SavedSession) -> some View {
        let matchingDecisions = store.matchingProjectDecisions(for: session)
        let hasBrief = !store.matchingProjectBrief(for: session).isEmpty
        let hasMemory = store.hasProjectMemory(session)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Include Claude history", isOn: Binding(get: { session.contextEnabled }, set: store.enableContext))
                    .toggleStyle(.switch).controlSize(.small).font(.system(size: MaieType.small))
                    .help("Add a limited excerpt from this Claude session")
                Spacer()
                Button("View") { presentation.showsContext = true }.font(.system(size: MaieType.caption)).buttonStyle(.plain).foregroundStyle(theme.muted)
                    .popover(isPresented: $presentation.showsContext) { contextPopover }
            }
            if hasBrief || hasMemory || !matchingDecisions.isEmpty {
                let parts = [
                    hasMemory ? "Memory" : nil,
                    hasBrief ? "Brief" : nil,
                    matchingDecisions.isEmpty ? nil : "\(matchingDecisions.count) decision\(matchingDecisions.count == 1 ? "" : "s")"
                ].compactMap { $0 }.joined(separator: " · ")
                Toggle("Include project context (\(parts))",
                       isOn: Binding(get: { session.includesProjectDecisions }, set: store.enableProjectDecisions))
                    .toggleStyle(.switch).controlSize(.small).font(.system(size: MaieType.small))
                    .help("Include this project's memory, architecture brief and saved decisions when asking Maie")
            }
        }
    }

    private var contextPopover: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Claude history").font(.system(size: 19, design: .serif))
                Text("A limited excerpt from this session. Project files are not included.")
                if let context = store.activeRequest?.context, store.activeSession?.contextEnabled == true {
                    Text(context.source).font(.system(size: MaieType.caption)).textSelection(.enabled)
                    Text("Captured \(context.captured.formatted())").font(.system(size: MaieType.caption))
                    if let modified = context.modified { Text("Modified \(modified.formatted())").font(.system(size: MaieType.caption)) }
                    Text(context.note)
                    Text(context.text.isEmpty ? "No extra context included." : context.text).textSelection(.enabled)
                    Button("Refresh") { store.refreshContext() }
                } else { Text("Claude history is off.") }
            }.font(.system(size: MaieType.text)).padding(20)
        }.frame(width: 360, height: 400)
    }

    private func discussion(_ session: SavedSession, request: SavedRequest) -> some View {
        let messages = store.discussionMessages(for: request)
        return VStack(alignment: .leading, spacing: 14) {
            Rectangle().fill(theme.line).frame(height: 1)
            if messages.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(request.groupID == nil ? "Ask Maie about these options" : "Discuss all questions together").font(.system(size: 14, design: .serif))
                    HStack(spacing: 10) {
                        Button(request.groupID == nil ? "Evaluate options" : "Evaluate all questions") {
                            let starter = request.groupID == nil ? SessionStore.evaluateStarter : SessionStore.evaluateSetStarter
                            store.requestModel(.discuss, starter: starter)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                    }
                }
            }
            ForEach(messages) { message in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        if message.role == "user" {
                            Text("You")
                        } else if message.isSecondOpinion == true || message.kind == "second-opinion" {
                            Text(message.modelLabel.map { "second opinion · \($0)" } ?? "second opinion")
                        } else {
                            Text(message.modelLabel.map { "maie · \($0)" } ?? "maie")
                        }
                        if message.requestID != store.activeRequestID,
                           let index = session.discussionMessages.firstIndex(where: { $0.id == message.id }),
                           index == 0 || session.discussionMessages[index - 1].requestID != message.requestID {
                            Text(request.groupID == nil ? "· earlier question" : "· shared discussion")
                        }
                        Spacer()
                        if let project = currentProject {
                            let suggestion = ProjectMemory.candidate(message.text)
                            QuietAction(always: suggestion != nil) {
                                Button(suggestion == nil ? "Remember…" : "Review memory suggestion…") {
                                    projects.select(project.id)
                                    projects.error = ""
                                    let source = "Claude discussion · \(message.role) · \(message.created.ISO8601Format()) · \(message.id.uuidString.prefix(8))"
                                    presentation.memoryTarget = MemoryTarget(project: project, excerpt: source + "\n" + (suggestion ?? message.text))
                                }.buttonStyle(.plain).foregroundStyle(theme.muted).disabled(projects.isThinking)
                            }
                        }
                        if message.role != "user" {
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(message.text, forType: .string)
                            } label: {
                                Image(systemName: "doc.on.doc").font(.system(size: MaieType.caption))
                            }.buttonStyle(.plain).foregroundStyle(theme.muted).help("Copy reply")
                        }
                    }.font(.system(size: MaieType.caption, weight: .medium)).foregroundStyle(message.role == "user" ? theme.muted : theme.accent)
                    if message.role == "user" {
                        Text(message.text).font(.system(size: MaieType.body)).lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    } else {
                        MarkdownView(source: message.text)
                    }
                    if let sources = message.memorySources { MemorySources(text: sources) }
                    if message.id == messages.last?.id &&
                        message.role == "assistant" &&
                        message.isSecondOpinion != true &&
                        message.kind != "second-opinion" &&
                        !store.busySessionIDs.contains(session.id) &&
                        !connection.busy {
                        let recommended = message.suggestSecondOpinion == true || store.currentRouting.suggestSecondOpinion
                        let challengerName = connection.modelName(for: connection.modelID(for: .challenger))
                        Button { store.requestSecondOpinion() } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.triangle.branch").font(.system(size: MaieType.caption))
                                Text(recommended ? "Second opinion recommended" : "Second opinion")
                                    .font(.system(size: MaieType.small, weight: recommended ? .medium : .regular))
                            }
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(recommended ? theme.accent.opacity(0.14) : theme.surface, in: Capsule())
                            .overlay(Capsule().stroke(recommended ? theme.accent.opacity(0.35) : theme.line, lineWidth: 1))
                            .foregroundStyle(recommended ? theme.accent : theme.muted)
                        }
                        .buttonStyle(.plain)
                        .help("Ask \(challengerName) · \(connection.usageLabel(for: connection.modelID(for: .challenger)))")
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(message.role == "user" ? 12 : 0)
                .background(message.role == "user" ? theme.surface : .clear, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
                .modifier(RevealsQuietActionsOnHover())
                .id(message.id)
            }
            if store.busySessionIDs.contains(session.id) {
                VStack(alignment: .leading, spacing: 8) {
                    if let streaming = store.discussionStream, !streaming.isEmpty {
                        Text("maie").font(.system(size: MaieType.caption, weight: .medium)).foregroundStyle(theme.accent)
                        MarkdownView(source: streaming)
                    }
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(store.activeGroup.contains { store.isThinking($0.id) }
                             ? (store.discussionStream?.isEmpty == false ? "Replying…" : "Thinking…")
                             : "Replying to another question…").font(.system(size: MaieType.small)).foregroundStyle(theme.muted)
                        Button("Stop") { store.stopResponse() }
                            .font(.system(size: MaieType.small)).buttonStyle(.plain).foregroundStyle(theme.accent)
                    }
                }
            }
        }
    }

    private func composer(_ request: SavedRequest, session: SavedSession) -> some View {
        let canSend = !request.composer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !store.busySessionIDs.contains(session.id)
        return VStack(alignment: .leading, spacing: compact ? 4 : 7) {
            HStack {
                ModelPicker(
                    connection: connection,
                    routing: store.currentRouting,
                    roleOverride: store.roleOverride,
                    onSelectRole: { store.overrideRole($0) }
                ).disabled(!store.busySessionIDs.isEmpty)
                Spacer()
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask Maie…", text: Binding(get: { store.activeRequest?.composer ?? "" }, set: store.setComposer), axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: MaieType.body)).lineLimit(compact ? 1...2 : 1...3).focused($focus, equals: .discussion)
                    .accessibilityLabel("Ask Maie")
                    .onSubmit { store.requestModel(.discuss) }
                Button { store.requestModel(.discuss) } label: {
                    Image(systemName: "arrow.up").font(.system(size: MaieType.text, weight: .semibold))
                        .foregroundStyle(canSend ? theme.paper : theme.muted)
                        .frame(width: 26, height: 26)
                        .background(canSend ? theme.accent : theme.ink.opacity(0.08), in: Circle())
                }.buttonStyle(.plain)
                    .disabled(!canSend)
                    .help("Send").accessibilityLabel("Send")
            }.padding(compact ? 8 : 10).background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 1))
        }
        .readingColumn().padding(.top, compact ? 6 : 9).padding(.bottom, compact ? 8 : 10)
        .background(theme.paper)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    /// An empty, unfocused answer takes one line so the discussion keeps the room.
    private func draftExpanded(_ request: SavedRequest) -> Bool {
        focus == .draft || !request.draft.isEmpty
    }

    private func draftEditor(_ request: SavedRequest, session: SavedSession) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8) {
            HStack {
                Text("Your answer").font(.system(size: MaieType.small, weight: .medium))
                if request.canRestoreDraft && request.status != .submitted && request.status != .sending {
                    Button("Restore text") { store.restoreRetainedDraft() }
                        .foregroundStyle(theme.accent)
                }
                Spacer()
                Button("Suggest answer") { store.requestModel(.suggest) }
                    .foregroundStyle(theme.accent)
                    .disabled((request.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.discussionMessages(for: request).isEmpty) || connection.busy || store.busySessionIDs.contains(session.id))
            }.font(.system(size: MaieType.caption)).buttonStyle(.plain)
            TextEditor(text: Binding(get: { store.activeRequest?.draft ?? "" }, set: store.setDraft))
                .font(.system(size: MaieType.body)).lineSpacing(3).scrollContentBackground(.hidden).focused($focus, equals: .draft)
                .accessibilityLabel("Editable draft final answer to Claude")
                .scrollIndicators(draftExpanded(request) ? .automatic : .never)
                .padding(compact ? 5 : 7).frame(height: draftExpanded(request) ? (compact ? 48 : 84) : 34)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 1))
                .disabled(request.status == .submitted || request.status == .sending)
            if request.status == .inactive || request.status == .cancelled {
                Text("Draft saved · this question is no longer active")
                    .font(.system(size: MaieType.caption)).foregroundStyle(theme.muted)
            } else if request.draft.utf8.count > 8_192 {
                Text("Draft is too long to send (8 KiB limit).").font(.system(size: MaieType.caption)).foregroundStyle(.orange)
            }
        }
        .readingColumn().padding(.top, compact ? 8 : 10).padding(.bottom, compact ? 6 : 9)
        .background(theme.accent.opacity(0.025))
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private var sessionsPopover: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Claude Sessions").font(.system(size: 18, design: .serif))
                ForEach(store.sessions) { session in
                    VStack(alignment: .leading, spacing: 7) {
                        Button { store.selectSession(session.id); presentation.showsSessions = false } label: {
                            HStack(alignment: .top) {
                                Text(store.sessionLabel(session)).frame(maxWidth: .infinity, alignment: .leading)
                                if session.id == store.activeSessionID {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.accent)
                                }
                            }
                        }
                        .buttonStyle(.plain).font(.system(size: MaieType.text, weight: .medium))
                        ForEach(session.requests) { request in
                            Button {
                                store.selectSession(session.id); store.selectRequest(request.id); presentation.showsSessions = false
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(request.questionCount.map { "Question \((request.questionIndex ?? 0) + 1) of \($0) · \(request.question)" } ?? request.question).lineLimit(2)
                                    Text("\(request.created.formatted(date: .abbreviated, time: .shortened)) · \(statusText(request.status))").foregroundStyle(.secondary)
                                }.font(.system(size: MaieType.small)).padding(6)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(session.id == store.activeSessionID ? theme.accent.opacity(0.12) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(session.id == store.activeSessionID ? theme.accent.opacity(0.4) : .clear))
                }
                Divider()
                Button("Cancel current question") { store.cancel(); presentation.showsSessions = false }
                    .disabled(store.activeRequest?.status != .waiting)
                Button("Delete this session…", role: .destructive) {
                    guard let session = store.activeSession else { return }
                    presentation.deletionTargetID = session.id
                    presentation.deletionTargetLabel = store.sessionLabel(session)
                    presentation.showsSessions = false; presentation.confirmsDelete = true
                }
                .disabled(store.activeSession == nil)
            }.padding(18)
        }.frame(width: 350, height: 430)
    }

    private var payloadPreview: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let preview = store.preview {
                Text(preview.secondOpinion ? "Second opinion" : preview.action.title).font(.system(size: 20, design: .serif))
                Text("\(preview.modelLabel)\(preview.role == .challenger ? " (Challenger)" : "") · \(preview.billing)")
                    .font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                Text("\(preview.effort.label) · \(connection.usageLabel(for: preview.model))")
                    .font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                if store.previewNeedsConfirmation {
                    Text("Follow-ups send directly while the approved context stays the same.")
                        .font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                }
                if preview.action != .discuss {
                    Text("Accept a proposal with Use in draft.").font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if preview.action == .discuss {
                            Text("Your question").font(.system(size: MaieType.small, weight: .medium))
                            Text(preview.composer).font(.system(size: MaieType.body)).textSelection(.enabled)
                        } else {
                            Text("Suggest an answer from your discussion and draft.")
                                .font(.system(size: MaieType.body))
                            if !preview.draft.isEmpty {
                                Text("Your draft").font(.system(size: MaieType.small, weight: .medium))
                                Text(preview.draft).font(.system(size: MaieType.body)).textSelection(.enabled)
                            }
                        }
                        Text("Includes this question, draft, recent discussion and prior answers. \(preview.contextDescription)")
                            .font(.system(size: MaieType.small)).foregroundStyle(.secondary)
                        if !preview.memoryContext.isEmpty { MemorySources(text: preview.memoryContext) }
                        DisclosureGroup("Full text sent to \(preview.providerName)", isExpanded: $presentation.showsFullPayload) {
                            Text(preview.text).font(.system(size: MaieType.small)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                        }.font(.system(size: MaieType.small))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Button("Back") { store.preview = nil; presentation.showsPreview = false }
                    Spacer()
                    Button(preview.action.confirmation) { store.sendPreview(); presentation.showsPreview = false }
                        .help("Uses the displayed connection. Nothing is sent to Claude.")
                        .buttonStyle(.borderedProminent).disabled(connection.busy)
                }
            }
        }.padding(18).frame(width: 380, height: 400)
    }

    private func statusText(_ status: RequestStatus) -> String {
        switch status {
        case .waiting: return "Waiting for you"
        case .sending: return "Sending to Claude…"
        case .submitted: return "Sent to Claude"
        case .cancelled: return "Cancelled"
        case .inactive: return "Inactive"
        }
    }
}

struct MaieMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.width * 0.22, y: rect.height * 0.86))
        path.addCurve(to: CGPoint(x: rect.width * 0.76, y: rect.height * 0.12),
                      control1: CGPoint(x: rect.width * 0.82, y: rect.height * 0.78),
                      control2: CGPoint(x: rect.width * 0.05, y: rect.height * 0.30))
        path.addCurve(to: CGPoint(x: rect.width * 0.22, y: rect.height * 0.86),
                      control1: CGPoint(x: rect.width * 1.04, y: rect.height * 0.50),
                      control2: CGPoint(x: rect.width * 0.65, y: rect.height * 0.92))
        return path
    }
}

struct WindowDragRegion: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override var mouseDownCanMoveWindow: Bool { true }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) { }
}
