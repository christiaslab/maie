# Security

Maie is a local macOS source prototype. The development build lacks an App
Sandbox entitlement, Developer ID signing and notarization. Maie trusts the
logged-in user and their project settings. Malware running as that user, a
compromised OS, a modified helper and external backups are outside this boundary.

## Credentials and outbound data

- Maie uses its own OAuth registration. Its IPv4 loopback callback checks state,
  PKCE and nonce. The app verifies the issuer's RS256 signature and validates
  issuer, audience, subject and expiry. Tokens and optional API keys are stored
  in Keychain. Account changes invalidate pending refreshes.
- A model request needs an explicit action. Project discussion previews every
  send. Claude discussion confirms the first send and new data scopes. The
  model, effort and billing route are visible. API billing requires activation.
- Selecting a project folder records its path. Maie reads attachments from the
  clipboard on request. Screenshots are re-encoded in memory and sent only with
  the reviewed message. Model inputs and replies are data. The app gives the
  model no tools, command execution or active web rendering.
- OpenAI requests set `store: false`. Provider-side retention and remote
  revocation depend on the provider. Maie reports an unconfirmed revocation.

## Local data and Claude approvals

Project paths and decisions, and Claude history, drafts and transcript excerpts,
are stored in application-support JSON with restricted permissions and atomic
replacement. Maie does not encrypt this JSON. Project discussions and attachments
stay in memory. Local deletion leaves provider records and external backups
outside its scope.

Only **Send to Claude** can approve exact answers for the originating live tool
call. The helper checks identity, parent process, heartbeat and continuous-clock
expiry. Restarted requests stay inactive. A denial leaves the question
unanswered and directs Claude to ask again. A generic reply such as “continue”
cannot authorize any option. See [architecture](docs/ARCHITECTURE.md#request-flow).

## Report a vulnerability

Use private vulnerability reporting if available, or ask the maintainer for a
private channel. Keep credentials, actual conversations and exploit details
out of public issues. [Validation](docs/VALIDATION.md) records the scope of the
offline and live checks.
