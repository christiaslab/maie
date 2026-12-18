import Foundation
import MaieCore

extension MaieChecks {
    @MainActor static func checkMemoryDrafts() throws {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
        try LocalStorage.directory(root)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("handoff.md")
        let handoff = "## Active\r\nUse the scheduler\r\n## Superseded\r\nRetired approach"
        try Data(handoff.utf8).write(to: source)
        let initial = "## Active\nUnsent edit\n## Superseded\nEarlier note"
        let draft = try ProjectMemory.handoff(from: source, addingTo: initial)
        let reviewed = try MemoryInterview.project.draft(answers: ["Reliability", "Small batches", "", "Timers\n## Active"],
                                                         addingTo: draft)
        let current = ProjectMemory.current(reviewed)
        precondition(current.contains("Unsent edit") && current.contains("Use the scheduler"))
        precondition(!current.contains("Retired approach") && !current.contains("Earlier note"))
        precondition(current.contains("## Exploring\n- Experiment: Timers ## Active"))
        // Merged sections must not duplicate standard headings.
        let reviewedLines = reviewed.components(separatedBy: "\n")
        precondition(reviewedLines.filter { $0 == "## Active" }.count == 1)
        precondition(reviewedLines.filter { $0 == "## Exploring" }.count == 1)
        precondition(reviewedLines.filter { $0 == "## Superseded" }.count == 1)

        // Fenced code blocks inside ## Superseded must not leak into current memory,
        // and unheaded handoff preambles must land in ## Exploring (never ## Active).
        let fenced = "## Active\nKeep small\n## Superseded\n```md\n## Active\nLeaked heading\n```\nStill superseded"
        let fencedCurrent = ProjectMemory.current(fenced)
        precondition(fencedCurrent == "## Active\nKeep small")
        let bomHandoff = root.appendingPathComponent("bom.md")
        try Data("\u{FEFF}Unheaded intro\r\n## **Active**\r\nConfirmed item\r\n".utf8).write(to: bomHandoff)
        let mergedBom = try ProjectMemory.handoff(from: bomHandoff, addingTo: ProjectMemory.template)
        precondition(mergedBom.contains("## Active\nConfirmed item"))
        precondition(mergedBom.contains("## Exploring\nUnheaded intro"))
        precondition(!mergedBom.contains("\u{FEFF}"))

        // Portable sensitive-data warning flags synthetic secrets and stays quiet on normal notes.
        precondition(MarkdownFolder.sensitiveDataWarning(in: "Prefer concise replies.") == nil)
        precondition(MarkdownFolder.sensitiveDataWarning(in: "-----BEGIN PRIVATE KEY-----\nabc") != nil)
        precondition(MarkdownFolder.sensitiveDataWarning(in: "token sk-1234567890abcdefghijklmno") != nil)
        precondition(MarkdownFolder.sensitiveDataWarning(in: "Authorization: Bearer abcdefghijklmnopqrstuvwxyz1234") != nil)
        let preferences = try MemoryInterview.personal.draft(answers: ["Short examples", "", ""], addingTo: "")
        precondition(preferences.contains("Short examples") && !reviewed.contains("Short examples"))
        let original = try String(contentsOf: source)
        precondition(original == handoff)
        func reject(_ url: URL) {
            do {
                _ = try ProjectMemory.handoff(from: url, addingTo: "")
                preconditionFailure("Accepted an invalid handoff")
            } catch {}
        }
        let link = root.appendingPathComponent("linked.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        reject(link)
        try Data(repeating: 65, count: ProjectMemory.limit + 1).write(to: source)
        reject(source)
        try Data([0xff]).write(to: source)
        reject(source)
        print("PASS: Reviewed handoff, scoped interview drafts, superseded notes and unsafe files")
    }
}

extension MaieChecks {
    @MainActor static func checkPortableMemory() async throws {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
        let vault = root.appendingPathComponent("Synthetic vault", isDirectory: true)
        let folder = vault.appendingPathComponent("maie", isDirectory: true)
        let file = root.appendingPathComponent("private/projects.json")
        try LocalStorage.directory(folder)
        let suite = "local.maie.profile." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let connection = OpenAIConnection(loadSaved: false)
        connection.route = .openAIAPI
        connection.models = [ModelChoice(id: "offline", name: "Offline")]
        connection.selectedModel = "offline"
        var calls = 0
        let store = ProjectStore(connection: connection, file: file, preferences: defaults) { _, _ in
            calls += 1
            return "Reviewed.\nMemory candidate: Never auto-save this."
        }
        func settle() async {
            for _ in 0..<2000 where store.isThinking { await Task.yield() }
            precondition(!store.isThinking)
        }
        func reject(_ action: () throws -> Void) {
            do {
                try action()
                preconditionFailure("Accepted an unsafe or stale memory change")
            } catch {}
        }
        precondition(store.createProject(named: "First"))
        let first = store.project!.id
        precondition(store.saveMemory("Local only", replacing: "", recall: false, for: first))
        let privateDraft = try store.personalMemory.draft(.preferences)
        try store.savePersonalNote("Private style", replacing: privateDraft)
        let untouched = vault.appendingPathComponent("preferences.md")
        try Data("Outside folder".utf8).write(to: untouched)
        try store.chooseMarkdownFolder(folder)
        let initialFiles = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        precondition(initialFiles.isEmpty)
        reject { try store.savePersonalNote("stale", replacing: privateDraft) }
        let draft = try store.personalMemory.draft(.preferences)
        precondition(draft.original == nil)
        let answers = try MemoryInterview.personal.draft(answers: ["Use examples", "", ""], addingTo: "")
        try store.savePersonalNote(answers, replacing: draft)
        let style = try store.personalMemory.draft(.personality)
        try store.savePersonalNote("Ask why", replacing: style)
        let projectFile = store.memory(for: first).document
        precondition(store.saveMemory("## Active\nFirst only\n## Superseded\nObsolete", replacing: "", recall: false, for: first))
        store.setComposer("Private chat")
        store.prepare()
        let preview = store.preview!.context
        precondition(preview.contains("Use examples") && preview.contains("Ask why") && preview.contains("First only"))
        precondition(!preview.contains("Obsolete") && !preview.contains("Outside folder") && !preview.contains("Local only"))
        let hook = store.memoryContext(for: store.project!, query: "question")
        precondition(hook.contains("First only") && !hook.contains("Use examples") && !hook.contains("Ask why"))
        let current = try store.personalMemory.draft(.preferences)
        try Data("External style".utf8).write(to: draft.url, options: .atomic)
        store.sendPreview()
        precondition(calls == 0 && !store.isThinking)
        reject { try store.savePersonalNote("overwrite", replacing: current) }
        let updated = try store.personalMemory.draft(.preferences)
        precondition(updated.original == "External style")
        try store.savePersonalNote("Short answers", replacing: updated)
        let history = try store.personalMemory.revisions(.preferences)
        precondition(history.first?.text == "External style")
        store.requestSend()
        precondition(store.previewNeedsConfirmation)
        store.sendPreview()
        await settle()
        precondition(calls == 1)
        let contents = try String(contentsOf: draft.url)
        precondition(contents == "Short answers")
        store.setComposer("Next")
        try Data("External style".utf8).write(to: draft.url)
        store.requestSend()
        precondition(store.previewNeedsConfirmation)
        precondition(store.createProject(named: "Second"))
        store.setComposer("Separate")
        store.prepare()
        precondition(store.preview!.context.contains("External style") && !store.preview!.context.contains("First only"))
        precondition(store.memory(for: store.project!.id).document != projectFile)
        let reopened = ProjectStore(connection: connection, file: file, preferences: defaults)
        reopened.select(first)
        let restored = try reopened.memory(for: first).read()
        precondition(restored.contains("First only"))
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        precondition(Set(files) == ["preferences.md", "personality.md", projectFile.lastPathComponent])
        let outside = try String(contentsOf: untouched)
        precondition(outside == "Outside folder")
        try FileManager.default.removeItem(at: draft.url)
        try FileManager.default.createSymbolicLink(at: draft.url, withDestinationURL: untouched)
        reject { _ = try reopened.personalMemory.draft(.preferences) }
        reject { try reopened.savePersonalNote("overwrite", replacing: updated) }
        let link = vault.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        reject { try reopened.chooseMarkdownFolder(link) }
        let moved = vault.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: folder, to: moved)
        try LocalStorage.directory(folder)
        reject { _ = try reopened.personalMemory.draft(.personality) }
        try reopened.chooseMarkdownFolder(nil)
        let stillPrivate = try reopened.memory(for: first).read()
        let stillPersonal = try reopened.personalMemory.draft(.preferences)
        precondition(stillPrivate == "Local only" && stillPersonal.original == "Private style")
        print("PASS: Portable Markdown, external edits, personal scope, revisions, link rejection and restart")
    }

    @MainActor static func checkPreferenceCorrections() async throws {
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true).appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("maie", isDirectory: true)
        let file = root.appendingPathComponent("private/projects.json")
        try LocalStorage.directory(folder)
        let suite = "local.maie.prefs." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let connection = OpenAIConnection(loadSaved: false)
        connection.route = .openAIAPI
        connection.models = [ModelChoice(id: "offline", name: "Offline")]
        connection.selectedModel = "offline"

        var shouldFail = false
        var gate: CheckedContinuation<String, Error>?
        var waitForGate = false
        let store = ProjectStore(connection: connection, file: file, preferences: defaults) { _, _ in
            if waitForGate {
                return try await withCheckedThrowingContinuation { gate = $0 }
            }
            if shouldFail { throw MaieError.message("Synthetic provider error.") }
            // Model replies must never authorize preference writes.
            return "Understood.\nI prefer detailed answers.\n- Answer length: Prefer detailed replies."
        }
        try store.chooseMarkdownFolder(folder)

        func settle() async {
            for _ in 0..<2000 where store.isThinking { await Task.yield() }
            precondition(!store.isThinking)
        }
        func typeDirect(_ text: String, deadKeyComposition: Bool = false) {
            store.editComposer("", directKeyEvent: true)
            var current = ""
            for ch in text {
                if deadKeyComposition && ch == "\u{03CE}" {
                    // Simulate macOS Greek dead-key accent mark replaced by precomposed vowel.
                    store.editComposer(current + "\u{0384}", directKeyEvent: true)
                    current.append(ch)
                    store.editComposer(current, directKeyEvent: true)
                } else {
                    current.append(ch)
                    store.editComposer(current, directKeyEvent: true)
                }
            }
        }

        // 1. General chat targets preferences.md; programmatic / pasted text is rejected.
        store.openGeneral()
        store.setComposer("I prefer shorter answers")
        store.prepare()
        precondition(store.preview?.preferenceChange == nil)

        // Pasting then editing without clearing must stay disqualified.
        store.editComposer("I prefer shorter answer", directKeyEvent: false)
        store.editComposer("I prefer shorter answers", directKeyEvent: true)
        store.prepare()
        precondition(store.preview?.preferenceChange == nil)

        // Multi-character injection must be rejected even with directKeyEvent == true.
        store.editComposer("", directKeyEvent: true)
        store.editComposer("I prefer shorter answers", directKeyEvent: true)
        store.prepare()
        precondition(store.preview?.preferenceChange == nil)

        // Clearing then typing directly with a middle-of-string typo fix qualifies.
        typeDirect("I prefet shorter answers.")
        // Fix 't' -> 'r' in the middle.
        store.editComposer("I prefe shorter answers.", directKeyEvent: true)
        store.editComposer("I prefer shorter answers.", directKeyEvent: true)
        // Redundant identical edit (e.g. focus loss) must preserve typedOnly.
        store.editComposer("I prefer shorter answers.", directKeyEvent: true)
        store.prepare()
        precondition(store.preview?.preferenceChange?.summary == "All chats · Prefer concise replies.")

        // Pasting an attachment disqualifies preference change.
        store.pasteCheckpoint("Attached quote")
        store.prepare()
        precondition(store.preview?.preferenceChange == nil)
        store.removeCheckpoint()

        // Quoted or multiline text must not qualify.
        typeDirect("> I prefer shorter answers")
        store.prepare()
        precondition(store.preview?.preferenceChange == nil)
        typeDirect("\"I prefer shorter answers\"")
        store.prepare()
        precondition(store.preview?.preferenceChange == nil)

        // 2. Send only, provider error, and cancellation must NOT write preferences.md.
        typeDirect("I prefer shorter answers")
        store.requestSend()
        precondition(store.previewNeedsConfirmation && store.preview?.preferenceChange != nil)
        store.sendWithoutPreferenceChange()
        await settle()
        let afterSendOnly = try store.personalMemory.draft(.preferences).original
        precondition(afterSendOnly == nil)
        precondition(store.lastPreferenceChange == nil)

        // Error during send must not write.
        shouldFail = true
        typeDirect("I prefer shorter answers")
        store.requestSend()
        precondition(store.preview?.preferenceChange != nil)
        store.sendPreview()
        await settle()
        let afterError = try store.personalMemory.draft(.preferences).original
        precondition(afterError == nil)
        precondition(!store.error.isEmpty)
        shouldFail = false

        // Cancellation during send must not write.
        waitForGate = true
        typeDirect("I prefer shorter answers")
        store.requestSend()
        store.sendPreview()
        for _ in 0..<500 where gate == nil { await Task.yield() }
        store.stopResponse()
        gate?.resume(returning: "Cancelled reply")
        gate = nil
        waitForGate = false
        await settle()
        let afterCancel = try store.personalMemory.draft(.preferences).original
        precondition(afterCancel == nil)

        // 3. Send & save succeeds, then Undo cleanly removes the newly created file.
        // Greek accented phrase with final sigma and dead-key composition ("prefer shorter answers").
        let greekShort = "\u{03A0}\u{03C1}\u{03BF}\u{03C4}\u{03B9}\u{03BC}\u{03CE} \u{03C0}\u{03B9}\u{03BF} \u{03C3}\u{03CD}\u{03BD}\u{03C4}\u{03BF}\u{03BC}\u{03B5}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03AE}\u{03C3}\u{03B5}\u{03B9}\u{03C2}."
        typeDirect(greekShort, deadKeyComposition: true)
        store.requestSend()
        precondition(store.previewNeedsConfirmation && store.preview?.preferenceChange?.summary == "All chats · Prefer concise replies.")
        store.sendPreview()
        await settle()
        let prefsURL = folder.appendingPathComponent("preferences.md")
        let prefsShort = try String(contentsOf: prefsURL)
        precondition(prefsShort == "- Answer length: Prefer concise replies.\n")
        precondition(store.lastPreferenceChange != nil)

        store.undoPreferenceChange()
        precondition(store.lastPreferenceChange == nil)
        precondition(!FileManager.default.fileExists(atPath: prefsURL.path))

        // 4. Repeated correction: short -> detailed (Greek) -> detailed (no-op) -> short, then restart.
        typeDirect(greekShort, deadKeyComposition: true)
        store.requestSend()
        store.sendPreview()
        await settle()
        let prefsShortAgain = try String(contentsOf: prefsURL)
        precondition(prefsShortAgain == "- Answer length: Prefer concise replies.\n")

        // Greek detailed phrase ("want more detailed answers").
        let greekDetailed = "\u{0398}\u{03AD}\u{03BB}\u{03C9} \u{03C0}\u{03B9}\u{03BF} \u{03B1}\u{03BD}\u{03B1}\u{03BB}\u{03C5}\u{03C4}\u{03B9}\u{03BA}\u{03AD}\u{03C2} \u{03B1}\u{03C0}\u{03B1}\u{03BD}\u{03C4}\u{03AE}\u{03C3}\u{03B5}\u{03B9}\u{03C2}!"
        typeDirect(greekDetailed)
        store.requestSend()
        precondition(store.preview?.preferenceChange?.summary == "All chats · Prefer detailed replies.")
        store.sendPreview()
        await settle()
        let prefsDetailed = try String(contentsOf: prefsURL)
        precondition(prefsDetailed == "- Answer length: Prefer detailed replies.\n")

        // Same value again -> no proposal.
        typeDirect("I prefer detailed answers")
        store.prepare()
        precondition(store.preview?.preferenceChange == nil)

        // External edit during Undo must preserve external edit.
        try Data("- Answer length: Custom human note\n".utf8).write(to: prefsURL, options: .atomic)
        store.undoPreferenceChange()
        let prefsCustom = try String(contentsOf: prefsURL)
        precondition(prefsCustom == "- Answer length: Custom human note\n")
        precondition(!store.error.isEmpty)

        // Human-authored variant must never be rewritten.
        typeDirect("I prefer shorter answers")
        store.prepare()
        precondition(store.preview?.preferenceChange == nil)

        // Reset preferences to a known clean state to verify restart & project isolation.
        let customDraft = try store.personalMemory.draft(.preferences)
        try store.savePersonalNote("- Answer length: Prefer detailed replies.\n", replacing: customDraft)

        // 5. Named project targets ONLY its own project file; keeps ## Superseded untouched & preserves CRLF.
        precondition(store.createProject(named: "Alpha"))
        let alpha = store.project!.id
        let alphaDoc = store.memory(for: alpha).document
        let crlfSeed = "## Active\r\nKeep state explicit.\r\n\r\n## Superseded\r\n- Answer length: Prefer detailed replies.\r\n"
        try Data(crlfSeed.utf8).write(to: alphaDoc, options: .atomic)

        typeDirect("I prefer shorter answers")
        store.requestSend()
        precondition(store.preview?.preferenceChange?.summary == "This project · Prefer concise replies.")
        store.sendPreview()
        await settle()
        let alphaAfter = try String(contentsOf: alphaDoc)
        precondition(alphaAfter.contains("## Active\r\nKeep state explicit.\r\n- Answer length: Prefer concise replies.\r\n"))
        precondition(alphaAfter.contains("## Superseded\r\n- Answer length: Prefer detailed replies.\r\n"))
        // Personal preferences.md must remain untouched by project correction.
        let prefsUntouched = try String(contentsOf: prefsURL)
        precondition(prefsUntouched == "- Answer length: Prefer detailed replies.\n")

        // Another project must NOT inherit Alpha's project preference.
        precondition(store.createProject(named: "Beta"))
        let beta = store.project!.id
        let betaDraft = try store.memory(for: beta).draft().original
        precondition(betaDraft == nil)
        store.setComposer("Hello")
        store.prepare()
        precondition(store.preview?.context.contains("Prefer detailed replies.") == true)
        precondition(store.preview?.context.contains("Prefer concise replies.") == false)

        // 6. External edit during in-flight response must NEVER be overwritten.
        store.select(alpha)
        waitForGate = true
        typeDirect("I prefer detailed answers")
        store.requestSend()
        precondition(store.preview?.preferenceChange?.summary == "This project · Prefer detailed replies.")
        store.sendPreview()
        for _ in 0..<500 where gate == nil { await Task.yield() }
        // External edit arrives while response is in flight!
        let externalDuringFlight = alphaAfter + "## Exploring\r\nExternal note during flight\r\n"
        try Data(externalDuringFlight.utf8).write(to: alphaDoc, options: .atomic)
        gate?.resume(returning: "Reply completed.")
        gate = nil
        waitForGate = false
        await settle()
        let alphaAfterFlight = try String(contentsOf: alphaDoc)
        precondition(alphaAfterFlight == externalDuringFlight)
        precondition(!store.error.isEmpty)
        precondition(store.lastPreferenceChange == nil)

        // 7. Restart preserves saved preferences and project memory in subsequent context.
        let reopened = ProjectStore(connection: connection, file: file, preferences: defaults)
        reopened.select(alpha)
        reopened.setComposer("After restart")
        reopened.prepare()
        let ctx = reopened.preview!.context
        precondition(ctx.contains("Prefer detailed replies.") && ctx.contains("Prefer concise replies.") && ctx.contains("External note during flight"))

        // 8. Empty vs missing files, source switches, stale editors, no phantom revisions, hard links & byte limits.
        reopened.select(beta)
        let betaMissing = try reopened.memory(for: beta).draft()
        precondition(betaMissing.original == nil)
        let betaDoc = reopened.memory(for: beta).document
        // External tool creates an empty 0-byte file -> must conflict against nil snapshot.
        try Data().write(to: betaDoc)
        precondition(!reopened.saveMemory("## Active\nOverwrite", replacing: betaMissing, recall: false))
        let betaEmpty = try reopened.memory(for: beta).draft()
        precondition(betaEmpty.original == "" && betaEmpty != betaMissing)
        // Deleting the empty file on disk -> must conflict against empty "" snapshot.
        try FileManager.default.removeItem(at: betaDoc)
        precondition(!reopened.saveMemory("## Active\nOverwrite", replacing: betaEmpty, recall: false))

        // Same empty vs missing check for PersonalMemory, plus no phantom revision on conflict.
        let persBefore = try reopened.personalMemory.draft(.personality)
        precondition(persBefore.original == nil)
        let revCountBefore = try reopened.personalMemory.revisions(.personality).count
        let persURL = folder.appendingPathComponent("personality.md")
        try Data().write(to: persURL)
        var threwConflict = false
        do { try reopened.savePersonalNote("Ask why", replacing: persBefore) } catch { threwConflict = true }
        precondition(threwConflict)
        let revCountAfter = try reopened.personalMemory.revisions(.personality).count
        precondition(revCountAfter == revCountBefore)
        // Byte limit enforcement.
        let persEmpty = try reopened.personalMemory.draft(.personality)
        var threwLimit = false
        do { try reopened.savePersonalNote(String(repeating: "a", count: PersonalNote.limit + 1), replacing: persEmpty) } catch { threwLimit = true }
        precondition(threwLimit)

        // Stale editor across project switch and source switch must be rejected.
        let freshBeta = try reopened.memory(for: beta).draft()
        reopened.select(alpha)
        precondition(!reopened.saveMemory("## Active\nWrong project", replacing: freshBeta, recall: false))
        reopened.select(beta)
        try reopened.chooseMarkdownFolder(nil)
        precondition(!reopened.saveMemory("## Active\nWrong source", replacing: freshBeta, recall: false))

        // Hard link to private Memory.md must be rejected.
        let privBeta = try reopened.memory(for: beta).draft()
        precondition(reopened.saveMemory("## Active\nPrivate note", replacing: privBeta, recall: false))
        let privDoc = reopened.memory(for: beta).document
        let hardCopy = root.appendingPathComponent("hard-copy.md")
        try FileManager.default.linkItem(at: privDoc, to: hardCopy)
        var threwHardLink = false
        do { _ = try reopened.memory(for: beta).draft() } catch { threwHardLink = true }
        precondition(threwHardLink)
        try FileManager.default.removeItem(at: hardCopy)

        print("PASS: Preference corrections (provenance, Greek accents, isolation, undo, external edits, conflicts and restart)")
    }
}
