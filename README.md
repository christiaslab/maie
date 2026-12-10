<img src="assets/maie.svg" width="56" height="56" alt="Maie icon">

# Maie

A small native macOS app for thinking through project decisions and answering
Claude Code questions. Discuss a screenshot or an agent checkpoint, stream
replies natively with Markdown formatting, and save project decisions and
discussions locally.

[![Watch the Maie project discussion demo](docs/demo/maie-project-demo.jpg)](docs/demo/maie-project-demo.mp4)

*42 seconds · synthetic project · model replies replayed from the live test.*

## Get started

Requires macOS 13+, the Swift toolchain (Swift 5.9+) and macOS SDK, and Python 3.
Zero third-party dependencies.

```sh
sh prototype/build.sh
sh prototype/run.sh
```

Open **Connection** to choose an explicit provider route:
- **ChatGPT plan** (OAuth sign-in, no API key required)
- **OpenAI API key** (separate billing)
- **Anthropic API key** (separate billing)
- **OpenAI-compatible / Local endpoint** (e.g. Ollama or LM Studio on localhost, or remote HTTPS)

No route ever falls back to another automatically.

- **Projects** is your single workspace: create a named project (no disk folder
  needed) or add/link a local folder. Paste or drag-and-drop screenshots and
  notes, keep multiple decisions per project, and resume discussions across
  restarts.
- **Claude Code** questions appear right inside the matching project (or in the
  header pill when waiting). You can optionally include that project's saved
  decisions when asking Maie. **Suggest answer** proposes wording, **Use in
  draft** accepts it, and **Send to Claude** submits your final answer. See the
  [hook setup](prototype/README.md#claude-code-setup).

Saved decisions, project discussions, and Claude sessions are local. Explicit
model requests send the included context to the selected provider only.

[User guide](prototype/README.md) · [Architecture](docs/ARCHITECTURE.md) ·
[Security](SECURITY.md) · [Validation](docs/VALIDATION.md)

[MIT](LICENSE) © 2026 Panagiotis Christias. The explanation and teaching
guidance adapts Matt Pocock's work. See the
[third-party notices](docs/THIRD-PARTY-NOTICES.md).
