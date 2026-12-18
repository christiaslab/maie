import Foundation
import Security
import MaieCore

private final class MockHookHandle: HookConnectionHandle {
    var decisions: [HookDecision] = []
    var closed = false
    func send(_ decision: HookDecision) throws { decisions.append(decision) }
    func close() { closed = true }
}

@MainActor private final class RecordingNotificationCenter: QuestionNotificationCenter {
    var authorizations = 0
    var posted: [(identifier: String, title: String, body: String)] = []
    var removed: [[String]] = []
    func requestBannerAuthorization() { authorizations += 1 }
    func post(identifier: String, title: String, body: String) { posted.append((identifier, title, body)) }
    func remove(identifiers: [String]) { removed.append(identifiers) }
}

@MainActor private final class RefreshFixture {
    var credentials: [String: Data] = [:]
    var pending: [CheckedContinuation<Data, Error>] = []
    var refreshCount = 0
    var modelCount = 0
    var services: ConnectionServices {
        ConnectionServices(request: { request in
            switch request.url!.path {
            case "/api/accounts/oauth/token":
                self.refreshCount += 1
                return try await withCheckedThrowingContinuation { self.pending.append($0) }
            case "/api/accounts/oauth/revoke": return Data()
            case "/v1/models":
                self.modelCount += 1
                return Data(#"{"models":[{"visibility":"list","slug":"test-model","display_name":"Test"}]}"#.utf8)
            default: preconditionFailure("Unexpected request in offline refresh check: \(request.url!.path)")
            }
        }, readCredential: { self.credentials[$0] }, saveCredential: { self.credentials[$1] = $0 },
           deleteCredential: { self.credentials.removeValue(forKey: $0) })
    }
    func release() {
        pending.removeFirst().resume(returning: Data(#"{"access_token":"synthetic-new","refresh_token":"synthetic-replacement","scope":"resource.invoke chatgpt.tokens.use.direct","token_type":"bearer","expires_in":3600}"#.utf8))
    }
    func waitForRefreshes(_ count: Int) async {
        for _ in 0..<10_000 {
            if refreshCount >= count { return }
            await Task.yield()
        }
        preconditionFailure("Synthetic refresh did not start")
    }
}

private func check(_ condition: Bool, _ message: String = "Check failed", file: StaticString = #filePath, line: UInt = #line) {
    precondition(condition, "\(message) (\(file):\(line))")
}

private func expectThrows(_ message: String, _ body: () throws -> Void) {
    do {
        try body()
        preconditionFailure("Expected throw: \(message)")
    } catch {}
}

private func shortTempDir(_ prefix: String) throws -> URL {
    let shortID = String(UUID().uuidString.prefix(8))
    let url = URL(fileURLWithPath: "/tmp/\(prefix)-\(shortID)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@main struct MaieChecks {
    @MainActor static func main() async throws {
        try checkMemoryDrafts()
        try await checkPortableMemory()
        try await checkPreferenceCorrections()
        try await checkHerdr()
        checkMarkdownBlocksAndInertLinks()
        checkUTF8SafeTruncation()
        checkWindowZoom()
        checkQuestionNotifier()
        try checkMultiProviderWiresAndStreams()
        try checkProviderWireRequestsAndCollection()
        try checkCompiledSkillsMatchSource()
        try await checkTaskRouterAndOverrides()
        checkOpenRouterModelsAndRoles()
        try await checkProjectBriefPinnedDocsAndSecondOpinion()
        try await checkProjectMultipleDecisionsPersistenceAndScopeReview()
        try await checkMemoryAndQuestionSets()
        try await checkArchiveRollover()
        try await checkSessionDebouncedPersistenceAndStreaming()
        try await checkQuestionSetsSessionLabelsOptionRetentionAndBoundedHistory()
        try await checkUnifiedWorkspaceAndProjectDecisionsInClaude()
        try await checkRefreshLifecycle()
        try checkIdentityClaimsAndRSAKeyConversion()
        try await checkOAuthCallbackCancellation()
        try await checkUnixSocketBridgeEndToEnd()
        print("All MaieChecks passed.")
    }

    static func checkMarkdownBlocksAndInertLinks() {
        let styled = DiscussionGuidance.displayText("**Bold** and `code`\n\n[Link](https://example.invalid)")
        check(String(styled.characters) == "Bold and code\n\nLink")
        check(styled.runs.allSatisfy { $0.link == nil }, "Model links must remain inert")
        check(styled.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })

        let literal = "<script>alert(1)</script> $(literal)"
        check(String(DiscussionGuidance.displayText(literal).characters) == literal)

        let doc = """
        # Overview

        First paragraph with [a link](https://example.invalid).

        - Alpha item
        - Beta item

        1. First step
        2. Second step

        > Quoted reasoning

        ```swift
        let x = 1
        ```
        """
        let blocks = DiscussionGuidance.blocks(doc)
        check(blocks == [
            .heading(level: 1, text: "Overview"),
            .paragraph("First paragraph with [a link](https://example.invalid)."),
            .bulletList(["Alpha item", "Beta item"]),
            .numberedList([.init(number: 1, text: "First step"), .init(number: 2, text: "Second step")]),
            .blockquote("Quoted reasoning"),
            .codeBlock(language: "swift", code: "let x = 1")
        ])

        let streaming = "```python\nprint(1)"
        check(DiscussionGuidance.blocks(streaming) == [.codeBlock(language: "python", code: "print(1)")])

        let tableDoc = """
        | Aspect | Benefit | Risk |
        | :--- | --- | ---: |
        | **Seatbelt** | Strong isolation | macOS only |
        | `Trusted` | Fast [docs](https://example.invalid)

        ```markdown
        | Not | A | Table |
        | --- | --- | --- |
        | inside | code | fence |
        ```
        """
        let tableBlocks = DiscussionGuidance.blocks(tableDoc)
        check(tableBlocks == [
            .table(
                headers: ["Aspect", "Benefit", "Risk"],
                rows: [
                    ["**Seatbelt**", "Strong isolation", "macOS only"],
                    ["`Trusted`", "Fast [docs](https://example.invalid)", ""]
                ]
            ),
            .codeBlock(language: "markdown", code: "| Not | A | Table |\n| --- | --- | --- |\n| inside | code | fence |")
        ])
        print("PASS: Markdown blocks and inert links")
    }

    static func checkUTF8SafeTruncation() {
        let greek = String(repeating: "\u{0391}\u{03B2}", count: 50) + "\u{1FAE7}"
        let truncated = LocalStorage.truncateUTF8(greek, maxBytes: 15, suffix: "...")
        check(!truncated.contains("\u{FFFD}"), "Must never split a UTF-8 scalar")
        check(truncated.hasSuffix("..."))
        let prefixBytes = String(truncated.dropLast(3)).utf8.count
        check(prefixBytes <= 15)
        check(LocalStorage.truncateUTF8("short", maxBytes: 15) == "short")
        print("PASS: UTF-8 safe truncation")
    }

    static func checkWindowZoom() {
        let maxSize = NSSize(width: 1200, height: 1600)
        let wide = NSRect(x: 0, y: 40, width: 3000, height: 1600)
        let zoomed = WindowZoom.standardFrame(proposed: wide, maxSize: maxSize)
        check(zoomed.width <= 1200 && zoomed.height <= 1600)
        check(zoomed.minX == wide.minX && zoomed.maxY == wide.maxY)
        let small = NSRect(x: 100, y: 80, width: 900, height: 1000)
        check(WindowZoom.standardFrame(proposed: small, maxSize: maxSize) == small)
        print("PASS: Window zoom")
    }

    @MainActor static func checkQuestionNotifier() {
        let center = RecordingNotificationCenter()
        let notifier = QuestionNotifier(center: center)
        notifier.requestAuthorization()
        check(center.authorizations == 1)
        let a = QuestionNotice(id: UUID(), sessionID: "session-a", title: "alpha-project", count: 1)
        let b = QuestionNotice(id: UUID(), sessionID: "session-b", title: "beta-project", count: 3)
        notifier.reconcile([a], windowVisible: false)
        check(center.posted.count == 1 && center.posted[0].body == "alpha-project: 1 question waiting")
        notifier.reconcile([a], windowVisible: false)
        check(center.posted.count == 1)
        notifier.reconcile([a, b], windowVisible: false)
        check(center.posted.count == 2 && center.posted[1].body == "beta-project: 3 questions waiting")
        notifier.reconcile([b], windowVisible: false)
        check(center.removed == [[a.id.uuidString]])
        notifier.reconcile([], windowVisible: false)
        check(center.removed == [[a.id.uuidString], [b.id.uuidString]] && notifier.notified.isEmpty)
        let c = QuestionNotice(id: UUID(), sessionID: "session-c", title: "gamma-project", count: 2)
        notifier.reconcile([c], windowVisible: true)
        check(center.posted.count == 2)
        notifier.reconcile([c], windowVisible: false)
        check(center.posted.count == 2)
        print("PASS: Question notifier")
    }

    static func checkMultiProviderWiresAndStreams() throws {
        check(BillingRoute.chatGPTPlan.usageURL?.host == "chatgpt.com")
        check(BillingRoute.openAIAPI.usageURL?.host == "platform.openai.com")
        check(BillingRoute.anthropicAPI.usageURL?.host == "console.anthropic.com")
        check(BillingRoute.openAICompatible.usageURL == nil)

        var openAIStream = ResponseStream()
        let d1 = try openAIStream.consume(#"{"type":"response.output_text.delta","delta":"Hello"}"#)
        check(d1 == "Hello")
        expectThrows("Partial OpenAI stream must fail") { _ = try openAIStream.result() }
        try openAIStream.consume(#"{"type":"response.completed","response":{"status":"completed"}}"#)
        check(try openAIStream.result() == "Hello")
        try openAIStream.consume(#"{"type":"response.failed"}"#)
        expectThrows("Failed OpenAI stream must fail") { _ = try openAIStream.result() }

        let model = ModelChoice(id: "claude-sonnet-4-6", name: "Claude Sonnet")
        let anthropicBody = try AnthropicWire.messageBody(
            model: model,
            input: [
                ["role": "user", "content": "Context"],
                ["role": "user", "content": [
                    ["type": "input_text", "text": "Look at this"],
                    ["type": "input_image", "image_url": "data:image/jpeg;base64,AAAA"]
                ]]
            ],
            instructions: "Be helpful.",
            structuredDraft: true
        )
        let messages = anthropicBody["messages"] as? [[String: Any]]
        check(messages?.count == 1, "Consecutive user inputs must merge for Anthropic")
        let blocks = messages?[0]["content"] as? [[String: Any]]
        check(blocks?.count == 3 && blocks?[2]["type"] as? String == "image")
        check(anthropicBody["stream"] as? Bool == true)

        var anthropicStream = AnthropicResponseStream()
        check(try anthropicStream.consume(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi "}}"#) == "Hi ")
        check(try anthropicStream.consume(#"{"type":"content_block_delta","delta":{"type":"text_delta","text":"there"}}"#) == "there")
        expectThrows("Incomplete Anthropic stream must fail") { _ = try anthropicStream.result() }
        try anthropicStream.consume(#"{"type":"message_stop"}"#)
        check(try anthropicStream.result() == "Hi there")

        _ = try OpenAICompatibleWire.validatedBaseURL("http://localhost:11434/v1")
        _ = try OpenAICompatibleWire.validatedBaseURL("http://127.0.0.1:1234/v1")
        _ = try OpenAICompatibleWire.validatedBaseURL("https://inference.example.com/v1")
        expectThrows("Plain HTTP to remote hosts must be rejected") {
            _ = try OpenAICompatibleWire.validatedBaseURL("http://remote.example.com/v1")
        }

        var compatStream = OpenAICompatibleStream()
        check(try compatStream.consume(#"{"choices":[{"delta":{"content":"Local "},"finish_reason":null}]}"#) == "Local ")
        check(try compatStream.consume(#"{"choices":[{"delta":{"content":"model"},"finish_reason":"stop"}]}"#) == "model")
        try compatStream.consume("[DONE]")
        check(try compatStream.result() == "Local model")

        check(OpenAIWire.httpErrorMessage(statusCode: 401, route: .chatGPTPlan).contains("sign-in expired"))
        check(OpenAIWire.httpErrorMessage(statusCode: 401, route: .anthropicAPI).contains("Anthropic"))
        check(OpenAIWire.httpErrorMessage(statusCode: 401, route: .openAIAPI).contains("No billing fallback"))
        print("PASS: Multi-provider wires and SSE streams")
    }

    static func checkProviderWireRequestsAndCollection() throws {
        let model = ModelChoice(id: "synthetic-model", name: "Synthetic")
        let input: [[String: Any]] = [["role": "user", "content": "Hello"]]
        func request(_ route: BillingRoute, token: String = "tok", base: String = "http://localhost:11434/v1") throws -> URLRequest {
            try ProviderWire.streamingRequest(route: route, token: token, model: model, effort: .modelDefault,
                input: input, instructions: "Be brief.", structuredDraft: false, compatibleBaseURL: base)
        }
        func body(_ request: URLRequest) throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
        }

        let router = try request(.openRouter)
        check(router.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
        check(router.httpMethod == "POST" && router.timeoutInterval == 120)
        check(router.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        check(router.value(forHTTPHeaderField: "X-Title") == "Maie")
        check(try body(router)["model"] as? String == "synthetic-model")

        for route in [BillingRoute.chatGPTPlan, .openAIAPI] {
            let openAI = try request(route)
            check(openAI.url?.absoluteString == "https://api.openai.com/v1/responses")
            check(openAI.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
            check(try body(openAI)["store"] as? Bool == false, "OpenAI requests must not be stored")
        }

        let anthropic = try request(.anthropicAPI)
        check(anthropic.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        check(anthropic.value(forHTTPHeaderField: "x-api-key") == "tok")
        check(anthropic.value(forHTTPHeaderField: "Authorization") == nil, "Anthropic key must not travel as a bearer token")
        check(anthropic.value(forHTTPHeaderField: "anthropic-version") == AnthropicWire.version)

        let local = try request(.openAICompatible, token: "")
        check(local.url?.absoluteString == "http://localhost:11434/v1/chat/completions")
        check(local.value(forHTTPHeaderField: "Authorization") == nil, "Keyless local endpoints send no Authorization")
        expectThrows("Remote plain HTTP must be rejected before any request exists") {
            _ = try request(.openAICompatible, base: "http://remote.example.com/v1")
        }

        func read(_ route: BillingRoute, _ lines: [String]) throws -> (deltas: [String], text: String) {
            var reader = ProviderEventReader(route: route)
            let deltas = try lines.compactMap { try reader.read(line: $0) }
            return (deltas, try reader.result())
        }
        let streamed = try read(.openRouter, [
            ": keep-alive",
            "event: message",
            #"data: {"choices":[{"delta":{"content":"Hi "},"finish_reason":null}]}"#,
            #"data:{"choices":[{"delta":{"content":"there"},"finish_reason":"stop"}]}"#,
            "data: [DONE]"
        ])
        check(streamed.text == "Hi there" && streamed.deltas == ["Hi ", "there"], "Deltas and final text must match")
        check(try read(.anthropicAPI, [
            #"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"{}"}}"#,
            #"data: {"type":"message_stop"}"#
        ]).text == "{}")
        expectThrows("A stream without completion must not return text") {
            _ = try read(.chatGPTPlan, [#"data: {"type":"response.output_text.delta","delta":"Partial"}"#])
        }
        print("PASS: Provider wire requests and stream collection")
    }

    static func checkCompiledSkillsMatchSource() throws {
        let skillRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("skills")
        for (name, compiled) in [("wait-what", DiscussionGuidance.explain),
                                 ("teach", DiscussionGuidance.teach),
                                 ("refine", DiscussionGuidance.refine),
                                 ("evaluate", DiscussionGuidance.evaluate),
                                 ("project-handoff", DiscussionGuidance.handoff)] {
            let file = skillRoot.appendingPathComponent(name).appendingPathComponent("SKILL.md")
            let text = try String(contentsOf: file, encoding: .utf8)
            let body = text.components(separatedBy: "\n---\n").dropFirst().joined(separator: "\n---\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            check(compiled == body, "Compiled \(name) skill must match SKILL.md exactly")
        }
        print("PASS: Compiled skills match SKILL.md")
    }

    @MainActor static func checkTaskRouterAndOverrides() async throws {
        let root = try shortTempDir("maie-route")
        defer { try? FileManager.default.removeItem(at: root) }
        let routingFile = root.appendingPathComponent("routing.json")
        let prefs = RoutingPreferenceStore(file: routingFile)

        let routine = TaskRouter.classify(prompt: "Should I commit and push this formatting?", overrides: prefs.overrides)
        check(routine.role == .fast && !routine.suggestSecondOpinion)

        let multi = TaskRouter.classify(prompt: "Which should I pick?", question: "Next step?", questionCount: 2, overrides: prefs.overrides)
        check(multi.role == .architect && !multi.suggestSecondOpinion)

        let high = TaskRouter.classify(prompt: "Major authentication redesign with new schema", overrides: prefs.overrides)
        check(high.role == .architect && high.suggestSecondOpinion)

        // Greek architectural prompt using Unicode escapes
        let greekArch = TaskRouter.classify(prompt: "\u{0391}\u{03C1}\u{03C7}\u{03B9}\u{03C4}\u{03B5}\u{03BA}\u{03C4}\u{03BF}\u{03BD}\u{03B9}\u{03BA}\u{03AE} \u{03B1}\u{03C0}\u{03CC}\u{03C6}\u{03B1}\u{03C3}\u{03B7}", overrides: prefs.overrides)
        check(greekArch.role == .architect && greekArch.suggestSecondOpinion)

        // Recording an override persists and applies on reload; reset restores default.
        prefs.recordOverride(signal: routine.signal, role: .architect)
        let reloaded = RoutingPreferenceStore(file: routingFile)
        let overridden = TaskRouter.classify(prompt: "Should I commit and push this formatting?", overrides: reloaded.overrides)
        check(overridden.role == .architect)
        reloaded.reset()
        let reset = TaskRouter.classify(prompt: "Should I commit and push this formatting?", overrides: reloaded.overrides)
        check(reset.role == .fast)
        print("PASS: TaskRouter classification and learned overrides")
    }

    static func checkOpenRouterModelsAndRoles() {
        check(BillingRoute.openRouter.usageURL?.host == "openrouter.ai")
        let payload: [String: Any] = [
            "data": [
                ["id": "openrouter/auto", "name": "Auto", "pricing": ["prompt": "0", "completion": "0"]],
                ["id": "openrouter/free", "name": "Free Models Router", "architecture": ["output_modalities": ["text"]], "pricing": ["prompt": "0", "completion": "0"]],
                ["id": "google/lyria-3", "name": "Google: Lyria 3", "architecture": ["output_modalities": ["audio"]], "pricing": ["prompt": "0", "completion": "0"]],
                ["id": "nvidia/nemotron-3-ultra:free", "name": "NVIDIA: Nemotron 3 Ultra (free)", "architecture": ["output_modalities": ["text"]], "pricing": ["prompt": "0", "completion": "0"]],
                ["id": "qwen/qwen3-32b:free", "name": "Qwen 3 32B (free)", "architecture": ["output_modalities": ["text"]], "pricing": ["prompt": "0", "completion": "0"]],
                ["id": "google/gemini-2.5-flash:free", "name": "Gemini Flash Free", "pricing": ["prompt": "0", "completion": "0"]],
                ["id": "anthropic/claude-haiku", "name": "Claude Haiku", "pricing": ["prompt": "0.000001", "completion": "0.000005"]],
                ["id": "anthropic/claude-opus", "name": "Claude Opus", "pricing": ["prompt": "0.000015", "completion": "0.000075"]],
                ["id": "anthropic/claude-sonnet-4", "name": "Claude Sonnet 4", "pricing": ["prompt": "0.000003", "completion": "0.000015"]],
                ["id": "google/gemini-2.5-pro", "name": "Gemini 2.5 Pro", "pricing": ["prompt": "0.00000125", "completion": "0.00001"]]
            ]
        ]
        let parsed = OpenRouterWire.parseModels(payload)
        check(parsed.count == 8, "openrouter/auto and audio-only models are excluded from explicit picker")
        check(!parsed.contains { $0.id == "google/lyria-3" })
        let flash = parsed.first { $0.id == "google/gemini-2.5-flash:free" }!
        check(flash.isFree && flash.priceLabel == "Free")
        let sonnet = parsed.first { $0.id == "anthropic/claude-sonnet-4" }!
        check(sonnet.promptPricePerMillion == 3.0 && sonnet.completionPricePerMillion == 15.0)
        check(sonnet.priceLabel == "$3.00 / $15.00")

        let roles = OpenRouterWire.defaultRoles(from: parsed)
        check(roles.fast == "google/gemini-2.5-flash:free")
        check(roles.architect == "anthropic/claude-sonnet-4")
        check(roles.challenger == "google/gemini-2.5-pro", "Challenger picks a distinct model family")

        let unavailable = OpenRouterWire.roles(for: .free, from: [sonnet])
        check(unavailable.fast.isEmpty && unavailable.architect.isEmpty && unavailable.challenger.isEmpty)
        let freeRoles = OpenRouterWire.roles(for: .free, from: parsed)
        check(parsed.first { $0.id == freeRoles.fast }?.isFree == true)
        check(parsed.first { $0.id == freeRoles.architect }?.isFree == true)
        check(parsed.first { $0.id == freeRoles.challenger }?.isFree == true)

        let bestRoles = OpenRouterWire.roles(for: .best, from: parsed)
        check(bestRoles.fast == "anthropic/claude-haiku")
        check(bestRoles.architect == "anthropic/claude-opus")
        check(bestRoles.challenger == "google/gemini-2.5-pro")

        let err402 = OpenAIWire.httpErrorMessage(statusCode: 402, route: .openRouter, modelID: "anthropic/claude-opus")
        check(err402.contains("HTTP 402") && err402.contains("free model"))
        let errFree429 = OpenAIWire.httpErrorMessage(statusCode: 429, route: .openRouter, modelID: "google/gemini-2.5-flash:free")
        check(errFree429.contains("HTTP 429") && errFree429.contains("Free Models Router"))
        print("PASS: OpenRouter model parsing, pricing, and 3-role defaults")
    }

    @MainActor static func checkProjectBriefPinnedDocsAndSecondOpinion() async throws {
        let root = try shortTempDir("maie-brief")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appendingPathComponent("sample-repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        let handoff = repo.appendingPathComponent("HANDOFF.md")
        try "# Handoff\nKeep trusted verifier strict.".write(to: handoff, atomically: true, encoding: .utf8)

        let connection = OpenAIConnection(loadSaved: false)
        connection.route = .openRouter
        let fastModel = ModelChoice(id: "google/gemini-2.5-flash", name: "Flash")
        let archModel = ModelChoice(id: "anthropic/claude-sonnet-4", name: "Sonnet")
        let chalModel = ModelChoice(id: "google/gemini-2.5-pro", name: "Gemini Pro")
        connection.models = [fastModel, archModel, chalModel]
        connection.selectedModel = archModel.id
        connection.setRoleModel(fastModel.id, for: .fast)
        connection.setRoleModel(archModel.id, for: .architect)
        connection.setRoleModel(chalModel.id, for: .challenger)

        let projectsFile = root.appendingPathComponent("projects.json")
        let routingFile = root.appendingPathComponent("routing.json")
        let routingPrefs = RoutingPreferenceStore(file: routingFile)
        var capturedModels: [String] = []
        let projects = ProjectStore(connection: connection, file: projectsFile, routingPreferences: routingPrefs, respond: { preview, _ in
            capturedModels.append(preview.model)
            // A long primary reply must still fit the bounded second-opinion request.
            return preview.role == .challenger ? "Challenger critique." : "Primary architecture reply." + String(repeating: "x", count: 20_000)
        })
        projects.open(repo)
        let pid = projects.project!.id
        check(projects.saveBrief("Prioritize security and simplicity.", for: pid))
        check(projects.pinFile(handoff, for: pid))

        // Automatic role selection is off by default: the selected model answers every question.
        check(!connection.autoRoleRouting)
        projects.setComposer("Should I commit this typo fix?")
        projects.prepare()
        check(projects.preview?.model == archModel.id)
        projects.preview = nil
        connection.setAutoRoleRouting(true)

        // With it on, a routine question routes to Fast; an architectural one routes to Architect and recommends Second Opinion.
        projects.setComposer("Should I commit this typo fix?")
        projects.prepare()
        check(projects.preview?.model == fastModel.id && projects.preview?.role == .fast)
        check(projects.preview?.context.contains("Prioritize security and simplicity.") == true)
        check(projects.preview?.context.contains("Keep trusted verifier strict.") == true)
        projects.preview = nil

        projects.setComposer("Evaluate our authentication redesign")
        projects.requestSend()
        check(projects.preview?.model == archModel.id && projects.preview?.role == .architect)
        check(projects.preview?.suggestSecondOpinion == true)
        projects.sendPreview()
        for _ in 0..<200 where projects.isThinking { await Task.yield() }
        check(projects.discussion.messages.last?.text.hasPrefix("Primary architecture reply.") == true)
        check(projects.discussion.messages.last?.suggestSecondOpinion == true)

        // Even legacy actions must confirm a model change.
        projects.requestSecondOpinion()
        check(projects.previewNeedsConfirmation)
        projects.sendPreview()
        for _ in 0..<200 where projects.isThinking { await Task.yield() }
        check(capturedModels == [archModel.id, chalModel.id])
        check(projects.discussion.messages.last?.isSecondOpinion == true)
        check(projects.discussion.messages.last?.text == "Challenger critique.")

        // Reload preserves brief + pinnedFiles + messages
        let reloaded = ProjectStore(connection: connection, file: projectsFile, routingPreferences: routingPrefs)
        check(reloaded.project?.brief == "Prioritize security and simplicity.")
        check(reloaded.project?.pinnedFiles == [handoff.path])
        check(reloaded.discussion.messages.count == 3)

        // Claude SessionStore opt-in includes Brief + Pinned docs + Decisions, and supports 1-click Second Opinion
        var claudeModels: [String] = []
        let sessions = SessionStore(connection: connection, historyURL: root.appendingPathComponent("sessions.json"),
                                    persistDebounceMilliseconds: 0, routingPreferences: routingPrefs,
                                    modelResponder: { preview, _ in
                                        claudeModels.append(preview.model)
                                        return preview.role == .challenger ? "Claude second opinion." : "Claude primary reply."
                                    })
        sessions.projectDecisionsProvider = { _ in projects.includedDecisions(for: projects.project!) }
        sessions.projectBriefProvider = { _ in projects.projectBriefContext(for: projects.project!) }
        let payload: [String: Any] = [
            "hook_event_name": "PreToolUse", "tool_name": "AskUserQuestion",
            "session_id": "brief-s1", "tool_use_id": "brief-t1", "cwd": repo.path,
            "tool_input": ["questions": [["question": "Redesign authentication transport?", "multiSelect": false,
                "options": [["label": "Sockets", "description": "Fast"], ["label": "Files", "description": "Disk"]]]]]
        ]
        let env = HookEnvelope(id: UUID(), runID: sessions.runID, pid: getpid(), created: Date(), timeout: 60,
                               payload: try JSONSerialization.data(withJSONObject: payload))
        try sessions.ingest(env, handle: MockHookHandle())
        sessions.enableProjectDecisions(true)
        sessions.setComposer(SessionStore.evaluateStarter)
        sessions.requestModel(.discuss)
        check(sessions.previewNeedsConfirmation)
        check(sessions.preview?.text.contains("Prioritize security and simplicity.") == true)
        check(sessions.preview?.text.contains("Keep trusted verifier strict.") == true)
        sessions.sendPreview()
        for _ in 0..<200 where !sessions.busySessionIDs.isEmpty { await Task.yield() }
        check(sessions.activeSession?.discussionMessages.last?.text == "Claude primary reply.")

        sessions.requestSecondOpinion()
        for _ in 0..<200 where !sessions.busySessionIDs.isEmpty { await Task.yield() }
        check(claudeModels == [archModel.id, chalModel.id])
        check(sessions.activeSession?.discussionMessages.last?.isSecondOpinion == true)
        check(sessions.activeRequest?.draft.isEmpty == true, "Second opinion must never modify the draft")
        print("PASS: Project brief, pinned docs and legacy model-change review")
    }

    @MainActor static func checkProjectMultipleDecisionsPersistenceAndScopeReview() async throws {
        let root = try shortTempDir("maie-proj")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("one/Repo")
        let otherFolder = root.appendingPathComponent("two/Repo")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("Repo alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        let history = root.appendingPathComponent("data/projects.json")

        let connection = OpenAIConnection(loadSaved: false, preferences: nil)
        connection.route = .openAIAPI
        let model = ModelChoice(id: "synthetic-model", name: "Synthetic")
        connection.models = [model]
        connection.selectedModel = model.id

        var sends = 0
        var shouldFail = true
        var observedStreaming = ""
        let store = ProjectStore(connection: connection, file: history, respond: { _, onDelta in
            sends += 1
            onDelta("Partial ")
            observedStreaming = "Partial "
            if shouldFail { throw MaieError.message("Synthetic provider failure.") }
            onDelta("assessment.")
            return "Partial assessment."
        })
        func settle() async {
            for _ in 0..<200 where store.isThinking { await Task.yield() }
            check(!store.isThinking)
        }

        store.open(folder)
        let projectID = store.project!.id
        store.open(alias)
        check(store.project?.id == projectID && store.projects.count == 1)

        store.setComposer("Does the evidence support this?")
        store.pasteCheckpoint("Synthetic agent checkpoint.")
        let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMwjFkEAAHxATC1Jgy/AAAAAElFTkSuQmCC")!
        store.pasteScreenshot(Data([1, 2, 3]))
        check(store.discussion.screenshot == nil && !store.error.isEmpty)
        store.pasteScreenshot(pixel)
        check(store.discussion.screenshot != nil)
        store.requestSend()
        check(store.previewNeedsConfirmation && sends == 0)

        connection.route = .chatGPTPlan
        store.sendPreview()
        check(sends == 0 && !store.error.isEmpty)

        connection.route = .openAIAPI
        store.requestSend()
        store.sendPreview()
        await settle()
        check(sends == 1 && observedStreaming == "Partial " && store.streamingReply.isEmpty && store.discussion.screenshot != nil)

        shouldFail = false
        store.requestSend()
        check(store.previewNeedsConfirmation, "Screenshot always requires review")
        store.sendPreview()
        await settle()
        check(sends == 2 && store.discussion.messages.count == 2 && store.discussion.screenshot == nil)

        // Approved plain-text follow-up sends directly without popover
        store.setComposer("Follow up question")
        store.requestSend()
        check(store.preview == nil, "Approved text follow-up sends directly")
        await settle()
        check(sends == 3 && store.discussion.messages.count == 4)

        // New checkpoint forces review again
        store.setComposer("Review new checkpoint")
        store.pasteCheckpoint("New checkpoint text")
        store.requestSend()
        check(store.preview != nil && store.previewNeedsConfirmation)
        store.preview = nil
        store.removeCheckpoint()

        // Multiple decisions CRUD + inclusion toggles
        check(store.saveDecision(title: "Storage", text: "Keep drafts on disk.", for: projectID))
        check(store.saveDecision(title: "IPC", text: "Use Unix domain sockets.", for: projectID))
        check(store.project?.decisions.count == 2)
        store.setComposer("Check decisions")
        store.requestSend()
        check(store.previewNeedsConfirmation && store.preview?.decisions.count == 2)
        store.preview = nil

        let firstDecisionID = store.project!.decisions[0].id
        store.setDecisionIncluded(firstDecisionID, included: false)
        store.prepare()
        check(store.preview?.decisions.count == 1 && store.preview?.decisions.first?.title == "IPC")
        store.preview = nil

        let serialized = try String(contentsOf: history, encoding: .utf8)
        check(serialized.contains("Keep drafts on disk.") && serialized.contains("Follow up question"))
        check(!serialized.contains("data:image/jpeg"))

        let restored = ProjectStore(connection: connection, file: history, respond: { _, _ in
            preconditionFailure("Restoring must not send")
        })
        restored.open(folder)
        check(restored.project?.decisions.count == 2 && restored.discussion.messages.count == 4)

        check(restored.removeDecision(firstDecisionID, for: projectID))
        check(restored.project?.decisions.count == 1)
        restored.open(otherFolder)
        check(restored.projects.count == 2)
        check(restored.removeProject(projectID) && restored.projects.count == 1)

        // Legacy single-decision JSON migration
        let legacyJSON = """
        [{"id":"\(UUID().uuidString)","folder":"\(folder.path)","decision":{"text":"Legacy decision","savedAt":0}}]
        """
        let legacyFile = root.appendingPathComponent("legacy-projects.json")
        try legacyJSON.write(to: legacyFile, atomically: true, encoding: .utf8)
        let legacyStore = ProjectStore(connection: connection, file: legacyFile)
        check(legacyStore.projects.first?.decisions.count == 1)
        check(legacyStore.projects.first?.decisions.first?.text == "Legacy decision")

        // Standalone named project (no disk folder required)
        check(restored.createProject(named: "Trailmap"))
        check(restored.project?.name == "Trailmap" && restored.project?.folder == nil)
        let reloadedNamed = ProjectStore(connection: connection, file: history)
        check(reloadedNamed.projects.contains { $0.name == "Trailmap" && $0.folder == nil })
        print("PASS: Projects multiple decisions, named projects, persistence, deletion, legacy migration, and scope review")
    }

    @MainActor static func checkMemoryAndQuestionSets() async throws {
        let root = try shortTempDir("maie-memory")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("projects.json")
        let folder = root.appendingPathComponent("test-project")
        try LocalStorage.directory(folder)
        let connection = OpenAIConnection(loadSaved: false)
        connection.route = .openAIAPI
        connection.models = [ModelChoice(id: "test", name: "Synthetic")]
        connection.selectedModel = "test"
        let prefs = RoutingPreferenceStore(file: root.appendingPathComponent("routes.json"))
        var calls = 0
        let first = ProjectStore(connection: connection, file: file, routingPreferences: prefs) { _, _ in
            calls += 1
            return "Consider separating the scheduler."
        }
        first.open(folder)
        let projectID = first.project!.id
        first.setComposer("Explore scheduler boundaries later")
        first.pasteCheckpoint("Private attachment scheduler")
        first.requestSend()
        first.sendPreview()
        for _ in 0..<500 where first.isThinking { await Task.yield() }
        first.setComposer("Unsent")
        first.newDiscussion()
        check(first.discussion.composer == "Unsent" && !first.discussion.messages.isEmpty)
        first.setComposer("")
        first.newDiscussion()
        check(first.discussion.messages.isEmpty && first.project!.archives.count == 1)
        let local = first.memory(for: projectID)
        let archived = try local.messages(first.project!.archives[0])
        check(archived.count == 2 && archived[0].checkpoint.contains("Private attachment"))
        let knowledge = "## Active\nKeep ownership explicit.\n## Exploring\nDecouple routing.\n## Superseded\nOld strategy."
        check(first.saveMemory(knowledge, replacing: "", recall: false, for: projectID))
        let projects = ProjectStore(connection: connection, file: file, routingPreferences: prefs) { _, _ in
            calls += 1
            return "Reviewed."
        }
        let permission = try FileManager.default.attributesOfItem(atPath: local.document.path)[.posixPermissions] as? NSNumber
        check(permission?.intValue == 0o600)
        projects.setComposer("Explain the scheduler")
        projects.prepare()
        check(projects.preview?.context.contains("Explore scheduler") == false)
        let revised = knowledge.replacingOccurrences(of: "ownership", with: "state")
        check(projects.saveMemory(revised, replacing: knowledge, recall: true, for: projectID))
        check(try local.messages(projects.project!.archives.last!).first?.text == knowledge)
        projects.prepare()
        let context = projects.preview!.context
        check(context.contains("Explore scheduler") && context.contains("Decouple routing"))
        check(!context.contains("Private attachment") && !context.contains("Old strategy") && !context.contains("ownership"))
        let bolded = ProjectMemory.current("## **Active**\nKeep A.\n## **Superseded**\nOld B.\n## **Exploring**\nTry C.")
        check(bolded.contains("Keep A.") && bolded.contains("Try C.") && !bolded.contains("Old B."))
        let external = revised + "\n## Active\nExternal change"
        try external.write(to: local.document, atomically: true, encoding: .utf8)
        projects.sendPreview()
        check(calls == 1 && !projects.isThinking && !projects.error.isEmpty)
        check(!projects.saveMemory("Overwrite", replacing: revised, recall: true, for: projectID))
        check(try local.read() == external)
        projects.requestSend()
        check(projects.previewNeedsConfirmation)
        projects.sendPreview()
        for _ in 0..<500 where projects.isThinking { await Task.yield() }
        check(calls == 2 && projects.project!.messages.last?.memorySources?.contains("External change") == true)
        check(projects.createProject(named: "Unrelated"))
        projects.setComposer("Explain the scheduler")
        projects.prepare()
        check(projects.preview?.memoryContext == "")
        projects.select(projectID)
        print("PASS: Markdown, provenance, local recall, archive restart and external edits")

        var requests: [ModelPreview] = []
        let history = root.appendingPathComponent("history.json")
        let session = SessionStore(connection: connection, historyURL: history,
                                   persistDebounceMilliseconds: 0, routingPreferences: prefs) { preview, _ in
            requests.append(preview)
            if preview.action == .suggest { return #"{"kind":"proposal","text":"Only for Q2"}"# }
            return "Joint recommendation"
        }
        session.projectMemoryProvider = { path, query in
            guard let match = projects.projectMatching(folder: path) else { return "" }
            return projects.memoryContext(for: match, query: query)
        }
        func ingest(_ toolID: String, _ handle: MockHookHandle) throws {
            let questions: [[String: Any]] = (1...4).map { n in
                ["question": "\(toolID) scheduler \(n)?", "multiSelect": n == 4,
                 "options": [["label": "Option \(n)", "description": "Choice detail \(n)"],
                             ["label": "Other", "description": "Alternative"]]]
            }
            let payload: [String: Any] = ["hook_event_name": "PreToolUse", "tool_name": "AskUserQuestion",
                "session_id": "test-session", "tool_use_id": toolID, "cwd": folder.path,
                "tool_input": ["questions": questions]]
            let env = HookEnvelope(id: UUID(), runID: session.runID, pid: getpid(), created: Date(),
                                   timeout: 600, payload: try JSONSerialization.data(withJSONObject: payload))
            try session.ingest(env, handle: handle)
            session.selectRequest(env.id)
        }
        func settle() async {
            for _ in 0..<500 where !session.busySessionIDs.isEmpty { await Task.yield() }
        }
        let hook = MockHookHandle()
        try ingest("first", hook)
        session.setDraft("Page one draft")
        session.moveQuestion(1)
        session.requestModel(.discuss, starter: SessionStore.evaluateSetStarter)
        check(session.preview?.memoryContext == "")
        session.enableProjectDecisions(true)
        session.requestModel(.discuss)
        let payload = session.preview!.text
        for n in 1...4 { check(payload.contains("first scheduler \(n)?") && payload.contains("Choice detail \(n)")) }
        check(payload.contains("Q4 (multi-select)") && payload.contains("SELECTED QUESTION: Q2"))
        check(!payload.contains("Page one draft") && payload.contains("Explore scheduler"))
        session.sendPreview()
        await settle()
        check(requests.count == 1 && hook.decisions.isEmpty)
        session.moveQuestion(1)
        check(session.discussionMessages(for: session.activeRequest!).last?.text == "Joint recommendation")
        session.moveQuestion(-1)
        session.requestModel(.suggest)
        await settle()
        check(session.activeRequest?.proposal == "Only for Q2" && session.activeRequest?.draft == "")
        session.moveQuestion(1)
        session.setComposer("Compare again")
        session.prepare(.discuss)
        check(session.preview?.text.contains("Only for Q2") == false && session.activeRequest?.proposal == nil)
        check(session.preview?.text.contains("[Shared set discussion while Q2 was selected]\nJoint recommendation") == true &&
              session.preview?.text.contains("Earlier Claude question") == false)
        session.moveQuestion(-1)
        session.acceptProposal()
        check(session.activeRequest?.draft == "Only for Q2")
        try "## Active\nFresh guidance".write(to: local.document, atomically: true, encoding: .utf8)
        session.requestSecondOpinion()
        check(session.previewNeedsConfirmation && requests.count == 2)
        session.sendPreview()
        await settle()
        check(requests.count == 3 && requests.last?.secondOpinion == true)
        session.moveQuestion(1)
        session.setDraft("Third")
        session.moveQuestion(1)
        session.setDraft("Fourth")
        check(hook.decisions.isEmpty && session.canReviewAnswers && !session.canSubmit)
        session.beginAnswerReview()
        session.submit()
        check(hook.decisions.first?.answers?["first scheduler 2?"] == "Only for Q2")
        check(hook.decisions.first?.answers?["first scheduler 1?"] == "Page one draft")
        session.handleReceipt(HookReceipt(id: session.activeRequest!.bridgeID, submitted: true))
        try ingest("second", MockHookHandle())
        check(session.discussionMessages(for: session.activeRequest!).isEmpty)
        session.requestModel(.discuss, starter: SessionStore.evaluateSetStarter)
        check(session.previewNeedsConfirmation && session.preview?.text.contains("Joint recommendation") == false)
        check(requests.count == 3)
        check(projects.removeProject(projectID))
        check(!FileManager.default.fileExists(atPath: local.document.path))
        check(!FileManager.default.fileExists(atPath: local.directory.path))
        expectThrows("Archives must be removed with the project") { _ = try local.messages(first.project!.archives[0]) }
        print("PASS: Four-question shared evaluation, isolated proposals, scope review and exact final answers")
    }

    @MainActor static func checkArchiveRollover() async throws {
        let root = try shortTempDir("maie-roll")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("projects.json")
        let old = (0..<100).map { ProjectMessage(role: "user", text: "Turn \($0)") }
        let project = SavedProject(title: "Seed", messages: old)
        try LocalStorage.write([project], to: file)
        let connection = OpenAIConnection(loadSaved: false)
        connection.route = .openAIAPI
        connection.models = [ModelChoice(id: "test", name: "Synthetic")]
        connection.selectedModel = "test"
        let projects = ProjectStore(connection: connection, file: file,
                                    routingPreferences: RoutingPreferenceStore(file: root.appendingPathComponent("routes"))) { _, _ in "Reply" }
        projects.setComposer("Continue")
        projects.requestSend()
        check(projects.preview?.history.count == 12)
        projects.sendPreview()
        for _ in 0..<500 where projects.isThinking { await Task.yield() }
        let persisted = try LocalStorage.read([SavedProject].self, at: file)[0]
        check(persisted.messages.count == 12 && persisted.archives.count == 1)
        let archived = try projects.memory(for: project.id).messages(persisted.archives[0])
        check((archived + persisted.messages).prefix(100).map(\.id) == old.map(\.id))
        check(persisted.messages.last?.text == "Reply")
        print("PASS: Automatic rollover preserves earlier turns and active context")
    }

    @MainActor static func checkSessionDebouncedPersistenceAndStreaming() async throws {
        let root = try shortTempDir("maie-sess")
        defer { try? FileManager.default.removeItem(at: root) }
        let historyURL = root.appendingPathComponent("sessions.json")
        let connection = OpenAIConnection(loadSaved: false)
        connection.route = .openAIAPI
        connection.models = [ModelChoice(id: "test-model", name: "Test")]
        connection.selectedModel = "test-model"

        var sawStreamDuringFlight = ""
        var storeRef: SessionStore?
        let store = SessionStore(
            connection: connection,
            historyURL: historyURL,
            persistDebounceMilliseconds: 250,
            modelResponder: { preview, onDelta in
                onDelta("Live ")
                sawStreamDuringFlight = storeRef?.streamingReplies[preview.requestID] ?? ""
                onDelta("reply.")
                return "Live reply."
            }
        )
        storeRef = store

        let handle = MockHookHandle()
        let payload: [String: Any] = [
            "hook_event_name": "PreToolUse", "tool_name": "AskUserQuestion",
            "session_id": "s1", "tool_use_id": "t1", "cwd": "/tmp/alpha",
            "tool_input": ["questions": [["question": "Pick one?", "multiSelect": false,
                "options": [["label": "A", "description": "One"], ["label": "B", "description": "Two"]]]]]
        ]
        let env = HookEnvelope(id: UUID(), runID: store.runID, pid: getpid(), created: Date(), timeout: 60,
                               payload: try JSONSerialization.data(withJSONObject: payload))
        try store.ingest(env, handle: handle)
        let writesAfterIngest = store.persistWriteCount

        for i in 1...15 { store.setDraft("Typing \(i)") }
        check(store.persistWriteCount == writesAfterIngest, "Rapid typing must be debounced")
        store.flushPendingSave()
        check(store.persistWriteCount == writesAfterIngest + 1, "Flush writes once for all coalesced edits")

        store.setComposer("Explain A")
        store.requestModel(.discuss)
        check(store.previewNeedsConfirmation)
        store.sendPreview()
        for _ in 0..<200 where !store.busySessionIDs.isEmpty { await Task.yield() }
        check(sawStreamDuringFlight == "Live " && store.streamingReplies.isEmpty)
        check(store.activeSession?.discussionMessages.last?.text == "Live reply.")
        print("PASS: Session debounced persistence and live streaming")
    }

    @MainActor static func checkQuestionSetsSessionLabelsOptionRetentionAndBoundedHistory() async throws {
        let root = try shortTempDir("maie-qset")
        defer { try? FileManager.default.removeItem(at: root) }
        let connection = OpenAIConnection(loadSaved: false)
        connection.route = .openAIAPI
        connection.models = [ModelChoice(id: "gpt-6.1-sol", name: "GPT-6.1 Sol")]
        connection.selectedModel = "gpt-6.1-sol"

        let historyURL = root.appendingPathComponent("sessions.json")
        let store = SessionStore(connection: connection, historyURL: historyURL, persistDebounceMilliseconds: 0,
                                 modelResponder: { _, _ in preconditionFailure("Must not call model") })

        func makeEnv(_ session: String, _ tool: String, cwd: String = "/tmp/alpha", count: Int = 4) throws -> HookEnvelope {
            let questions: [[String: Any]] = (0..<count).map { i in
                ["question": "Q\(i + 1)?", "multiSelect": i == 1,
                 "options": [["label": "First", "description": "One"], ["label": "Second", "description": "Two"]]]
            }
            let payload: [String: Any] = ["hook_event_name": "PreToolUse", "tool_name": "AskUserQuestion",
                "session_id": session, "tool_use_id": tool, "cwd": cwd, "tool_input": ["questions": questions]]
            return HookEnvelope(id: UUID(), runID: store.runID, pid: getpid(), created: Date(), timeout: 1_800,
                                payload: try JSONSerialization.data(withJSONObject: payload))
        }

        let h1 = MockHookHandle(), h2 = MockHookHandle()
        let e1 = try makeEnv("s-alpha-1", "t1", cwd: "/tmp/alpha", count: 4)
        let e2 = try makeEnv("s-alpha-2", "t2", cwd: "/tmp/alpha", count: 1)
        try store.ingest(e1, handle: h1)
        try store.ingest(e2, handle: h2)

        check(store.questionNotice?.title == "alpha · Session 2")
        check(store.pendingQuestions.map(\.title) == ["alpha · Session 1", "alpha · Session 2"])

        let exact = "  \u{0394}\u{03BF}\u{03BA}\u{03B9}\u{03BC}\u{03AE}\n\"quotes\""
        store.setDraft(exact)
        store.choose(store.activeRequest!.options[0])
        check(store.activeRequest?.draft == "First" && store.activeRequest?.canRestoreDraft == true)
        store.restoreRetainedDraft()
        check(store.activeRequest?.draft == exact)

        store.moveQuestion(1)
        store.choose(store.activeRequest!.options[0])
        store.choose(store.activeRequest!.options[1])
        check(store.activeRequest?.draft == "First, Second")
        store.moveQuestion(1); store.setDraft("Third")
        store.moveQuestion(1); store.setDraft("Fourth")
        check(store.allAnswersReady && !store.canSubmit)
        store.beginAnswerReview()
        check(store.canSubmit)
        store.submit()
        check(h1.decisions.count == 1 && h1.decisions[0].answers?.count == 4 && h1.decisions[0].answers?["Q1?"] == exact)
        store.handleReceipt(HookReceipt(id: e1.id, submitted: true))
        check(store.activeGroup.allSatisfy { $0.status == .submitted })

        store.handleDisconnect(e2.id)
        check(store.pendingQuestions.isEmpty)

        let previous = try Data(contentsOf: historyURL)
        store.selectSession("s-alpha-2")
        store.setDraft(String(repeating: "x", count: LocalStorage.defaultReadLimit + 1))
        check(store.error.contains("Recent edits are not saved"))
        check(try Data(contentsOf: historyURL) == previous)
        store.setDraft("Recovered")
        check(store.error.isEmpty)
        print("PASS: Question sets, session labels, option retention, and bounded history")
    }

    @MainActor static func checkUnifiedWorkspaceAndProjectDecisionsInClaude() async throws {
        let root = try shortTempDir("maie-uni")
        let suite = "local.maie.unified-checks." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer {
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let repo = root.appendingPathComponent("sample-repo")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)

        let connection = OpenAIConnection(loadSaved: false)
        connection.route = .openAIAPI
        connection.models = [ModelChoice(id: "test-model", name: "Test")]
        connection.selectedModel = "test-model"

        let projectsFile = root.appendingPathComponent("projects.json")
        let projects = ProjectStore(connection: connection, file: projectsFile, preferences: prefs)
        check(projects.createProject(named: "Trailmap"))
        let projectID = projects.project!.id
        check(projects.project?.folder == nil)
        check(projects.linkFolder(repo, to: projectID))
        check(projects.projectMatching(folder: repo.path)?.id == projectID)
        // Relinking a folder-named project keeps its visible name; rename is explicit.
        let legacy = root.appendingPathComponent("legacy-name")
        let relinked = root.appendingPathComponent("sample-worktree")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: relinked, withIntermediateDirectories: true)
        projects.open(legacy)
        let legacyID = projects.project!.id
        check(projects.project?.name == "legacy-name" && projects.linkFolder(relinked, to: legacyID))
        check(projects.project?.name == "legacy-name" && projects.projectMatching(folder: relinked.path)?.id == legacyID)
        check(projects.renameProject(legacyID, to: "  Renamed  ") && projects.project?.name == "Renamed")
        check(!projects.renameProject(legacyID, to: " ") && projects.project?.name == "Renamed")
        projects.select(projectID)
        check(projects.saveDecision(title: "Transport", text: "Always use Unix sockets for local hooks.", for: projectID))

        // Restoring remembers last selected project
        let reopened = ProjectStore(connection: connection, file: projectsFile, preferences: prefs)
        check(reopened.projectID == projectID)

        // Opt-in project decisions inside Claude discussion: off by default, requires fresh confirmation when enabled
        var sends = 0
        let sessions = SessionStore(connection: connection, historyURL: root.appendingPathComponent("sessions.json"),
                                    persistDebounceMilliseconds: 0, modelResponder: { _, _ in sends += 1; return "OK" })
        sessions.projectDecisionsProvider = { folder in
            guard let project = projects.projectMatching(folder: folder) else { return [] }
            return projects.includedDecisions(for: project)
        }
        let payload: [String: Any] = [
            "hook_event_name": "PreToolUse", "tool_name": "AskUserQuestion",
            "session_id": "uni-s1", "tool_use_id": "uni-t1", "cwd": repo.path,
            "tool_input": ["questions": [["question": "Which IPC?", "multiSelect": false,
                "options": [["label": "Sockets", "description": "Fast"], ["label": "Files", "description": "Slow"]]]]]
        ]
        let env = HookEnvelope(id: UUID(), runID: sessions.runID, pid: getpid(), created: Date(), timeout: 60,
                               payload: try JSONSerialization.data(withJSONObject: payload))
        try sessions.ingest(env, handle: MockHookHandle())

        check(sessions.sessionsMatching(folder: repo.path).count == 1)
        check(sessions.pendingQuestionsMatching(folder: repo.path).count == 1)
        check(sessions.activeSession?.includesProjectDecisions == false)

        sessions.setComposer("Explain options")
        sessions.requestModel(.discuss)
        check(sessions.previewNeedsConfirmation)
        check(sessions.preview?.text.contains("Always use Unix sockets") == false,
              "Project decisions must not leak into Claude requests while toggle is off")
        sessions.sendPreview()
        for _ in 0..<200 where !sessions.busySessionIDs.isEmpty { await Task.yield() }
        check(sends == 1)

        // Turning on project decisions expands scope -> requires fresh confirmation and shows decision in preview
        sessions.enableProjectDecisions(true)
        sessions.setComposer("Apply our decision")
        sessions.requestModel(.discuss)
        check(sessions.previewNeedsConfirmation, "Enabling project decisions must require fresh confirmation")
        check(sessions.preview?.text.contains("Always use Unix sockets") == true)
        sessions.sendPreview()
        for _ in 0..<200 where !sessions.busySessionIDs.isEmpty { await Task.yield() }
        check(sends == 2)

        // Narrowing scope back off stays approved
        sessions.enableProjectDecisions(false)
        sessions.setComposer("Another follow up")
        sessions.requestModel(.discuss)
        check(sessions.preview == nil)
        for _ in 0..<200 where !sessions.busySessionIDs.isEmpty { await Task.yield() }
        check(sends == 3)
        print("PASS: Unified workspace, folder linking, and opt-in project decisions in Claude")
    }

    @MainActor static func checkRefreshLifecycle() async throws {
        let root = try shortTempDir("maie-ref")
        let previousRoot = ProcessInfo.processInfo.environment["MAIE_DATA_DIR"]
        setenv("MAIE_DATA_DIR", root.path, 1)
        let suite = "local.maie.refresh-checks." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite)!
        defer {
            preferences.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
            if let previousRoot { setenv("MAIE_DATA_DIR", previousRoot, 1) } else { unsetenv("MAIE_DATA_DIR") }
        }
        try LocalStorage.directory(root)
        let fixture = RefreshFixture()
        let account = ChatGPTAccount(clientID: "synthetic-client", subject: "synthetic-subject", email: "synthetic@example.invalid",
            accessToken: "synthetic-old", refreshToken: "synthetic-refresh", idToken: "", expiresAt: .distantPast, scopes: [])
        func connected() throws -> OpenAIConnection {
            fixture.credentials[account.clientID] = try JSONEncoder().encode(account)
            preferences.set(account.clientID, forKey: "maie.activeAccount")
            let connection = OpenAIConnection(preferences: preferences, services: fixture.services)
            connection.models = [ModelChoice(id: "test-model", name: "Test")]
            connection.selectedModel = "test-model"
            return connection
        }

        let connection = try connected()
        var question = SavedRequest(id: UUID(), toolUseID: "synthetic-tool", cwd: "/tmp/fictional-project", transcriptPath: nil,
            question: "A synthetic question", options: [], created: Date(), expiresAt: .distantPast)
        question.status = .inactive; question.composer = "A synthetic message"
        let history = root.appendingPathComponent("history.json")
        try LocalStorage.write([SavedSession(id: "synthetic-session", requests: [question])], to: history)
        var settled = false
        let store = SessionStore(connection: connection, historyURL: history, modelResponder: { _, _ in
            defer { settled = true }
            try await connection.loadModels()
            return "Synthetic response"
        })
        store.requestModel(.discuss); store.sendPreview()
        await fixture.waitForRefreshes(1)
        store.deleteSession("synthetic-session")
        await connection.signOut()
        let signedOutRevision = connection.authorizationRevision
        fixture.release()
        for _ in 0..<10_000 where !settled { await Task.yield() }
        check(settled && !connection.isConnected && fixture.credentials[account.clientID] == nil)
        check(connection.authorizationRevision == signedOutRevision)

        let other = try connected()
        let old = Task { try await other.loadModels() }
        await fixture.waitForRefreshes(2)
        other.useChatGPT()
        let newer = Task { try await other.loadModels() }
        await fixture.waitForRefreshes(3)
        fixture.release()
        do { try await old.value; preconditionFailure("Stale refresh installed") } catch is CancellationError {}
        let shared = Task { try await other.loadModels() }
        for _ in 0..<100 { await Task.yield() }
        check(fixture.refreshCount == 3)
        fixture.release()
        try await newer.value; try await shared.value
        let saved = try JSONDecoder().decode(ChatGPTAccount.self, from: fixture.credentials[account.clientID]!)
        check(saved.refreshToken == "synthetic-replacement" && fixture.modelCount == 2)

        // Remove account deletes credentials and removes account from saved list
        other.accounts = [AccountLabel(id: account.clientID, email: account.email, subject: account.subject)]
        other.selectedAccountID = account.clientID
        await other.removeAccount(account.clientID)
        check(other.accounts.isEmpty && !other.isConnected && fixture.credentials[account.clientID] == nil)
        print("PASS: Refresh lifecycle and account removal")
    }

    static func checkIdentityClaimsAndRSAKeyConversion() throws {
        let validClaims: [String: Any] = [
            "iss": OpenAIWire.issuer, "aud": "test-client", "sub": "test-subject",
            "nonce": "test-nonce", "exp": Date().timeIntervalSince1970 + 300
        ]
        try OpenAIWire.validateClaims(validClaims, clientID: "test-client", nonce: "test-nonce")
        for (key, value) in [("iss", "https://invalid.example"), ("aud", "other-client"), ("nonce", "wrong-nonce"), ("sub", "")] {
            var invalid = validClaims; invalid[key] = value
            expectThrows("Invalid claim accepted") { try OpenAIWire.validateClaims(invalid, clientID: "test-client", nonce: "test-nonce") }
        }
        var expired = validClaims; expired["exp"] = Date().timeIntervalSince1970 - 1
        expectThrows("Expired claim accepted") { try OpenAIWire.validateClaims(expired, clientID: "test-client", nonce: "test-nonce") }
        check(String(data: OpenAIWire.form(["test": "a+b&c=d\n"]), encoding: .utf8) == "test=a%2Bb%26c%3Dd%0A")

        let privateKey = SecKeyCreateRandomKey([
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: false]
        ] as CFDictionary, nil)!
        let publicKey = SecKeyCopyPublicKey(privateKey)!
        let exported = SecKeyCopyExternalRepresentation(publicKey, nil)! as Data
        var cursor = 0
        func readDER(_ expected: UInt8) -> Data {
            check(exported[cursor] == expected); cursor += 1
            var length = Int(exported[cursor]); cursor += 1
            if length & 0x80 != 0 {
                let count = length & 0x7f; length = 0
                for _ in 0..<count { length = (length << 8) | Int(exported[cursor]); cursor += 1 }
            }
            let start = cursor
            if expected != 0x30 { cursor += length }
            return exported.subdata(in: start..<(start + length))
        }
        _ = readDER(0x30)
        let modulus = readDER(0x02), exponent = readDER(0x02)
        let rebuilt = try OpenAIWire.rsaKey(modulus: modulus, exponent: exponent)
        let signedText = Data("Synthetic identity signature".utf8)
        let signature = SecKeyCreateSignature(privateKey, .rsaSignatureMessagePKCS1v15SHA256, signedText as CFData, nil)!
        check(SecKeyVerifySignature(rebuilt, .rsaSignatureMessagePKCS1v15SHA256, signedText as CFData, signature, nil))
        check(!SecKeyVerifySignature(rebuilt, .rsaSignatureMessagePKCS1v15SHA256, Data("Tampered".utf8) as CFData, signature, nil))
        print("PASS: OIDC claims and RSA JWKS verification")
    }

    @MainActor static func checkOAuthCallbackCancellation() async throws {
        let cancelled = OAuthCallback()
        cancelled.cancel()
        do { try await cancelled.start(); preconditionFailure("Cancelled callback started") } catch is CancellationError {}
        var opened = false
        do { _ = try await cancelled.wait { opened = true }; preconditionFailure("Cancelled callback waited") } catch is CancellationError {}
        check(!opened)

        let waiting = OAuthCallback()
        let task = Task { try await waiting.wait() }
        await Task.yield()
        task.cancel()
        do { _ = try await task.value; preconditionFailure("Cancelled wait did not settle") } catch is CancellationError {}
        print("PASS: OAuth callback cancellation")
    }

    @MainActor static func checkUnixSocketBridgeEndToEnd() async throws {
        let root = try shortTempDir("maie-sock")
        let previousRoot = ProcessInfo.processInfo.environment["MAIE_DATA_DIR"]
        setenv("MAIE_DATA_DIR", root.path, 1)
        defer {
            try? FileManager.default.removeItem(at: root)
            if let previousRoot { setenv("MAIE_DATA_DIR", previousRoot, 1) } else { unsetenv("MAIE_DATA_DIR") }
        }
        let connection = OpenAIConnection(loadSaved: false)
        let store = SessionStore(connection: connection, historyURL: root.appendingPathComponent("sessions.json"))
        try store.start(bindSocket: true)
        defer { store.stop() }

        let payload: [String: Any] = [
            "hook_event_name": "PreToolUse", "tool_name": "AskUserQuestion",
            "session_id": "sock-session", "tool_use_id": "sock-tool", "cwd": "/tmp/sock-proj",
            "tool_input": ["unknown": true, "questions": [["question": "Choose transport?", "multiSelect": false,
                "options": [["label": "Socket", "description": "Fast"], ["label": "File", "description": "Slow"]]]]]
        ]
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let socketURL = HookFiles.socketURL

        let clientTask = Task.detached { () throws -> [String: Any] in
            let res = try HookBridgeClient.wait(payload: payloadData, timeout: 10, socketURL: socketURL)
            res.sendReceipt(submitted: true)
            return res.output
        }

        for _ in 0..<200 where store.activeRequest == nil {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        check(store.activeRequest != nil, "Socket bridge did not deliver request")
        store.setDraft("Socket")
        store.submit()

        let output = try await clientTask.value
        let specific = output["hookSpecificOutput"] as? [String: Any]
        check(specific?["permissionDecision"] as? String == "allow")
        let updated = specific?["updatedInput"] as? [String: Any]
        check((updated?["answers"] as? [String: String])?["Choose transport?"] == "Socket")
        check(updated?["unknown"] as? Bool == true)

        for _ in 0..<200 where store.activeRequest?.status != .submitted {
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        check(store.activeRequest?.status == .submitted)
        print("PASS: Unix domain socket bridge end-to-end")
    }
}
