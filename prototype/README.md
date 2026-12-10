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
  live token pricing and automatic **Fast / Architect / Challenger** role
  routing (and 1-click **Second opinion**).
- **ChatGPT plan:** Click **Continue with ChatGPT**, complete sign-in in your
  browser, choose a model, and optionally run **Check connection → Test reply**.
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
4. Use **+ Decision** to save multiple titled decisions per project, toggle
   which decisions are included in context, or use **Suggest decision** to
   draft a reviewable decision summary from your discussion.
5. Use **New Discussion** to clear the current project conversation while
   keeping saved decisions.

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
