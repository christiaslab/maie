# Maie user guide

## Build and open

```sh
sh prototype/build.sh
sh prototype/run.sh
```

The build compiles the zero-dependency Swift package, runs all unit and process
checks with synthetic data, and produces `prototype/.build/Maie.app` (with the
hook helper bundled in `Contents/Helpers/maie-hook` and copied to
`prototype/.build/maie-hook`). After rebuilding, quit any running Maie and
reopen it.

## Connection

Open **Connection**, choose **Continue with ChatGPT** and complete sign-in
in your browser. The app uses your ChatGPT plan only. **Refresh models** reads
the available models for this account. With no saved selection, Maie prefers
GPT-6.3 Astra at High when the account lists both. Otherwise, choose a model.
If a saved model disappears, Maie waits for a new selection. Check the model,
reasoning effort and billing before sending.

## Project discussion

1. Ask in **General** or choose **New Project** or **Add Folder** in the project
   menu. Each has a separate conversation. Link a folder to use Herdr.
2. Ask independently, paste a screenshot or drop a UTF-8 note, code file or
   diff up to 24 KiB. Use **Project sources** to manage pinned Markdown files
   and earlier briefs and decisions.
3. Press Enter or click the send arrow. Review the first message, changed
   scope and each new attachment. Plain-text follow-ups in an approved scope
   send directly. Use the eye button to preview any message.
4. Direct keyboard answer-length corrections in English or Greek (such as
   "I prefer shorter answers") offer **Send only** or **Send & save** in the
   preview. General updates `preferences.md`; named projects update their own
   project notes. Approved changes apply only after a successful reply and can
   be reverted with **Undo**.
5. Ask for a refined prompt. **Copy prompt** copies just the proposal to the
   clipboard. Maie never types it into a terminal.
6. Keep personal notes in **Personalization** and project decisions in
   **Memory**. Long chats roll over automatically. Open **Memory → History**
   or **Personalization → History** to inspect earlier versions.

## Herdr session

Experimental support targets a local terminal in `~/.local/bin/herdr-core`
with Claude Code running in the linked folder. Enable the two passive
[Claude lifecycle hooks](https://code.claude.com/docs/en/hooks#sessionstart)
once per project. Preview the change first. The second command writes
`.claude/settings.local.json` in the selected project.

```sh
python3 prototype/setup-hook.py --herdr --project /absolute/path/to/your-project
python3 prototype/setup-hook.py --herdr --project /absolute/path/to/your-project --apply
```

Start a fresh Claude session. In the linked project, choose **Pin Herdr
session** and enter its local address (for example `t7`). Pinning records
identity only. Type your question and click **Read once** to attach the
latest text and matches for your question. Inspect **Review excerpt**, then
review the message before sending. The source label remains in chat.
Replies may quote the excerpt. No transcript is automatically attached to
follow-ups.

Click the pin to change or remove it. Checks run on demand. A saved pin
starts disconnected on restart. If the process, session or transcript
changes, read again or explicitly pin the new session. Independent chat
still works. Only standard local Claude transcript paths are supported.
Shell wrappers or a different working directory may prevent a match.
This integration has only been tested with synthetic sessions.

To stop recording session metadata, remove these hooks and restart Claude.
The separate question hook is unaffected.

```sh
python3 prototype/setup-hook.py --herdr --project /absolute/path/to/your-project --remove --apply
```

## Personalization

1. Open **Personalization** (from the project menu or an empty chat) to edit
   `preferences.md` and `personality.md` (UTF-8, 8 KiB each), or run the
   optional **Personal interview…** to add answers to an editable draft.
   Personal notes apply to **General** and every project chat, never to Claude
   question hooks. Only you can save changes to `personality.md`.
2. By default, personal and project notes stay in private app storage. To keep
   them as ordinary Markdown in an Obsidian-compatible folder, choose
   **Personalization → Choose folder…**. Maie reads and writes only
   `preferences.md`, `personality.md`, and `project-<UUID>.md` for named
   projects. General memory, revision history and chat archives stay in private
   storage. Switching folders never migrates files automatically; choosing
   **Disconnect** returns to private notes. Keep credentials, transcripts and
   employer or client data out of any synced folder.

## Project memory

1. Choose a project and open **Memory**. Use **Copy handoff prompt** to request
   a concise handoff from an existing chat, **Import handoff…** to merge a
   reviewed `.md` file into the draft (combining `## Active`, `## Exploring`
   and `## Superseded` sections without duplicating headings), or **Project
   interview…** to fill gaps in the draft. Signing in to ChatGPT does not
   import history.
2. Keep confirmed guidance under `## Active`, open ideas under `## Exploring`
   and old decisions under `## Superseded`. Use **Save memory** to confirm.
   **Show in Finder** locates the editable file (UTF-8, 16 KiB maximum). If a
   note changed on disk while you were editing, Maie keeps your unsaved draft
   and shows the disk version so you can load it or merge before saving.
3. Expand **Memory supplied** under a reply to inspect the context sent. Hover
   a reply to show **Remember…** (or **Review memory suggestion…** when a reply
   ends with a `Memory candidate:` line), which opens an editable quote under
   Exploring. Edit it and save explicitly or cancel.

Decisions and project discussion text survive restart; screenshots stay in
memory and are sent once with their reviewed message.

## Claude Code setup

With Maie open, preview and install (or remove) the project-local hook:

```sh
python3 prototype/setup-hook.py --project /absolute/path/to/your-project
python3 prototype/setup-hook.py --project /absolute/path/to/your-project --apply
python3 prototype/setup-hook.py --project /absolute/path/to/your-project --remove --apply
```

Start a fresh local Claude Code session. Setup writes one synchronous
`AskUserQuestion` handler in `.claude/settings.local.json` and preserves
unrelated settings. You can also pass `--helper /path/to/Maie.app/Contents/Helpers/maie-hook`.

## Answer a Claude question

- **Show** in the notice or menu-bar leaf opens a pending question without
  interrupting a different editor.
- The first model action per Claude session and app run previews the data and
  connection. A new transcript source, account, provider or billing route
  requires fresh confirmation.
- Enable **Include project context** to include the linked project's memory,
  brief, pinned excerpts and decisions. **Evaluate all questions** starts one
  discussion for the set. Jump to a question with the numbered menu.
- **Suggest answer** returns a wording proposal or a clarification. **Use in
  draft** copies a proposal into the editable answer. For sets of up to four
  questions, use **Previous / Next**, then review the whole set. Only **Send to
  Claude** submits.
- A pending set can wait up to 30 minutes. **Cancel** cancels the set. If Maie
  is closed when a question arrives, Claude uses its own prompt.

**⌘J** focuses discussion. Closing the window hides it and keeps live requests
pending. **Quit Maie** stops the bridge.

## Local data

App data lives in `~/Library/Application Support/Maie/`: `sessions.json` stores
Claude history and drafts, `projects.json` stores folder paths, decisions, and
project discussions (without screenshot bytes), and `bridge/` hosts the local
Unix domain socket while Maie is running. See [security](../SECURITY.md) and
[validation](../docs/VALIDATION.md).
