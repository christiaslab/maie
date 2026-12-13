# Architecture

Maie is a zero-dependency native SwiftUI/AppKit macOS app and command-line hook
helper organized as a Swift Package (`Package.swift`). Python handles hook setup
and offline process/skill checks.

## Request flow (Claude Code hook)

1. Claude Code invokes `maie-hook` before `AskUserQuestion`.
2. `maie-hook` validates one to four questions and connects to Maie's local
   Unix domain socket (`bridge/s`, `0600` inside `0700` directory, falling back
   to a per-user `/tmp/maie-u<uid>/` hash path when `sun_path` would exceed
   macOS's 104-byte limit).
3. If Maie is not listening, `maie-hook` returns `{}` immediately so Claude Code
   shows its own prompt.
4. Maie verifies peer UID (`getpeereid`) and peer PID (`LOCAL_PEERPID`) via the
   macOS kernel, holds the connection open with event-driven `DispatchSourceRead`
   monitoring (zero idle disk writes or polling timers), and keeps discussion,
   model proposals, and the human draft distinct.
5. Only **Send to Claude** writes a `HookDecision` back over that connection.
   Sets require a final review and are submitted together.
6. `maie-hook` checks session, request, tool-use IDs, parent process, and the
   continuous-clock deadline before writing the approved answer to stdout, then
   sends a `HookReceipt` back over the socket.

The helper waits up to 30 minutes (host timeout: 1,830 seconds). Cancellation,
expiry, server disconnect, and invalid input deny the request without
authorizing any answer. Denials direct Claude to ask again and reject generic
follow-ups as approval. Restart preserves history and marks old waiting sets
inactive.

Answer keys must match the original question text exactly, so duplicate
questions are rejected. Multi-select is a strict JSON boolean, defaulting to
false when omitted. Selected labels are joined with commas, and the editable
draft remains authoritative. Unknown fields in the original tool input survive.

## Model requests and providers

Maie supports five explicit routes via `BillingRoute` (`OpenRouter`, `ChatGPT
plan`, `OpenAI API`, `Anthropic API`, and `Local / custom`). Errors never fall
back to another route or billing method. Restart defaults to the ChatGPT route
so paid API keys require explicit activation.

The selected model answers every request. Automatic `Fast` / `Architect` role
selection (`autoRoleRouting`) is off and not offered in the UI. `TaskRouter`
still classifies the prompt locally (zero network cost) to highlight
`Second opinion recommended` when a `Challenger` critique from a distinct
model family is worthwhile. `Challenger` never runs automatically — it requires an explicit click on **Second
opinion**.

Discussion requests stream Server-Sent Events (SSE) deltas live into the UI and
commit the final message only on a completed stream. Structured **Suggest
answer** requests stay buffered until JSON schema validation succeeds. Replies render as native static SwiftUI Markdown blocks (headings, lists, blockquotes,
tables via `MarkdownBlock.table`, and code blocks) with all inline links stripped
inert and no WebView. OpenRouter's model parser excludes non-text output
endpoints (such as audio/music models) and supports 1-click **Free / Balanced / Best**
role presets. The app gives models no tools or arbitrary access to project files;
only user-pinned `.md` files (up to 3, bounded to 12 KiB each) are read when
explicitly included.

A Claude question set shares discussion by session, folder and bridge ID.
The model sees all questions and options and only the selected draft.
Proposals stay request-local. A new set requires fresh scope review.
Claude discussion includes up to
24 recent Maie messages, and up to three prior submitted answers. Optional
Claude history reads only matching canonical user/assistant text from the last
256 KiB of the transcript, with a 12,000-character excerpt. Optional project
context (off by default) includes the folder-matched project's Architecture
Brief, pinned `.md` docs, project memory and saved decisions, requiring fresh scope
confirmation when enabled or edited.

Project discussion confirms the first send per project/app run, any change to
included decisions, brief, pinned docs, or connection/billing, and **every**
message carrying a new screenshot or note. Plain-text follow-ups within an
approved scope send directly (with an explicit preview button always available).
Payloads include the project name, brief, pinned doc excerpts, selected saved
decisions, up to 12 bounded messages (UTF-8 safe 6,000-byte truncation), and the
current prompt with any attached note or in-memory resized JPEG screenshot.
Project discussion has no path to Claude tool approval and never auto-saves
decisions.

## Project memory

Each project owns a private Markdown file and immutable chat segments.
A new chat archives sent messages before clearing the editor. Above 100
messages or 512 KB of content, the latest 12 messages stay active and the
rest move into a segment. Project metadata references these files by UUID.
In-app memory edits archive the previous version. The Superseded section
and earlier revisions stay out of current memory. Recall is not offered in
the UI. When a stored project enables it, local keyword matching considers older project messages and the last 20 chat segments,
returning up to three short excerpts with source IDs. A fresh chat can use
the last exchange for continuity. Attachments are excluded from recall.
Scope digests cover the selected text and are rechecked before sending.
No model runs in the background.

## Local state and limits

Keychain stores OAuth tokens and optional API keys. Private application-support
JSON (`0700` directories, `0600` files) stores account labels, an opaque host
ID, Claude history and drafts (`sessions.json`), and `projects.json` with
canonical folder paths, multiple titled decisions per folder, and local project
discussions (never storing screenshot image bytes on disk).

Rapid typing in Claude drafts and composers is debounced (400 ms) and flushed
immediately on submit, cancel, window hide, app deactivate, or quit. The
read/write cap for history and projects is 8,000,000 bytes with atomic
replacement preserving the previous file on overflow.

## Presentation

Arrivals leave the current editor and window focus in place. The notice and
menu-bar leaf offer explicit navigation to live questions. A background banner
uses `osascript` with only the session label and question count passed as
arguments. Hiding the window leaves requests live; quitting closes the socket
and stops the bridge. Motion respects the system reduced-motion preference.

## Source map

| Area | Source |
| --- | --- |
| Package manifest | `Package.swift` |
| Core storage, guidance & routing | `Sources/MaieCore/LocalStorage.swift`, `DiscussionGuidance.swift`, `TaskRouter.swift` |
| Hook protocol & Unix socket bridge | `Sources/MaieCore/HookCore.swift`, `HookTransport.swift`, `Sources/MaieHook/HookMain.swift` |
| Provider routes, models & wire formats | `Sources/MaieCore/ProviderModels.swift`, `ProviderWire.swift` (request building and stream reading per route), `OpenAIWire.swift` (OpenAI requests, OAuth and ID-token checks) |
| Connection state & credentials | `Sources/MaieCore/ProviderConnection.swift` |
| Claude sessions & project decisions | `Sources/MaieCore/SessionModel.swift`, `ProjectStore.swift`, `QuestionNotifier.swift` |
| Native macOS UI | `Sources/MaieApp/MaieApp.swift`, `MainView.swift`, `ProjectDiscussionView.swift`, `ConnectionView.swift`, `MarkdownView.swift`, `Theme.swift` |
| Discussion guidance skills | [Five reviewed skill bodies](../skills/README.md), compiled into Swift by `prototype/generate-guidance.py` |
| CI & releases | `.github/workflows/checks.yml`, `release.yml` (tag `v*` publishes an unsigned zip), `codeql.yml` (weekly) |
| Build, setup & checks | `prototype/build.sh`, `prototype/setup-hook.py`, `Tests/MaieChecks/MaieChecks.swift`, `prototype/BridgeChecks.py`, `prototype/SetupHookChecks.py`, `prototype/SkillChecks.py` |
