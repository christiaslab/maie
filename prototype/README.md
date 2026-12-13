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

Open **Connection** and pick a provider explicitly:

- **OpenRouter:** One API key for Claude, GPT, Gemini, and free models with
  live token pricing. Pick the main model, and a **Challenger** model for
  1-click **Second opinion**.
- **ChatGPT plan:** Click **Continue with ChatGPT**, complete sign-in in your
  browser and choose a model.
- **Claude / OpenAI API key:** Enter a key to activate separate API billing.
  Errors never switch routes. Restart returns to the ChatGPT route.
- **Local:** Enter an endpoint URL (e.g. `http://localhost:11434/v1` for Ollama
  or `https://…` for a remote server), optional API key, and optional model name.

The **Manage usage** link opens the matching billing page for your active
route. Enter your Mac password only in the system Keychain dialog.

## Project discussion

1. Open **Projects → Choose Folder…**. Separate Git worktrees have separate
   decisions and discussions. You can remove a project from the project menu.
2. Paste (**Paste**) a screenshot, Finder-copied image file, or text checkpoint,
   or drag and drop files directly onto the window.
3. Press Enter or click the send arrow. The first message per project, any
   change in route or included decisions, and every message carrying a new
   attachment opens **Review Message** first. Plain-text follow-ups in an
   approved scope send directly (use the eye icon to review any message).
4. Keep decisions in **Memory**. Projects that already have a brief or saved
   decisions show a document icon to edit or remove them.
5. Use **New chat** to archive sent messages. Open **Memory → History** to
   inspect earlier conversations and revisions.

## Project memory

1. Choose a project. Open **Memory → Copy handoff prompt** and paste the prompt
   into an existing ChatGPT conversation. Replace the template in the editor
   with the reviewed Markdown reply. Keep the three heading names unchanged.
   Signing in to ChatGPT does not import history.
2. Keep confirmed guidance under `## Active`, open ideas under `## Exploring`
   and old decisions under `## Superseded`. Use **Save memory** to confirm.
   **Show in Finder** locates the editable file (UTF-8, 16 KiB maximum).
3. Expand **Project memory supplied** under a reply to inspect the context
   sent. Hover a reply to show **Remember…**, which opens an editable quote
   under Exploring. Edit it and save explicitly or cancel.
4. To share a personal principle across projects, pin the same approved
   Markdown file in each project's **Brief & Docs**. Maie only reads it.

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
