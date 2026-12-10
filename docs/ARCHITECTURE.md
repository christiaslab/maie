# Architecture

Maie is a native SwiftUI/AppKit macOS app with a small command-line hook helper.
Python handles setup and offline checks. The app has no third-party runtime
packages.

## Request flow

1. Claude Code invokes the helper before `AskUserQuestion`.
2. The helper validates one to four questions and writes a per-request packet
   in Maie's private application-support directory.
3. Maie keeps the discussion, model proposal and human draft distinct.
4. Only **Send to Claude** returns approved answers. Sets require a final review
   and are submitted together.

Session, request, tool-use and app-run IDs bind the answer. The helper checks
the parent process, heartbeat and continuous-clock deadline before returning
it. A set shares one deadline and receipt. Its pages have distinct local IDs,
drafts, composers, proposals and discussions.

The helper waits up to 30 minutes. The host timeout is 1,830 seconds. Without
a recent service lease, the helper returns no decision and Claude uses its
own prompt. Cancellation, expiry, disconnection and invalid input deny the
request without authorizing any answer. Denials direct Claude to ask again and
reject generic follow-ups as approval. A competing hook can still block a
returned answer. Restart preserves history and marks old waiting sets inactive.

Answer keys must match the original question text exactly, so duplicate
questions are rejected. Multi-select is a strict JSON boolean, defaulting to
false when omitted. Selected labels are joined with commas, and the editable
draft remains authoritative. Unknown fields in the original tool input survive.
Optional group fields keep older single-question history readable.

## Model requests

Claude discussion includes the current question and options, the draft, up to
24 recent Maie messages and up to three prior submitted answers. Optional
Claude history reads only matching canonical user/assistant text from the last
256 KiB of the transcript, with a 12,000-character excerpt.

The first Claude model action per session and app run confirms connection and
data scope. A different account, billing route, session or newly included
transcript source requires confirmation. Model and effort changes invalidate
an open preview. Sending rechecks the snapshot and the connection revision
around token refresh. Old refreshes and model tasks cannot overwrite or clear
their replacements.

Project discussion previews every send through the same Responses transport.
The payload includes the folder name, the optional user-saved decision, up to
12 bounded messages, and the current prompt with any pasted checkpoint or
screenshot. The image is resized and re-encoded in memory for that send.
Project discussion has no path to Claude tool approval.

**Suggest answer** requests a structured proposal or clarification. The latest
draft takes precedence over earlier preferences. Replies use native inline
Markdown with inert links. The app gives models no tools or access to project
files.

## Local state and limits

Keychain stores OAuth tokens and optional API keys. Private application-support
JSON stores account labels, an opaque host ID, Claude history and drafts, and
`projects.json` with the canonical folder path and one editable decision per
folder. Permissions are `0700` for directories and `0600` for files. Project
discussions and attachments stay in memory.

The read/write cap for history and projects is 8,000,000 bytes. Atomic
replacement preserves the previous file when a write exceeds the cap. Model
text is bounded to 256 KiB, answers to Claude to 8 KiB each, original bridge
input to 64 KiB, and decision packets to 512 KiB.

## Presentation

Arrivals leave the current editor and window focus in place. The notice and
menu-bar leaf offer explicit navigation to live questions. A background banner
uses `osascript` with only the session label and question count passed as
arguments. Hiding the window leaves requests live. Quitting stops the bridge.
Motion respects the system reduced-motion preference.

## Source map

| Area | Source |
| --- | --- |
| App, window and notifications | `prototype/PrototypeApp.swift`, `QuestionNotifier.swift` |
| Claude sessions and drafting | `prototype/SessionModel.swift`, `PrototypeView.swift` |
| Project discussion and decisions | `prototype/ProjectStore.swift`, `ProjectDiscussionView.swift` |
| Connection, transport and storage | `prototype/OpenAIConnection.swift`, `ConnectionView.swift`, `LocalStorage.swift` |
| Claude hook and setup | `prototype/HookMain.swift`, `HookTransport.swift`, `setup-hook.py`, `spike/HookCore.swift` |
| Discussion guidance | [Three reviewed skill bodies](../skills/README.md), compiled into Swift by `prototype/generate-guidance.py` |
| Build and checks | `prototype/build.sh`, `ModelChecks.swift`, `BridgeChecks.py`, `SetupHookChecks.py`, `SkillChecks.py` |
