# Prototype validation

## Offline

`sh prototype/build.sh` compiles the app and hook helper and runs the same
synthetic checks used by GitHub Actions. The checks use temporary storage,
with no live models or real credentials.

| Area | Coverage |
| --- | --- |
| Claude bridge | Exact answers, one to four questions, review gate, concurrent isolation, receipts, parent/lifetime checks, cancellation, offline pass-through and inactive restoration |
| Project discussion | Screenshot and checkpoint request inputs, explicit preview, retry, saved decision recall after reopening, folder isolation and removal |
| Connection | Synthetic RSA/identity validation, sign-in cancellation, stale refresh and send snapshots, explicit billing routes and completed streams |
| Local state and setup | Bounded history, recovery, deletion, transcript filtering, idempotent project-local hook setup and conflict preservation |
| Presentation and guidance | Notice and banner deduplication, per-page drafts, window zoom, literal skill compilation and inert Markdown links |

## Live and UI checks

- **Claude Code, October 2026.** The owner verified the Desktop question and
  answer loop, including a four-question set whose received answers matched
  the reviewed drafts exactly. The owner also checked cancellation, quiet
  arrival, proposal refinement and reduced motion. The isolated UI harness
  exercised concurrent arrivals, window controls and exact helper receipts.
- **Project discussion, December 10, 2026.** The bundled UI sent a synthetic
  screenshot via ChatGPT plan inference. The model read the tile statuses and
  identified the purple triangle. In a new discussion with zero prior messages,
  it recalled the saved test identifier, release condition and rationale.
  A replay from isolated UI captures is available in the
  [project demo](demo/maie-project-demo.mp4).
- The detailed [October development log](https://github.com/christiaslab/maie/blob/934934c098270346f452d2baf78272612ade8874/docs/VALIDATION.md)
  remains available in Git history.

## Limits

Fresh-account OAuth on a clean Mac, revocation failure, paid API-key inference,
full host timeouts and the complete host matrix have limited live coverage.
App-level banner delivery, interactive resize edges and full-screen transitions
have not been independently confirmed. Claude Code integration targets local
macOS sessions. These checks do not constitute a security audit.
