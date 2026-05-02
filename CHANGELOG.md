# Changelog

## [0.1.0] — 2026-05-02

Initial public release.

### Added
- Zig 0.13 production binary (~3 MB single executable, no runtime).
- Python 3.9+ reference implementation (1:1 behavior parity).
- 19 built-in presets: `no-key`, `research`, `coding`, `business`, `infra`, `re`, `re-safe`, `recon`, `web`, `exploit`, `mobile`, `proxy`, `network`, `osint`, `fuzz`, `web3`, `forensic`, `devsec`, `crack`.
- 19 CLI sync targets: Claude Code, Claude Desktop, Claude OMC, OpenClaude, Codex, OpenCode, Cursor, Windsurf, GitHub Copilot CLI, Hermes Agent, Pi-CLI, MCP-Fleet, generic `~/.mcp.json`.
- Source-of-truth JSON at `~/.config/mcp-ctl/mcps.json`.
- Auto-backup of every state-mutating command to `~/.recon/mcp-backups/<UTC>/`.
- Daemon supervision with auto-heal + idle-reaper for Docker-backed MCPs.
- Filesystem walk + Docker image discovery in `mcp-ctl watch`.
- Long-running `mcp-ctl daemon` with PID file and SIGTERM handling.
- CI: build, smoke, parity diff, gitleaks scan.
- Documentation: `README.md`, `docs/AGENTS.md`, `docs/PRESETS.md`, `docs/ARCHITECTURE.md`.
