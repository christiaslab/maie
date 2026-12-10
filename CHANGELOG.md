# Changelog

Notable changes per release. Versions follow `CFBundleShortVersionString` in
`prototype/Info.plist`.

## Unreleased

- Hardened CI, added a tag-driven release workflow, weekly CodeQL and Dependabot
  for GitHub Actions.
- Moved per-provider request building and stream parsing behind one provider
  wire interface.

## 0.3.0 — 2026-12-10

- Swift Package layout, Unix domain socket bridge and `maie-hook` helper.
- Multi-provider streaming: OpenRouter, ChatGPT plan, OpenAI API, Anthropic API
  and local/custom endpoints.
- OpenRouter Free / Balanced / Best presets and Smart Roles (Fast, Architect,
  explicit Second opinion).
- Project discussions with Architecture Brief, pinned docs and saved decisions.
- Native Markdown tables and the `evaluate` skill.

## 0.2.0 — 2026-10-20

- Question sets, menu-bar arrivals and macOS banners.
- Pass-through to Claude Code's own prompt when Maie is closed.
- Every hook denial states that the question was never answered.
