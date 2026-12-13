<img src="assets/maie.svg" width="56" height="56" alt="Maie icon">

# Maie

[![checks](https://github.com/christiaslab/maie/actions/workflows/checks.yml/badge.svg)](https://github.com/christiaslab/maie/actions/workflows/checks.yml)

> Your memory belongs to you. Your model is a choice.

A small native macOS app for thinking through project decisions and answering
Claude Code questions. Discuss a screenshot or an agent checkpoint, stream
replies natively with Markdown tables and blocks, and save project briefs,
decisions, and discussions locally.

| Project evaluation & second opinion | OpenRouter smart roles & presets | Claude Code question workspace |
| :---: | :---: | :---: |
| <img src="docs/demo/maie-workspace.png" alt="Project evaluation with native Markdown table and Challenger second opinion" width="280"> | <img src="docs/demo/maie-openrouter.png" alt="OpenRouter connection with Smart Roles and Free / Balanced / Best presets" width="210"> | <img src="docs/demo/maie-claude.png" alt="Claude Code AskUserQuestion flow with project brief context and editable draft" width="280"> |

*Synthetic project (**Trailmap**) rendered in native dark mode with offline test replies.*

## Get started

Requires macOS 13+, the Swift toolchain (Swift 5.9+) and macOS SDK, and Python 3.
Zero third-party dependencies.

```sh
sh prototype/build.sh
sh prototype/run.sh
```

Tagged [releases](https://github.com/christiaslab/maie/releases) include an
unsigned `Maie.app` zip with SHA-256 checksums. macOS blocks unsigned apps on
first launch; building from source avoids that.

Open **Connection** to choose an explicit provider route:
- **OpenRouter** (one key for Claude, GPT, Gemini, and `:free` models, with
  1-click **Free / Balanced / Best** presets and automatic task-based Fast /
  Architect routing with an explicit Challenger request)
- **ChatGPT plan** (OAuth sign-in, no API key required)
- **Claude / OpenAI API key** (separate billing)
- **Local / custom server** (e.g. Ollama or LM Studio on localhost, or remote HTTPS)

No route ever falls back to another automatically.

- **Projects** is your single workspace: create a named project (no disk folder
  needed) or add/link a local folder. Paste or drag-and-drop screenshots and
  notes, and trigger a 1-click **Second opinion** from a different model
  family.
- **Memory** is one reviewed Markdown file per project that keeps active
  decisions separate from ideas. It replaces the older brief and decisions,
  which stay editable only in projects that already have them.
  See [project memory](prototype/README.md#project-memory).
- **Claude Code** questions appear right inside the matching project (or in the
  header pill when waiting). Use **Evaluate options** to weigh choices against
  your project context or **Evaluate all questions** for a set, **Suggest answer** to propose wording, **Use
  in draft** to accept it, and **Send to Claude** to submit your final answer.
  See the [hook setup](prototype/README.md#claude-code-setup).

Saved decisions, project discussions, and Claude sessions are local. Explicit
model requests send the included context to the selected provider only.

[User guide](prototype/README.md) · [Architecture](docs/ARCHITECTURE.md) ·
[Security](SECURITY.md) · [Validation](docs/VALIDATION.md) ·
[Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

[MIT](LICENSE) © 2026 Panagiotis Christias. The explanation and teaching
guidance adapts Matt Pocock's work. See the
[third-party notices](docs/THIRD-PARTY-NOTICES.md).
