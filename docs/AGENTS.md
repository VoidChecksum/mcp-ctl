# Agentic Setup Guide

Per-CLI integration for `mcp-ctl`. The shared idea everywhere:

> **Your agent never edits an MCP config file by hand. It calls `mcp-ctl on <name>` (or `mcp-ctl preset <group>`) and the change propagates to every CLI you use.**

This file walks through wiring that into each major agentic CLI.

---

## 1. Claude Code (Anthropic CLI)

**Config files synced:** `~/.claude.json`, `~/.claude/settings.json`.

### Step 1 — wire mcp-ctl into your `CLAUDE.md`

Append to your global `~/.claude/CLAUDE.md` (or per-project `CLAUDE.md`):

```markdown
## MCP Auto-Activation

The agent (you) auto-manages MCPs via `mcp-ctl`.
When a task needs an MCP that is not loaded:

  mcp-ctl on <mcp-name>

Then inform the user once: "Enabled `<mcp>` for this task. Restart session for it to take effect."

Skill → MCP map (auto-act on this without asking):

| Skill / context           | Run                       |
|---------------------------|---------------------------|
| RE / decompile / malware  | mcp-ctl preset re         |
| Mobile (APK / IPA)        | mcp-ctl preset mobile     |
| Bug bounty / web pentest  | mcp-ctl preset web        |
| Recon                     | mcp-ctl preset recon      |
| Cloud / IaC / k8s         | mcp-ctl preset infra      |
| Agentic coding (default)  | mcp-ctl preset coding     |
| Research / docs / OSS     | mcp-ctl preset research   |
| Done with engagement      | mcp-ctl preset minimal    |

Rules:
- Never ask "should I enable X?" — just do it.
- Always tell the user in one line.
- On engagement shift, run `mcp-ctl preset <new-mode>` to swap loadout.
```

### Step 2 — bootstrap

```bash
mcp-ctl import
mcp-ctl preset coding
```

### Step 3 — restart Claude Code

Done. New session sees the synced MCP set.

---

## 2. OpenClaude (`@gitlawb/openclaude`)

**Config files synced:** `~/.openclaude/settings.json`, `~/.openclaude/.mcp.json`.

OpenClaude is Claude-Code-compatible; the same `CLAUDE.md` block above works. Run:

```bash
mcp-ctl import
mcp-ctl preset coding
openclaude  # restart
```

---

## 3. OMC (oh-my-claudecode)

**Config file synced:** `~/.config/claude-omc/default-mcp.json`.

OMC has its own preset/skill system. The two play well together:

- `mcp-ctl` owns *which MCPs exist and where their configs land*.
- OMC owns *how Claude Code discovers and uses them inside a session*.

Add to your OMC `CLAUDE.md`:

```markdown
## Tool: mcp-ctl

When loading a security/RE/coding skill, run the matching preset:

  mcp-ctl preset re        # for ghidra-headless, radare2-workflows, etc.
  mcp-ctl preset mobile    # for android-re, ios-re
  mcp-ctl preset web       # for offensive-sqli, dalfox-xss, burp
  mcp-ctl preset coding    # default for non-security work
```

---

## 4. Codex (OpenAI CLI)

**Config file synced:** `~/.codex/config.json`.

Codex respects standard `mcpServers` blocks. After `mcp-ctl preset <group>`, restart `codex` and the new MCP set is live.

Recommended Codex bootstrap:

```bash
mcp-ctl import
mcp-ctl on filesystem git-mcp duckduckgo-search fetch context7
codex
```

---

## 5. OpenCode

**Config files synced:** `~/.config/opencode/opencode.json`, `~/.opencode/config.json`.

OpenCode uses a different schema (`mcp` block, `local`/`remote` types, `enabled` flag). `mcp-ctl` translates transparently — you flip MCPs in SOT, OpenCode sees them in its native shape.

```bash
mcp-ctl preset coding
opencode  # restart session
```

---

## 6. Cursor

**Config file synced:** `~/.cursor/mcp.json`.

Cursor reads `mcpServers` directly. Restart Cursor after a preset change.

---

## 7. Windsurf

**Config file synced:** `~/.codeium/windsurf/mcp_config.json`.

Same as Cursor — restart Windsurf to pick up new MCPs.

---

## 8. GitHub Copilot CLI (`copilot`)

**Config files synced:** `~/.copilot/mcp.json`, `~/.config/github-copilot/mcp.json`.

> Copilot CLI MCP support is rolling out gradually. If your Copilot CLI version doesn't read those files yet, `mcp-ctl` still maintains them — they'll start being honored on the next Copilot CLI update.

```bash
mcp-ctl preset coding
copilot  # restart
```

---

## 9. Hermes Agent (Nous Research)

**Config file synced:** `~/.hermes/mcp.json`.

Hermes is YAML-config-first (`~/.hermes/config.yaml`), but its MCP block reads from `~/.hermes/mcp.json`. `mcp-ctl` writes that file directly.

For Hermes-specific tool definitions in `config.yaml`, leave them alone — `mcp-ctl` only touches `mcp.json`.

---

## 10. Pi-CLI / `omp`

**Config files synced:** `~/.pi/mcp.json`, `~/.omp/mcp.json`.

Pi-CLI also reads workspace-scoped `.mcp.json` at the CWD — that's covered by the `generic` sync target (`~/.mcp.json`). Project-specific overrides should be edited by hand in the workspace's `.mcp.json`.

---

## 11. Claude Desktop (macOS / Windows / Linux)

**Config files synced:**
- `~/.config/Claude/claude_desktop_config.json`
- `~/.config/Claude/config.json`

Restart Claude Desktop fully (not just close the window) to pick up changes.

---

## 12. MCP-Fleet

**Config file synced:** `~/.config/mcp-fleet/servers.json`.

If you orchestrate many remote MCPs through a fleet manager, `mcp-ctl` keeps its inventory in lockstep with everything else.

---

## Adding a new CLI

It's a one-line patch. In `src/mcp_ctl/cli.py`:

```python
SYNC_TARGETS = {
    ...
    "my-cli": HOME / ".my-cli" / "mcp.json",
}
```

And in `zig/src/config.zig`:

```zig
.{ .name = "my-cli", .rel = ".my-cli/mcp.json" },
```

If the CLI uses a non-standard schema (like OpenCode's `mcp` block with `local`/`remote`), add a converter in `opencode.zig` / `cli.py`'s `to_opencode_mcp` style. PRs welcome.

---

## Daily workflow

```bash
# Morning: bring everything up to date
mcp-ctl health

# Switch contexts as you work
mcp-ctl preset re        # reverse engineering work
mcp-ctl preset web       # bug bounty
mcp-ctl preset coding    # back to feature work

# End of day: free RAM
mcp-ctl preset minimal
```

The `daemon` mode automates idle-reap and auto-heal:

```bash
# One-shot
mcp-ctl daemon &

# Or via systemd user unit
systemctl --user enable --now mcp-ctl
```

Sample `~/.config/systemd/user/mcp-ctl.service`:

```ini
[Unit]
Description=mcp-ctl background watcher

[Service]
ExecStart=/usr/local/bin/mcp-ctl daemon
Restart=on-failure

[Install]
WantedBy=default.target
```
