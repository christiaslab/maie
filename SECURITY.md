# Security

Maie is a local macOS source build. Development and release builds lack an App
Sandbox entitlement, Developer ID signing and notarization. Maie trusts the
logged-in user and their project settings. Malware running as that user, a
compromised OS, a modified helper and external backups are outside this
boundary.

## Credentials and outbound data

- Maie uses its own OpenAI OAuth registration. Its IPv4 loopback callback
  checks state, PKCE and nonce. The app verifies the issuer's RS256 signature
  and validates issuer, audience, subject and expiry. Tokens and optional API
  keys from earlier versions remain in macOS Keychain. The app uses the
  ChatGPT plan only. Account changes invalidate refreshes and previews.
- A model request needs an explicit action. Project discussion confirms the
  first send, changes to the model, reasoning effort or included context, and
  every message with a new screenshot, checkpoint or Herdr excerpt. Claude
  discussion confirms the first send and new data scopes. The request boundary
  rejects paid API routes.
- Selecting a project folder records its path. Maie reads attachments from the
  clipboard or drag-and-drop on request. Screenshots are re-encoded in memory
  and sent only with the reviewed message (never persisted to disk). Model
  inputs and replies are data. The app gives models no tools, command execution
  or active web rendering, and strips all links from rendered Markdown.
- OpenAI requests set `store: false`. Provider-side retention and remote
  revocation depend on the provider. Maie reports an unconfirmed revocation.

## Herdr and local session identity

The optional project hooks record identity metadata under `SessionBindings/`
even while Maie is closed. A missed end event can leave a local record. Maie
checks the process start time and requires an exact match to the selected
terminal and folder. A pin in `projects.json` includes local IDs and the
transcript path. Reading an excerpt requires an explicit action. Maie accepts
only a regular, single-link file owned by the user under
`~/.claude/projects/<directory>/<session UUID>.jsonl`, with no symlink
components. The raw excerpt stays in memory. The source label and any text
quoted by the model can persist in conversation history and future context.

## Local data and Claude approvals

Project paths, decisions, and discussions (text only, no screenshots), plus
Claude history, drafts and transcript excerpts, are stored in
application-support JSON with `0700`/`0600` permissions and atomic replacement.
Under `Projects/<project UUID>/`, Maie stores editable `Memory.md` and private
JSON archives of earlier project chats and in-app memory revisions. Personal
notes (`preferences.md`, `personality.md`) default to private `Profile/` with
revisions in `ProfileHistory/`. When a user selects a dedicated local Markdown
folder, Maie pins its device and inode, opens it with `O_NOFOLLOW_ANY`, never
enumerates its contents, never migrates existing notes automatically, and
reads or writes only regular, single-link, user-owned UTF-8 files without NUL
bytes (`preferences.md`, `personality.md` up to 8 KiB; `project-<UUID>.md` up
to 16 KiB). General memory, chat history and revisions never enter the synced
folder, and portable editors warn locally on obvious secret patterns. Writes
recheck exact snapshots (distinguishing empty from missing files) with atomic
`RENAME_EXCL`/`RENAME_SWAP` operations so external edits are preserved.

Only direct keyboard edits in the composer (no paste, attachments, model
replies or quoted data) can propose a narrow managed answer-length preference
update, which requires explicit **Send & save**, runs only after reply
completion and snapshot recheck, never rewrites custom variants or
`## Superseded`, and preserves external edits on conflict or **Undo**.
Messages can contain copies of the memory supplied with replies. Editing the
current file does not redact historical copies. Recall, not offered in the UI,
sends up to three reviewable excerpts from project chat text when a stored
project enables it. Each new selection requires review.
Maie does not encrypt these local files. Local deletion leaves provider records and
external backups outside its scope.

Only **Send to Claude** can approve exact answers for the originating live tool
call. The hook helper communicates over a `0600` Unix domain socket inside a
`0700` directory; Maie verifies the peer's effective UID (`getpeereid`) and PID
(`LOCAL_PEERPID`) via the kernel. The helper checks identity, parent process,
socket liveness and continuous-clock expiry. Restarted requests stay inactive.
A denial leaves the question unanswered and directs Claude to ask again. A
generic reply such as “continue” cannot authorize any option. See
[architecture](docs/ARCHITECTURE.md#request-flow-claude-code-hook).

## Report a vulnerability

Use [private vulnerability reporting](https://github.com/christiaslab/maie/security/advisories/new). Keep credentials, actual conversations and exploit details
out of public issues. [Validation](docs/VALIDATION.md) records the scope of the
offline and live checks.
