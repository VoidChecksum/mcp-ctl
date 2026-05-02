# Architecture

A 5-minute tour of how `mcp-ctl` is wired.

## Source of truth (SOT)

```
~/.config/mcp-ctl/mcps.json
```

Pretty JSON, 2-space indent. Top-level is a flat map of `mcpName -> server-config`. Server configs use Claude-Code shape:

```json
{
  "filesystem": {
    "command": "npx",
    "args": ["-y", "@modelcontextprotocol/server-filesystem", "/home/user"],
    "disabled": false
  },
  "metasploit-mcp": {
    "command": "docker",
    "args": ["exec", "-i", "msfrpcd", "metasploit-mcp"],
    "disabled": true
  }
}
```

The `disabled` flag is **only honored in the SOT**. Disabled MCPs are *omitted* from CLI configs at sync time — many CLIs ignore the flag and try to spawn anyway, so we don't write them at all.

## Sync targets

`SYNC_TARGETS` is the canonical list of CLI config files mcp-ctl manages. See `zig/src/config.zig` and `src/mcp_ctl/cli.py` for the authoritative table — they're kept identical.

Sync writes the SOT into each target file's `mcpServers` block (or `mcp` for OpenCode). It preserves any existing keys other than `mcpServers`/`mcp` so your other settings are never clobbered.

## Daemons

```
~/.config/mcp-ctl/daemons.json
```

Recipes for backing services that one or more MCPs depend on. Each daemon entry has:

```json
{
  "ghidra": {
    "start": "docker run -d --name ghidra-server --restart unless-stopped -p 18489:18489 ghidra-mcp:latest",
    "stop":  "docker stop ghidra-server 2>/dev/null; docker rm ghidra-server 2>/dev/null",
    "check": "docker ps -q -f name=^ghidra",
    "mcps":  ["ghidra-mcp", "ghidra-mcp-lauriewired", "ghidra-mcp-http"],
    "desc":  "Ghidra"
  }
}
```

`mcp-ctl on ghidra-mcp` walks the reverse-index from MCP name → daemon name, runs `start` if `check` returns nothing. `mcp-ctl off ghidra-mcp` ref-counts: only stops the daemon when *no* enabled MCP from `mcps` remains.

Auto-discovery: any local Docker image whose name ends in `-mcp` is registered as a one-MCP daemon at next `watch` cycle.

## Idle reaper

```
~/.config/mcp-ctl/activity.json
```

Records last-seen-active timestamp + CPU% per container. Sampled by `docker stats --no-stream` once per watch cycle. Containers with sustained CPU < 0.5% for ≥ `idle_minutes` (default 15) are stopped and the matching SOT entry is set to `disabled: true`. Configurable globally and per-MCP.

## Watch cycle

`mcp-ctl watch` runs three passes in order:

1. **Discover** — walk `~`, `/opt`, `/tmp`, etc. for `.mcp.json` and `mcpServers` blocks; register new MCPs as disabled. Walk `docker images` for `*-mcp` and register as docker MCPs.
2. **Heal** — walk every enabled MCP, check if its daemon (when applicable) is running; restart if `auto_heal: true`.
3. **Reap** — score idleness for every running mcp-tagged container; stop the cold ones.

`mcp-ctl daemon` is just `watch` on a `watch_interval`-second timer with PID file + SIGTERM handling.

## Backups

Every state-mutating command (`on`, `off`, `add`, `rm`, `import`, `sync`, `preset`) snapshots all known target files + the SOT into:

```
~/.recon/mcp-backups/<UTC-stamp>/
  ├── mcps.json
  ├── claude-code--.claude.json
  ├── claude-settings--settings.json
  ├── opencode--opencode.json
  ├── ...
```

`mcp-ctl restore` rolls back to the most recent snapshot.

## Lock-free, file-based

There are no daemons sharing memory, no IPC sockets, no databases. Every operation is "read JSON files → mutate in memory → write JSON files atomically." This is fine because:

- All operations are short and human-paced (rare contention).
- File-system writes are POSIX atomic at the rename level — `mcp-ctl` writes to a temp path and renames into place.

If you ever see a partial write (e.g., crash during `sync`), `mcp-ctl restore` rolls back from the snapshot that was taken *before* the operation began.

## Why Zig + Python

Zig is the production runtime: ~3 MB binary, no Python on PATH required, fast startup, friendly to systemd units. Python is the reference implementation: short, hackable, identical behavior. CI runs `mcp-ctl list / targets / presets / sync` in both and diffs the output.

If you want to add a feature, start in Python (it's faster to iterate), then port to Zig. The Zig side is intentionally a near-mechanical translation — reading them side by side should be possible without surprises.
