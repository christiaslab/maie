<img src="assets/maie.svg" width="56" height="56" alt="Maie icon">

# Maie

[![checks](https://github.com/christiaslab/maie/actions/workflows/checks.yml/badge.svg)](https://github.com/christiaslab/maie/actions/workflows/checks.yml)

> Your memory belongs to you. Your model is a choice.

Maie is a native macOS app for thinking through project decisions alongside
a coding agent. Discuss a proposal, understand the trade-offs and decide what
to send back.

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

## Try the current app

1. Open **Connection** and choose **Continue with ChatGPT** to use an eligible
   plan. [Choose a model and reasoning effort](prototype/README.md#connection).
2. Ask in **General** or choose **Add Folder** from the project menu.
   [Pin a local Herdr session](prototype/README.md#herdr-session) to discuss a
   recent exchange, or paste a screenshot or note. Review the context before
   sending. **Copy prompt** copies a proposal for you to edit or use elsewhere.
   Save decisions in [Memory](prototype/README.md#project-memory).
3. Optionally [connect Claude Code](prototype/README.md#claude-code-setup)
   to discuss a pending question. **Use in draft** accepts a proposal into
   the editor. Only **Send to Claude** submits the reviewed answer.

Discussions and project memory live locally. Explicit model requests send
the reviewed context through your ChatGPT plan.

[User guide](prototype/README.md) · [Architecture](docs/ARCHITECTURE.md) ·
[Security](SECURITY.md) · [Validation](docs/VALIDATION.md) ·
[Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md)

[MIT](LICENSE) © 2026 Panagiotis Christias. The explanation and teaching
guidance adapts Matt Pocock's work. See the
[third-party notices](docs/THIRD-PARTY-NOTICES.md).
