# Maie user guide

## Build and open

```sh
sh prototype/build.sh
sh prototype/run.sh
```

The build produces `prototype/.build/Maie Prototype.app` and the hook helper,
and runs offline checks with synthetic data. The run script only builds a
missing app. After rebuilding, quit any running Maie and reopen it.

## Connection

Open **Connection → Continue with ChatGPT**, complete sign-in in your browser,
then choose a model and use **Connection check → Check connection**. A model
listed in the catalog still needs a successful response to confirm access.
Use **Manage usage** for plan limits. The model and thinking-time menu is above
**Ask Maie**. Unknown models use their server's default effort.

An optional API key requires explicit activation and separate API billing.
Errors never switch routes. Restart returns to the ChatGPT route. You can remove
a saved key in **Connection**. Enter your Mac password only in the system
Keychain dialog. Sign-out attempts remote revocation and clears local tokens.

## Project discussion

1. Open **Projects → Choose Folder…**. The project is identified by its local
   folder. Separate Git worktrees have separate decisions.
2. Use **Paste Attachment** to add a screenshot or text checkpoint. Ask what
   you want to understand or evaluate, then use the arrow to review the request
   before sending.
3. Use **Decision → Save Decision** to record what you decided and why.
   You can edit or remove the saved decision.
4. Use **New Discussion** to clear the current conversation and composer.
   The saved decision is still available. Turning off **Include saved decision**
   excludes the saved record. Recent messages may still contain the decision.

One decision per folder survives restart. Project conversations and attachments
stay in memory during the app run. Each screenshot is sent once with its message.

## Claude Code setup

With Maie open, run the preview command first and then install the project-local
hook.

```sh
python3 prototype/setup-hook.py --project /absolute/path/to/your-project
python3 prototype/setup-hook.py --project /absolute/path/to/your-project --apply
```

Start a fresh local Claude Code session. Setup writes one synchronous
`AskUserQuestion` handler in `.claude/settings.local.json` and preserves unrelated
settings. Repeating setup is safe. Linked or conflicting settings need review.
To disable Maie, remove its handler and start a fresh session. The helper uses
an absolute path. Update the installed path if you move the build.

## Answer a Claude question

- **Show** in the notice or menu-bar leaf opens a pending question without
  interrupting a different editor. Dismissing a notice leaves the pending
  question in the menu.
- The first model action per Claude session and app run previews the data and
  connection. A new transcript source, account or billing route requires fresh
  confirmation. **Include Claude history** starts off. **View** shows its bounded
  excerpt. **View everything sent to OpenAI** shows the request text.
- **Suggest answer** returns a wording proposal or a clarification. **Use in
  draft** copies a proposal into the editable answer. For sets of up to four
  questions, use **Previous / Next**, then review the whole set. Only **Send to
  Claude** submits. Check the actual Claude result for delivery.
- A pending set can wait up to 30 minutes. **Cancel** cancels the set. A
  cancelled, expired or restored request needs a new question. If Maie is closed
  when a question arrives, Claude uses its own prompt.

**⌘J** focuses discussion. Closing the window hides it and keeps live requests
pending. **Quit Maie** stops the bridge. Background notification banners appear
under **Script Editor** in macOS settings. Open the question from Maie's menu or
notice.

## Local data

**Sessions → Delete this session…** removes the selected Claude session's local
history and cancels its pending questions. Provider records and backups are
separate. Saved project decisions are managed in **Decision**.

App data lives in `~/Library/Application Support/Maie/`. `sessions.json` stores
Claude history and drafts, `projects.json` stores folder paths and decisions,
and `bridge/` holds temporary packets. A full history file keeps its previous
version and reports unsaved changes. Unreadable history is preserved for
recovery. See [security](../SECURITY.md) and [validation](../docs/VALIDATION.md).
