# Security

Maie is an early local macOS prototype. The current source preview is the
supported version. Review changes before building or enabling its hook.

## Data and trust boundaries

- OAuth belongs to Maie's own registration. The callback listens on IPv4 loopback
  only and validates state, PKCE and nonce. Identity uses the issuer's RS256 JWKS
  and checks issuer, audience, subject and expiry.
- Connection changes invalidate pending refreshes. A late result cannot install
  credentials after sign-out or replace a newer connection.
- Tokens and optional API keys are in macOS Keychain. No other app's credentials
  are read. Requests use the fixed OpenAI HTTPS endpoints.
- Project text is sent only after an explicit model action. The initial
  confirmation shows connection and data scope. New scope requires confirmation.
  Model/effort are visible; API billing never activates as a fallback.
- Project discussions review each send. Selecting a folder does not read its
  contents. Maie reads the clipboard only when asked to paste an attachment.
  Pasted screenshots are re-encoded in memory and sent only with the request
  that shows their preview. Project conversations and attachments are not
  written to disk by Maie.
- Questions, transcripts and model replies are untrusted text. Maie offers no
  model tools, command execution or active web rendering.
- The three reviewed skills are compiled from fixed repo paths during build.
  Their bodies are escaped as literal strings, with no runtime skill execution
  or loading of external agent configuration.
- The helper binds decisions to the originating session/request, validates the
  original tool input and rechecks lifetime before returning an approved answer.
  Every answer in a question set must match an original question; partial sets
  are rejected. All pages share one deadline and receipt. Cancellation, transport
  loss and expiry do not synthesize an answer. When Maie is not running, the
  helper returns no decision and Claude Code shows the question itself; denies
  remain for cancellation, expiry, disconnection and invalid requests. Every
  deny reason states that the human did not see or answer the question, that no
  option (including a recommended one) is chosen, and that a later generic reply
  such as "continue" is not an answer; Claude must ask again. An earlier deny
  text left this unsaid and a stopped turn was later resumed as if the question
  were approved.
- Local JSON uses a private directory and restricted files, bounded reads and
  atomic replacement. Restored pending requests are inactive.
- The macOS banner carries only the session label and a count, passed to
  osascript as arguments and never interpolated into script text.

## Practical limits

This is a development build, without an App Sandbox entitlement, Developer ID
distribution signing or notarization. Build it from reviewed source; this release
does not provide a supported downloadable application installer.

Maie trusts the logged-in macOS user and their project settings. Malware running
as that user, a compromised OS, malicious changes to the installed helper, and
external backup retention are outside its protection boundary.

Conversation JSON and saved project decisions are not encrypted by Maie.
Context, questions and drafts can contain sensitive material; inspect what is
included before sending. OpenAI
requests set store=false, which is not a promise of zero provider-side retention.
Deleting a session removes Maie's local record, not remote data or backups.

ChatGPT eligibility and limits depend on the account. Optional API-key billing
is separate. Remote revocation can fail; the app reports an unconfirmed result
and points to provider settings. Old oversized local history requires manual
recovery rather than silent truncation.

## Reporting a vulnerability

Do not include credentials, real conversations or exploit details in a public
issue. Use the repository's private vulnerability reporting if it is enabled;
otherwise ask the maintainer for a private reporting channel without disclosing
the vulnerability publicly.

## Validation scope

Offline checks exercise identity claim rejection and synthetic RSA verification,
session isolation, stale-snapshot rejection, exact answers, incomplete streams,
storage limits, cancellation and setup preservation. Local live evaluations also
covered ChatGPT inference and the Claude question/answer loop. See
docs/VALIDATION.md for the distinction between checked and untested paths.
These checks are not a comprehensive security audit.
