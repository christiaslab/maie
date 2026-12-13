# Changelog

Notable changes per release. Versions follow `CFBundleShortVersionString` in
`prototype/Info.plist`.

## Unreleased

- Project memory: one reviewed `Memory.md` per project with Active, Exploring
  and Superseded sections, revision history and a ChatGPT handoff prompt.
- Chat continuity across fresh project chats and shared evaluation of Claude
  question sets.
- Guarded second opinion through the normal review path, with bounded input.
- Larger type scale, wrapping Markdown tables, project rename and relink.
- Fewer controls: no automatic role selection, recall toggle, Explain simply,
  Suggest decision or connection test. The brief and decisions editor remains
  only for projects that already use it.

## 0.3.0 — 2026-12-10

- Swift Package layout, Unix domain socket bridge and `maie-hook` helper.
- Multi-provider streaming: OpenRouter, ChatGPT plan, OpenAI API, Anthropic API
  and local/custom endpoints.
- OpenRouter Free / Balanced / Best presets and Smart Roles (Fast, Architect,
  explicit Second opinion).
- Project discussions with Architecture Brief, pinned docs and saved decisions.
- Native Markdown tables and the `evaluate` skill.
- Per-route request building and stream reading behind one provider wire
  interface (`ProviderWire`, `ProviderEventReader`).
- Hardened CI, a tag-driven release workflow with an unsigned zip and SHA-256
  checksums, weekly CodeQL, Dependabot for GitHub Actions, and contributor
  templates.

## 0.2.0 — 2026-10-20

- Question sets, menu-bar arrivals and macOS banners.
- Pass-through to Claude Code's own prompt when Maie is closed.
- Every hook denial states that the question was never answered.
