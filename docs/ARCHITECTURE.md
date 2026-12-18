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

## Herdr session evidence

The optional project-local `SessionStart` and `SessionEnd` handlers run
`exec maie-hook --session` with the installed helper's absolute path. This mode
records the parent PID, kernel start time, session UUID, directory, transcript
path and a fresh generation in private storage. An end event removes the
matching binding. No question socket or answer participates in this mode.

A pin joins a single local `herdr-core get <address> --json` result to the
registered foreground process and linked folder. Terminal creation time and
both PIDs are part of the pin. The app checks identity before and after each
bounded transcript read, including the read just before a request or auth
retry. The last 256 KiB yield up to four recent and two earlier matching
user/assistant text records. Each message contributes at most 2 KB. The tail
digest and selected evidence must still match at send time. Restart restores
only the pin. No polling, screen reading, automatic substitution or terminal
input occurs.

## Model requests and providers

The app offers the ChatGPT plan only. The request boundary rejects other
billing routes. Earlier wire adapters and routing tests remain for compatibility.
The account model list supplies eligible models and reasoning levels. A missing
saved model requires a fresh selection. The app has no role picker or
automatic second opinion.

Discussion requests stream Server-Sent Events (SSE) deltas live into the UI and
commit the final message only on a completed stream. Structured **Suggest
answer** requests stay buffered until JSON schema validation succeeds. Replies render as native static SwiftUI Markdown blocks (headings, lists, blockquotes,
tables via `MarkdownBlock.table`, and code blocks) with all inline links stripped
inert and no WebView. A completed project response can offer one fenced
prompt for the clipboard. The app gives models no tools or arbitrary file
access. Pinned Markdown files are bounded to three files of 12 KiB each.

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
included decisions, brief, pinned docs, model, effort or connection, and
**every** message carrying a screenshot, note or session excerpt. Plain-text follow-ups within an
approved scope send directly (with an explicit preview button always available).
Payloads include the project name, brief, pinned doc excerpts, selected saved
decisions, up to 12 bounded messages (UTF-8 safe 6,000-byte truncation), and the
current prompt with any attached note or in-memory resized JPEG screenshot.
Project discussion has no path to Claude tool approval and never auto-saves
decisions.

## Personalization and project memory

Personalization (`PersonalMemory`) maintains `preferences.md` and
`personality.md` (8 KiB each) shared across General and project chats, never
supplied to Claude question hooks. Each project and General also have separate
project memory (16 KiB) and immutable private chat segments. General is
identified independently of its name, and General memory always stays in
private app storage.

By default, notes live privately under `Profile/` and
`Projects/<project UUID>/Memory.md`. Users may optionally select a dedicated
local Markdown folder (`MarkdownFolder`, pinned by device and inode, opened
with `O_NOFOLLOW_ANY` and never enumerated) where Maie accesses only
`preferences.md`, `personality.md` and `project-<project UUID>.md` for named
projects. Switching folders performs no automatic migration, and disconnecting
restores private notes. Revision archives (`ProfileHistory/` up to 50 entries
and per-project revision JSON files) and chat segments stay in private storage.

Optional onboarding interviews (`MemoryDraft.swift`) and bounded `.md` handoff
imports always produce editable drafts. Handoff and project interview imports
merge `## Active`, `## Exploring` and `## Superseded` sections without
duplicating headings (respecting fenced code blocks and placing unheaded
handoff text under `## Exploring`). Both personal and project editors hold
typed snapshots (`PersonalDraft`, `ProjectMemoryDraft`) that distinguish
missing files from empty files and bind folder identity; writes verify exact
bytes with atomic `RENAME_EXCL` / `RENAME_SWAP` operations and surface
conflicts for review without discarding drafts or external edits.

A narrow local parser (`PreferenceChange`) recognizes direct English and Greek
answer-length corrections only when the composer contains single-keystroke
keyboard edits (no Command/Control shortcuts, paste, programmatic input, or
attachments). General targets `preferences.md`; named projects target their own
project memory. The preview offers **Send only** or **Send & save**, applies
only after a completed reply and full snapshot recheck, never rewrites
human-authored variants or `## Superseded`, and offers **Undo** (removing a
newly created file or restoring prior bytes only if untouched on disk).

Above 100 messages or 512 KB of content, the latest 12 messages stay active and
the rest move into a segment. Project metadata references these files by UUID.
In-app memory edits archive the previous non-empty version. The `## Superseded`
section (including fenced code blocks inside it) and earlier revisions stay out
of current memory. Recall is not offered in the UI. When a stored project
enables it, local keyword matching considers older project messages and the
last 20 chat segments, returning up to three short excerpts with source IDs. A
fresh chat can use the last exchange for continuity. Attachments are excluded
from recall. Scope digests cover the selected text and are rechecked before
sending. No model runs in the background.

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
| Claude sessions, Herdr & project memory | `Sources/MaieCore/SessionModel.swift`, `SessionRegistry.swift`, `Herdr.swift`, `ProjectStore.swift`, `ProjectMemory.swift`, `PersonalMemory.swift`, `MarkdownFolder.swift`, `MemoryDraft.swift`, `PreferenceChange.swift`, `QuestionNotifier.swift` |
| Native macOS UI | `Sources/MaieApp/MaieApp.swift`, `MainView.swift`, `ProjectDiscussionView.swift`, `ProjectMemoryView.swift`, `PersonalMemoryView.swift`, `MemoryInterviewView.swift`, `SessionBar.swift`, `ConnectionView.swift`, `MarkdownView.swift`, `Theme.swift` |
| Discussion guidance skills | [Five reviewed skill bodies](../skills/README.md), compiled into Swift by `prototype/generate-guidance.py` |
| CI & releases | `.github/workflows/checks.yml`, `release.yml` (tag `v*` publishes an unsigned zip), `codeql.yml` (weekly) |
| Build, setup & checks | `prototype/build.sh`, `prototype/setup-hook.py`, `Tests/MaieChecks/MaieChecks.swift`, `Tests/MaieChecks/MemoryChecks.swift`, `Tests/MaieChecks/HerdrChecks.swift`, `prototype/BridgeChecks.py`, `prototype/SetupHookChecks.py`, `prototype/SkillChecks.py` |
