<img src="assets/maie.svg" width="56" height="56" alt="Maie icon">

# Maie

A small native macOS app for thinking through project decisions. Discuss a
screenshot or an agent checkpoint, then save the decision and its reasoning
for your next conversation. Maie can also help you answer Claude Code questions.

[![Watch the Maie project discussion demo](docs/demo/maie-project-demo.jpg)](docs/demo/maie-project-demo.mp4)

*42 seconds · synthetic project · model replies replayed from the live test.*

## Get started

Requires macOS 13+, the Swift compiler and macOS SDK, and Python 3.

```sh
sh prototype/build.sh
sh prototype/run.sh
```

Open **Connection → Continue with ChatGPT**, choose a model, and run
**Connection check → Check connection**. Eligibility and usage depend on your
ChatGPT plan. An optional API key uses separate billing.

- **Projects** lets you select a folder, paste an attachment and review each
  request before sending. Save one decision per folder and recall it with
  **New Discussion**.
- **Claude Code** has an optional project-local hook. **Suggest answer** proposes
  wording, **Use in draft** accepts it, and **Send to Claude** submits your
  final answer. See the [hook setup](prototype/README.md#claude-code-setup).

Saved decisions and Claude discussions are local. Explicit model requests
send the included context to OpenAI. Maie is a source prototype built locally.

[User guide](prototype/README.md) · [Architecture](docs/ARCHITECTURE.md) ·
[Security](SECURITY.md) · [Validation](docs/VALIDATION.md)

[MIT](LICENSE) © 2026 Panagiotis Christias. The explanation and teaching
guidance adapts Matt Pocock's work. See the
[third-party notices](docs/THIRD-PARTY-NOTICES.md).
