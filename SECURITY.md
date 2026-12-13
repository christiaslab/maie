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
  keys (OpenRouter, OpenAI, Anthropic, or local/custom endpoints) are stored in
  macOS Keychain. Account or route changes invalidate pending refreshes and
  previews.
- Custom OpenAI-compatible endpoints require HTTPS for remote hosts; plain HTTP
  is accepted only for loopback (`localhost`, `127.0.0.1`, `::1`).
- A model request needs an explicit action. Project discussion confirms the
  first send, any route/decision change, and every message with a new
  screenshot or checkpoint. Claude discussion confirms the first send and new
  data scopes. Model, effort, provider and billing route are visible. Paid API
  billing requires explicit activation and never triggers via fallback.
- Selecting a project folder records its path. Maie reads attachments from the
  clipboard or drag-and-drop on request. Screenshots are re-encoded in memory
  and sent only with the reviewed message (never persisted to disk). Model
  inputs and replies are data. The app gives models no tools, command execution
  or active web rendering, and strips all links from rendered Markdown.
- OpenAI requests set `store: false`. Provider-side retention and remote
  revocation depend on the provider. Maie reports an unconfirmed revocation.

## Local data and Claude approvals

Project paths, decisions, and discussions (text only, no screenshots), plus
Claude history, drafts and transcript excerpts, are stored in
application-support JSON with `0700`/`0600` permissions and atomic replacement.
Under `Projects/<project UUID>/`, Maie stores editable `Memory.md` and private
JSON archives of earlier project chats and in-app memory revisions. Messages
can contain copies of the memory supplied with replies. Editing the current
file does not redact historical copies. Recall, not offered in the UI,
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
