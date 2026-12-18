# Prototype validation

## Offline

`sh prototype/build.sh` compiles the app and hook helper and runs the same
synthetic checks used by GitHub Actions. The checks use temporary storage,
with no live models or real credentials.

| Area | Coverage |
| --- | --- |
| Memory & personalization | Reviewed `.md` handoff import and section merging (including bold headings, BOM, CRLF, fenced code blocks), personal/project interview drafts, portable Markdown folder pinning and symlink/hard-link rejection, empty vs missing file snapshots, source-switch and stale-editor rejection, conflict preservation without phantom revisions, byte limits, portable sensitive-data warnings, and natural preference corrections (direct key-event provenance, Greek accents, send-only/error/cancellation non-write, isolation, Undo, external edits during response, and restart) |
| Herdr | Synthetic metadata and transcripts, same-folder isolation, PID reuse, end events, unsafe links, bounded selection, stale send rejection, cancellation, restart, source labels and prompt separation |
| ChatGPT plan | Synthetic account capabilities, manual effort, missing model and separate General history |
| Claude bridge | Exact answers, one to four questions, review gate, concurrent isolation, receipts, parent/lifetime checks, cancellation, offline pass-through and inactive restoration |
| Project discussion | Screenshot and checkpoint request inputs, explicit preview, retry, saved decision recall after reopening, folder isolation and removal, brief/pinned doc context, TaskRouter role routing, OpenRouter text filtering & Free/Balanced/Best presets, and 1-click Second opinion |
| Connection | Synthetic RSA/identity validation, sign-in cancellation, stale refresh and send snapshots, explicit billing routes, static HTTP 402 / free-tier 429 error messaging, and completed streams |
| Local state and setup | Bounded history, recovery, deletion, transcript filtering, idempotent project-local hook setup and conflict preservation |
| Presentation and guidance | Notice and banner deduplication, per-page drafts, window zoom, literal skill compilation (wait-what, teach, refine, evaluate), native Markdown tables, and inert Markdown links |

## Live and UI checks

- **Claude Code, October 2026.** The owner verified the Desktop question and
  answer loop, including a four-question set whose received answers matched
  the reviewed drafts exactly. The owner also checked cancellation, quiet
  arrival, proposal refinement and reduced motion. The isolated UI harness
  exercised concurrent arrivals, window controls and exact helper receipts.
- **Project discussion, December 10, 2026.** Verified project brief & pinned `.md`
  context, automatic `Fast` / `Architect` role routing, and explicit
  `Second opinion recommended` gating against OpenRouter `:free` endpoints. The
  three synthetic screenshots in [docs/demo](demo/STORYBOARD.md) capture the
  unified workspace, OpenRouter presets, and bridged Claude Code question flow.
- The detailed [October development log](https://github.com/christiaslab/maie/blob/934934c098270346f452d2baf78272612ade8874/docs/VALIDATION.md)
  remains available in Git history.

## Limits

The rebuilt chat UI, real Herdr CLI response, Claude lifecycle parent process
and actual account model availability still need live verification. Previous
live checks below the offline table cover earlier versions.

Fresh-account OAuth on a clean Mac, revocation failure, paid API-key inference,
full host timeouts and the complete host matrix have limited live coverage.
App-level banner delivery, interactive resize edges and full-screen transitions
have not been independently confirmed. Claude Code integration targets local
macOS sessions. These checks do not constitute a security audit.
