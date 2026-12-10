# Contributing

Follow [AGENTS.md](AGENTS.md). In short:

1. Branch from `main` and open a pull request. `main` requires a passing
   `build` check.
2. Run `sh prototype/build.sh` before pushing. It builds the app and runs every
   offline check with synthetic data.
3. Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [SECURITY.md](SECURITY.md)
   before changing authentication, local transport, persistence or context
   handling, and add a focused regression check.
4. Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## Releases

Bump `CFBundleShortVersionString` and `CFBundleVersion` in
`prototype/Info.plist`, update [CHANGELOG.md](CHANGELOG.md), merge, then push a
matching tag such as `v0.3.0`. The release workflow builds, checks and publishes
an unsigned `Maie.app` zip with SHA-256 checksums.
