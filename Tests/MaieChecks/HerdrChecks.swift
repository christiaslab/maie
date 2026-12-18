import Foundation
import MaieCore

extension MaieChecks {
    @MainActor static func checkHerdr() async throws {
        // Use the physical path. Foundation can normalize /private/var back to /var.
        // The transcript reader rejects symlinks in every component.
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.resolvingSymlinksInPath().path
        let file = root.appendingPathComponent("projects.json")
        let first = UUID(), other = UUID()
        let directory = root.appendingPathComponent("projects/fixture")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let transcript = directory.appendingPathComponent(first.uuidString + ".jsonl")
        var birth: UInt64 = 10
        let registry = SessionRegistry(root: root, projects: directory.deletingLastPathComponent(), started: { _ in birth })
        func register(_ session: UUID, _ pid: Int32, event: String = "SessionStart", path: URL? = nil) throws {
            let url = path ?? directory.appendingPathComponent(session.uuidString + ".jsonl")
            let data = try JSONSerialization.data(withJSONObject: [
                "hook_event_name": event, "cwd": folder, "session_id": session.uuidString,
                "transcript_path": url.path, "unused": "private text"
            ])
            try registry.receive(data, parent: pid)
        }
        let processRegistry = SessionRegistry(root: root, projects: directory.deletingLastPathComponent())
        let processEvent = try JSONSerialization.data(withJSONObject: [
            "hook_event_name": "SessionStart", "cwd": folder, "session_id": first.uuidString,
            "transcript_path": transcript.path, "extra": "never retained"
        ])
        try processRegistry.receive(processEvent, parent: getpid())
        let registration = root.appendingPathComponent("SessionBindings/\(getpid()).json")
        let metadata = try String(contentsOf: registration)
        precondition(!metadata.contains("never retained"))
        try processRegistry.receive(Data("invalid".utf8), parent: getpid())
        precondition(!FileManager.default.fileExists(atPath: registration.path))
        do {
            try register(first, 123, path: root.appendingPathComponent(first.uuidString + ".jsonl"))
            preconditionFailure("Accepted an out-of-scope transcript")
        } catch {}
        var state = "live", pid = 123, reads = 0, calls = 0
        let reader = HerdrReader(registry: registry) { address in
            reads += 1
            return try JSONSerialization.data(withJSONObject: [
                "address": address, "pid": 42, "created_ms": 1234, "state": state,
                "foreground": ["cwd": folder, "pid": address == "t2" ? 789 : pid, "name": "claude"] as [String: Any]
            ] as [String: Any])
        }
        let previousRoot = ProcessInfo.processInfo.environment["MAIE_DATA_DIR"]
        setenv("MAIE_DATA_DIR", root.path, 1)
        let suite = "local.maie.session-tests." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer {
            preferences.removePersistentDomain(forName: suite)
            if let previousRoot { setenv("MAIE_DATA_DIR", previousRoot, 1) } else { unsetenv("MAIE_DATA_DIR") }
        }
        let account = ChatGPTAccount(clientID: "offline", subject: "synthetic", email: "test@example.invalid",
            accessToken: "fixture", refreshToken: "fixture", idToken: "", expiresAt: .distantFuture, scopes: [])
        preferences.set(account.clientID, forKey: "maie.activeAccount")
        var models = #"{"models":[{"visibility":"list","slug":"gpt-6.3-astra","display_name":"Astra"}]}"#
        let connection = OpenAIConnection(preferences: preferences, services: ConnectionServices(request: { request in
            precondition(request.url?.path == "/v1/models")
            return Data(models.utf8)
        }, readCredential: { _ in try JSONEncoder().encode(account) },
           saveCredential: { _, _ in preconditionFailure() }, deleteCredential: { _ in preconditionFailure() }))
        try await connection.loadModels()
        precondition(connection.currentModel == nil && connection.models.first?.efforts == [.modelDefault])
        models = #"{"models":[{"visibility":"list","slug":"fallback","display_name":"Other"},{"visibility":"list","slug":"gpt-6.3-astra","display_name":"Astra","supported_reasoning_levels":[{"effort":"medium"},{"effort":"high"}]}]}"#
        try await connection.loadModels()
        precondition(connection.selectedModel == "gpt-6.3-astra" && connection.selectedEffort == .high)
        connection.selectEffort(.medium)
        try await connection.loadModels()
        precondition(connection.selectedEffort == .medium)
        models = #"{"models":[{"visibility":"list","slug":"offline","display_name":"Offline"}]}"#
        try await connection.loadModels()
        precondition(connection.currentModel == nil && connection.statusIsVisible)
        connection.selectedModel = "offline"
        print("PASS: ChatGPT plan capabilities, explicit effort and unavailable model")
        let store = ProjectStore(connection: connection, file: file, herdr: reader) { preview, _ in
            calls += 1
            if calls == 1 { precondition(preview.context.contains("latest change")) }
            return "Discussion\n```prompt\nTry a smaller change.\n```"
        }
        func settle() async {
            for _ in 0..<2000 where store.checkingSession || store.isThinking { await Task.yield() }
            precondition(!store.checkingSession && !store.isThinking)
        }
        func row(_ id: UUID, _ text: String) throws -> String {
            let item: [String: Any] = ["sessionId": id.uuidString, "cwd": folder, "type": "assistant",
                "uuid": UUID().uuidString, "message": ["role": "assistant",
                "content": [["type":"text","text":text],["type":"thinking","text":"hidden"]]] as [String:Any]]
            return String(decoding: try JSONSerialization.data(withJSONObject: item), as: UTF8.self)
        }
        store.open(root)
        let id = store.project!.id
        store.pin(address: "--help", for: id)
        await settle()
        precondition(reads == 0 && store.project?.pin == nil)
        store.pin(address: "t2", for: id)
        await settle()
        precondition(store.project?.pin == nil)
        try register(first, 123)
        try register(other, 789)
        store.pin(address: "t2", for: id)
        await settle()
        precondition(store.project?.pin?.session == other)
        store.pin(address: "t1", for: id)
        await settle()
        precondition(store.project?.pin?.session == first && store.excerpt == nil)
        let rows = try [row(first, "scheduler"), row(other, "unrelated")] +
            (1...6).map { try row(first, "update \($0)") } + [row(first, "latest change")]
        let body = try row(first, "old scheduler") + "\n" + String(repeating: " ", count: 262_144)
            + "\n" + rows.joined(separator: "\n")
        let linked = root.appendingPathComponent("linked")
        try body.write(to: linked, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: transcript, withDestinationURL: linked)
        store.readSession()
        await settle()
        precondition(store.excerpt == nil && store.error.contains("symbolic links"))
        try FileManager.default.removeItem(at: transcript)
        try FileManager.default.linkItem(at: linked, to: transcript)
        store.readSession()
        await settle()
        precondition(store.excerpt == nil && store.error.contains("hard links"))
        try FileManager.default.removeItem(at: linked)
        store.setComposer("What changed in the scheduler?")
        store.readSession()
        store.cancelSessionRead()
        await settle()
        precondition(store.excerpt == nil)
        store.readSession()
        await settle()
        precondition(store.excerpt != nil, store.error)
        store.requestSend()
        precondition(store.previewNeedsConfirmation)
        let text = store.preview!.context
        precondition(text.contains("scheduler") && !text.contains("old scheduler") && !text.contains("hidden") && !text.contains("unrelated") && !text.contains("update 1"), text)
        try (body + "\n" + row(first, "unreviewed")).write(to: transcript, atomically: true, encoding: .utf8)
        store.sendPreview()
        await settle()
        precondition(calls == 0 && store.excerpt == nil && store.error.contains("changed"))
        store.readSession()
        await settle()
        store.requestSend()
        pid += 1
        store.sendPreview()
        await settle()
        precondition(calls == 0 && store.excerpt == nil && store.sessionStatus == "Disconnected")
        pid -= 1
        birth += 1
        store.readSession()
        await settle()
        precondition(store.excerpt == nil)
        birth -= 1
        try register(other, 123)
        store.readSession()
        await settle()
        precondition(store.excerpt == nil)
        try register(first, 123)
        try register(other, 123, event: "SessionEnd")
        store.readSession()
        await settle()
        precondition(store.excerpt == nil)
        store.pin(address: "t1", for: id)
        await settle()
        state = "finished"
        store.readSession()
        await settle()
        precondition(store.excerpt == nil)
        state = "live"
        store.readSession()
        await settle()
        store.requestSend()
        store.sendPreview()
        await settle()
        precondition(calls == 1 && store.excerpt == nil)
        precondition(store.discussion.messages.last?.proposedPrompt == "Try a smaller change.")
        precondition(store.discussion.messages.first?.sessionSource == store.project?.pin?.label)
        store.setComposer("Follow up")
        store.prepare()
        precondition(store.preview?.excerpt == nil && store.preview?.context.contains("latest change") == false)
        store.readSession()
        await settle()
        store.requestSend()
        precondition(store.previewNeedsConfirmation)
        try register(first, 123, event: "SessionEnd")
        store.sendPreview()
        await settle()
        precondition(calls == 1 && store.excerpt == nil && store.discussion.composer == "Follow up")
        let count = reads
        let restored = ProjectStore(connection: connection, file: file, herdr: reader)
        precondition(restored.project?.pin == store.project?.pin && restored.sessionStatus == "Disconnected")
        restored.setComposer("Independent")
        restored.prepare()
        precondition(reads == count && restored.preview?.excerpt == nil)
        let saved = try String(contentsOf: file)
        precondition(!saved.contains("latest change"))
        restored.openGeneral()
        let general = restored.project!.id
        precondition(restored.project!.isGeneral && restored.discussion.messages.isEmpty)
        precondition(!restored.linkFolder(directory, to: general) && !restored.renameProject(general, to: "Another"))
        restored.setComposer("Personal only")
        precondition(restored.createProject(named: "General"))
        precondition(restored.projectID != general && restored.discussion.composer.isEmpty)
        restored.openGeneral()
        precondition(restored.projectID == general && restored.discussion.composer == "Personal only")
        let again = ProjectStore(connection: connection, file: file, herdr: reader)
        again.openGeneral()
        precondition(again.projectID == general && again.project?.pin == nil)
        again.select(id)
        precondition(again.linkFolder(directory, to: id) && again.project?.pin == nil)
        let fence = "```"
        let prompt = fence + "prompt\nA proposal\n" + fence
        precondition(ProjectMessage(role: "user", text: prompt).proposedPrompt == nil)
        precondition(ProjectMessage(role: "assistant", text: prompt + "\n" + prompt).proposedPrompt == nil)
        precondition(ProjectMessage(role: "assistant", text: String(prompt.dropLast())).proposedPrompt == nil)
        print("PASS: General stays isolated from named projects and linked sessions")
        print("PASS: Herdr identity, bounded evidence, cancellation, restart, stale send and prompt separation")
    }
}
