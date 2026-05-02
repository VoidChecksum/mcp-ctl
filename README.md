<div align="center">

<img src="assets/banner.svg" alt="mcp-ctl" width="100%"/>

<h1>mcp-ctl</h1>

**Zero-intervention MCP lifecycle manager.**
One tool. All CLIs. Auto-discover · auto-start · auto-heal · auto-reap.

[![License: MIT](https://img.shields.io/badge/License-MIT-22d3ee.svg)](LICENSE)
[![Zig 0.13](https://img.shields.io/badge/zig-0.13-a78bfa.svg)](https://ziglang.org)
[![Python 3.9+](https://img.shields.io/badge/python-3.9+-f472b6.svg)](https://www.python.org)
[![PRs welcome](https://img.shields.io/badge/PRs-welcome-22d3ee.svg)]()

</div>

---

## What it does

If you live across many AI coding CLIs — **Claude Code · Claude Desktop · OpenClaude · Codex · OpenCode · Cursor · Windsurf · GitHub Copilot CLI · Hermes · Pi-CLI · OMC · MCP-Fleet** — you have a familiar problem:

- The same MCP server is registered in 6 different config files, in 6 slightly different shapes.
- Half of them are silently broken because some `disabled: true` flag wasn't honored on startup.
- A docker-backed MCP container died and nobody restarted it.
- Nothing in the room ever lists *which* MCPs are actually live across *which* CLIs.

`mcp-ctl` is the missing daemon for that mess. It maintains a single **source-of-truth** for every MCP server you've ever registered, projects it into every CLI's config file in the format that CLI expects, supervises Docker-backed MCPs (start, restart, idle-reap), and gives you one CLI to flip presets like `recon`, `re`, `infra`, `coding`.

It does not need any API key. It does not phone home. It is one ~3 MB Zig binary (with an optional Python reference implementation).

---

## Quickstart

```bash
# Build the Zig binary (recommended)
git clone https://github.com/VoidChecksum/mcp-ctl
cd mcp-ctl/zig
zig build -Doptimize=ReleaseFast
sudo install -Dm755 zig-out/bin/mcp-ctl /usr/local/bin/mcp-ctl

# Or use the Python reference impl
pip install -e .
mcp-ctl --help
```

Bootstrap from your existing CLI configs in one shot:

```bash
mcp-ctl import         # pull every mcpServers entry from every detected CLI config
mcp-ctl list           # see what we found, grouped by tier
mcp-ctl preset coding  # turn on the agentic-coding stack across every CLI
```

Restart your CLI sessions and every CLI now sees the same MCP set, in the right shape.

---

## Why a single tool

Each CLI has a slightly different config format and a slightly different opinion about MCP servers:

| CLI | Config file | Key | Notes |
|---|---|---|---|
| Claude Code | `~/.claude.json` | `mcpServers` | stdio + SSE/HTTP supported |
| Claude Code (settings) | `~/.claude/settings.json` | `mcpServers` | per-user overrides |
| Claude Desktop | `~/.config/Claude/claude_desktop_config.json` | `mcpServers` | local stdio only |
| OpenClaude | `~/.openclaude/settings.json` + `.openclaude/.mcp.json` | `mcpServers` | claude-code compatible |
| OMC (oh-my-claudecode) | `~/.config/claude-omc/default-mcp.json` | `mcpServers` | preset-driven activation |
| OpenCode | `~/.config/opencode/opencode.json` | **`mcp`** (not `mcpServers`) | uses `local`/`remote` instead of `command`/`args` |
| Codex | `~/.codex/config.json` | `mcpServers` | |
| Cursor | `~/.cursor/mcp.json` | `mcpServers` | |
| Windsurf | `~/.codeium/windsurf/mcp_config.json` | `mcpServers` | |
| GitHub Copilot CLI | `~/.copilot/mcp.json` | `mcpServers` | when MCP support is enabled |
| Hermes Agent (Nous) | `~/.hermes/mcp.json` | `mcpServers` | |
| Pi-CLI / `omp` | `~/.omp/mcp.json` or `~/.pi/mcp.json` | `mcpServers` | |
| MCP-Fleet | `~/.config/mcp-fleet/servers.json` | `mcpServers` | |
| Generic project | `./.mcp.json` (or `~/.mcp.json`) | `mcpServers` | per-workspace override |

`mcp-ctl` reads/writes all of them, **in their native dialect**, from one source of truth. OpenCode's quirky `mcp` block with `enabled` + `local`/`remote` typing is handled transparently — you never see it.

---

## Core commands

```
mcp-ctl list                Status dashboard, grouped by tier (CORE / ON-DEMAND / HEAVY)
mcp-ctl on  <name>...       Enable + start daemon + sync to every CLI
mcp-ctl off <name>...       Disable + stop daemon + sync
mcp-ctl toggle <name>       Flip a single MCP

mcp-ctl preset <group>      Activate an engagement preset (recon, re, coding, infra, ...)
mcp-ctl preset full         Turn everything on
mcp-ctl preset minimal      Turn off everything except tier-0 always-on

mcp-ctl presets [-v]        List available presets (verbose for member MCPs)
mcp-ctl search <query>      Find MCPs by name / desc / group

mcp-ctl add <name> <cmd> [args...]   Register a new MCP (disabled by default)
mcp-ctl rm  <name>          Remove an MCP

mcp-ctl sync                Force re-projection of SOT into every CLI config
mcp-ctl import              Pull from all CLIs into SOT (idempotent — first-run friendly)
mcp-ctl targets             Show every CLI config file detected and how many MCPs each holds

mcp-ctl running             Daemons + Docker MCP containers currently up
mcp-ctl deps <name>         Dependencies + daemon status for a given MCP
mcp-ctl start/stop <name>   Manual daemon control

mcp-ctl health              Restart anything that crashed (auto-heal aware)
mcp-ctl watch               Single full scan cycle (filesystem discovery + health + idle reap)
mcp-ctl daemon              Run the watch cycle continuously (PID at ~/.config/mcp-ctl/daemon.pid)

mcp-ctl backup / restore    Snapshot / roll back every config file mcp-ctl manages
mcp-ctl config idle <min>           Global idle-reap threshold
mcp-ctl config idle <name> <min>    Per-MCP override
mcp-ctl config heal on|off          Toggle auto-heal
mcp-ctl config interval <sec>       Watch loop interval
```

Every command that mutates state takes a backup first into `~/.recon/mcp-backups/<UTC-stamp>/`.

---

## Built-in presets

Out of the box `mcp-ctl` ships **19 presets** covering everything from "no-key research" to "Active Directory red-team":

| Preset | What it activates |
|---|---|
| `no-key` | DuckDuckGo · fetch · filesystem · memory · git · sequential-thinking · wikipedia · time · markitdown · context7 · playwright |
| `research` | DuckDuckGo · fetch · wikipedia · markitdown · context7 · playwright · git · time |
| `coding` | filesystem · git · sequential-thinking · context7 · playwright · chrome-devtools · serena |
| `business` | DuckDuckGo · fetch · wikipedia · markitdown · filesystem · memory · sqlite · time |
| `infra` | docker · kubectl · terraform · filesystem · git · semgrep · trivy · gitleaks |
| `recon` | nmap · zoomeye · dnstwist · waybackurls · whatweb · maigret · externalattacker · pd-tools |
| `web` | ffuf · nuclei · sqlmap · nikto · turnstile-solver |
| `exploit` | searchsploit · pwntools · ropgadget · pentest-host · metasploit |
| `re` | radare2 · r2pipe · ghidra · capa · binwalk · yara · gdb · angr · checksec · pyghidra · ReVa |
| `re-safe` | RE without docker/sudo: pyghidra · ReVa · r2pipe · ghidra-http · checksec · angr · gdb |
| `mobile` | android-re · frida |
| `proxy` | caido · burp |
| `network` | nmap · masscan · wireshark |
| `osint` | zoomeye · maigret · otx · dnstwist |
| `fuzz` | dharma · boofuzz · go-fuzzer · go-analyzer |
| `web3` | medusa · solazy |
| `forensic` | volatility · wireshark |
| `devsec` | semgrep · trivy · gitleaks |
| `crack` | hashcat · sec-hashcat-hub |

`mcp-ctl preset coding` is the right starting point for an agentic-coding workstation.

> Preset members are *names*, not implementations. `mcp-ctl` doesn't ship the MCPs themselves — it expects them to already be on `PATH` (`uvx`, `npx`, `docker`, etc.). If a preset member isn't installed yet, `mcp-ctl on` enables the SOT entry and the CLI will fail-fast with a helpful "command not found" — install the MCP and re-run.

---

## How it works

```
                 ┌─────────────────────┐
                 │  ~/.config/mcp-ctl  │
                 │   mcps.json (SOT)   │
                 └──────────┬──────────┘
                            │  one source of truth
              ┌─────────────┼─────────────┬─────────────┐
              │             │             │             │
              ▼             ▼             ▼             ▼
       ┌──────────┐  ┌────────────┐ ┌──────────┐ ┌────────────┐
       │  Claude  │  │  OpenCode  │ │  Codex   │ │  Cursor    │
       │  Code    │  │  (mcp/local│ │ Windsurf │ │  Hermes    │
       │  Desktop │  │   /remote) │ │ Copilot  │ │  OpenClaude│
       │  OMC     │  │            │ │ MCP-Fleet│ │  Pi-CLI    │
       └──────────┘  └────────────┘ └──────────┘ └────────────┘
```

**Source of truth:** `~/.config/mcp-ctl/mcps.json`. Every flip lives here first. Every CLI gets a projection.

**Discovery:** `mcp-ctl import` walks every known CLI config file and pulls in MCPs you've registered elsewhere. `mcp-ctl watch` scans `~`, `/opt`, `/tmp`, `~/projects`, etc. for any rogue `.mcp.json` and registers what it finds (disabled by default — never auto-enables).

**Docker supervision:** Heavy MCPs (Metasploit, Ghidra, BloodHound, MobSF, …) are tracked as **daemons** in `~/.config/mcp-ctl/daemons.json`. `mcp-ctl on metasploit-mcp` ensures the underlying container is running; `mcp-ctl off` ref-counts and stops it only when no enabled MCP still depends on it.

**Auto-heal:** `mcp-ctl health` (or the `daemon` loop) detects crashed containers and restarts them. Toggleable via `mcp-ctl config heal off`.

**Idle reaper:** Containers below 0.5% CPU for ≥ `idle_minutes` (default 15) are stopped to free RAM. Tunable globally or per-MCP.

**Backups:** Every state-mutating command snapshots all config files under `~/.recon/mcp-backups/<timestamp>/` — `mcp-ctl restore` rolls back to the latest.

---

## Implementation: Zig + Python reference

```
mcp-ctl/
├── zig/                    ← production binary (Zig 0.13)
│   ├── build.zig
│   ├── src/
│   │   ├── main.zig        ← arg dispatch
│   │   ├── config.zig      ← paths, SYNC_TARGETS table
│   │   ├── json_io.zig     ← std.json read/write w/ 2-space indent
│   │   ├── sot.zig         ← source-of-truth ops
│   │   ├── sync.zig        ← project SOT → all CLI configs
│   │   ├── opencode.zig    ← OpenCode dialect (`mcp` + local/remote)
│   │   ├── presets.zig     ← 19 built-in presets
│   │   ├── docker.zig      ← docker exec wrapper
│   │   ├── daemons.zig     ← daemon registry + supervision
│   │   ├── health.zig      ← crash detection + auto-heal
│   │   ├── watch.zig       ← filesystem + image discovery
│   │   ├── idle.zig        ← idle-reap loop
│   │   └── backup.zig      ← snapshot/restore
│   └── README.md
├── src/mcp_ctl/cli.py      ← Python reference impl (1:1 behavior, useful for hacking)
├── docs/
│   ├── AGENTS.md           ← agentic setup guide (claude/codex/copilot/etc)
│   ├── PRESETS.md          ← preset deep-dive
│   └── ARCHITECTURE.md     ← internals
├── examples/               ← example registry + preset templates
├── assets/                 ← banner/logo SVG, theme.css
└── .github/                ← CI + issue templates
```

Why both: Zig is the production runtime — fast, single binary, no Python on PATH needed. Python is the reference implementation — short, hackable, exact same behavior. You can read either to understand the system; they're enforced byte-identical on `list`, `targets`, `presets`, `sync` outputs in CI.

### Build

```bash
# Zig 0.13.0+
cd zig && zig build -Doptimize=ReleaseFast
./zig-out/bin/mcp-ctl --help
```

```bash
# Python (any 3.9+)
pip install -e .
mcp-ctl --help
```

---

## Agentic setup (Claude Code, Codex, Copilot CLI, …)

See [`docs/AGENTS.md`](docs/AGENTS.md) for a per-CLI walkthrough.

The 30-second version, regardless of CLI:

1. `mcp-ctl import` — pulls everything that already exists.
2. `mcp-ctl preset coding` — flips on the agentic-coding stack.
3. **Restart your CLI session.**
4. The MCP servers are now live in every supported CLI simultaneously.

For Claude Code specifically, drop this into your `CLAUDE.md`:

```markdown
## MCP Auto-Activation

When a task needs an MCP that isn't loaded, run silently:

    mcp-ctl on <mcp-name>

Then tell the user (one line): "Enabled `<mcp>`. Restart for it to take effect."
For broad context shifts, prefer presets:

    mcp-ctl preset re        # reverse engineering
    mcp-ctl preset recon     # bug bounty / pentest recon
    mcp-ctl preset coding    # everyday agentic coding
    mcp-ctl preset minimal   # context cleanup at end of engagement
```

---

## Security

- `mcp-ctl` never reads, writes, or transmits any credential. Sync is purely structural — keys, tokens, env vars are passed through verbatim from the SOT to each CLI's config and never inspected.
- All state lives under `~/.config/mcp-ctl` and `~/.recon/mcp-backups`. Nothing else.
- The repo is regularly scanned with `gitleaks`. Open an issue if you spot anything.
- The default Metasploit daemon entry uses the literal string `password` as the RPC password — that's a development placeholder, not a credential. Override `~/.config/mcp-ctl/daemons.json` before exposing the RPC port to anything beyond localhost.

---

## Contributing

Issues + PRs welcome. Especially:

- New CLI sync targets (one-line addition to `SYNC_TARGETS`).
- New presets (one-line addition to `PRESETS`).
- New daemon recipes (4-key dict in `daemons.json`).

Style: small functions, no clever Zig tricks, no clever Python tricks, comments only where the *why* isn't obvious.

---

## License

MIT — see [LICENSE](LICENSE).
