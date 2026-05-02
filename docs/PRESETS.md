# Presets

A preset is a named bundle of MCP server names. Activating a preset enables every member, syncs every CLI config, and starts any backing daemon (Docker container) on demand.

```bash
mcp-ctl preset coding         # enable members
mcp-ctl preset full           # enable all known MCPs
mcp-ctl preset minimal        # disable everything except tier-0
mcp-ctl presets               # list names
mcp-ctl presets -v            # list with members
```

## Built-in presets

`mcp-ctl` ships **6 curated presets** for agentic-coding workflows. Anything beyond these (specialized, niche, or domain-specific) is a one-line addition you can make in your local fork.

### Always-on / no-key core

These need zero credentials and form the recommended baseline for any agentic CLI.

- **`no-key`** (12) — `duckduckgo-search`, `fetch`, `filesystem`, `memory`, `git-mcp`, `git`, `sequential_thinking`, `wikipedia`, `time`, `markitdown`, `context7`, `playwright`
- **`research`** (9) — `duckduckgo-search`, `fetch`, `wikipedia`, `markitdown`, `context7`, `playwright`, `git`, `git-mcp`, `time`
- **`business`** (8) — `duckduckgo-search`, `fetch`, `wikipedia`, `markitdown`, `filesystem`, `memory`, `sqlite`, `time`

### Coding & infra

- **`coding`** (8) — `filesystem`, `git-mcp`, `git`, `sequential_thinking`, `context7`, `playwright`, `chrome-devtools`, `serena`
- **`infra`** (5) — `docker`, `kubectl`, `terraform`, `filesystem`, `git-mcp`
- **`devsec`** (3) — `semgrep-mcp`, `trivy-mcp`, `gitleaks-mcp` *(lint / SAST / supply-chain checks)*

## Authoring a custom preset

Edit `zig/src/presets.zig` (Zig) and/or `src/mcp_ctl/cli.py::PRESETS` (Python) and add a one-liner:

```zig
.{ .name = "ml", .desc = "ML / data science", .mcps = &.{ "filesystem", "jupyter", "duckdb-mcp", "time" } },
```

Rebuild with `cd zig && zig build -Doptimize=ReleaseFast`. Done.

## Recommendations

- Default to `coding` or `no-key` for ambient agentic use.
- Switch to `research` when you're spelunking docs or the open-source ecosystem; `infra` when working with K8s/Terraform/Docker.
- Run `mcp-ctl preset minimal` at the end of a session to free RAM. The idle reaper does this automatically after `idle_minutes`, but explicit is fast.
- `mcp-ctl preset full` is rarely what you want — most workstations can't actually run all registered MCPs simultaneously.
