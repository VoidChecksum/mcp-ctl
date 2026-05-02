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

### Always-on / no-key core

These need zero credentials and form the recommended baseline for any agentic CLI.

- **`no-key`** (12) — `duckduckgo-search`, `fetch`, `filesystem`, `memory`, `git-mcp`, `git`, `sequential_thinking`, `wikipedia`, `time`, `markitdown`, `context7`, `playwright`
- **`research`** (9) — `duckduckgo-search`, `fetch`, `wikipedia`, `markitdown`, `context7`, `playwright`, `git`, `git-mcp`, `time`
- **`business`** (8) — `duckduckgo-search`, `fetch`, `wikipedia`, `markitdown`, `filesystem`, `memory`, `sqlite`, `time`

### Coding & infra

- **`coding`** (8) — `filesystem`, `git-mcp`, `git`, `sequential_thinking`, `context7`, `playwright`, `chrome-devtools`, `serena`
- **`infra`** (8) — `docker`, `kubectl`, `terraform`, `filesystem`, `git-mcp`, `semgrep-mcp`, `trivy-mcp`, `gitleaks-mcp`
- **`devsec`** (3) — `semgrep-mcp`, `trivy-mcp`, `gitleaks-mcp`

### Reverse engineering

- **`re`** (11) — `radare2-mcp`, `r2pipe-mcp`, `ghidra-mcp`, `capa-mcp`, `binwalk-mcp`, `yara-mcp`, `gdb-mcp`, `angr-mcp`, `checksec-mcp`, `pyghidra`, `ReVa`
- **`re-safe`** (7) — Local RE without docker/sudo: `pyghidra`, `ReVa`, `r2pipe-mcp`, `ghidra-mcp-http`, `checksec-mcp`, `angr`, `gdb-mcp`
- **`mobile`** (2) — `android-re-mcp`, `frida-mcp`
- **`forensic`** (2) — `volatility-mcp`, `wireshark-mcp`

### Offensive security

- **`recon`** (8) — `nmap-mcp`, `zoomeye-mcp`, `dnstwist-mcp`, `waybackurls-mcp`, `whatweb-mcp`, `maigret-mcp`, `externalattacker-mcp`, `pd-tools-mcp`
- **`web`** (6) — `ffuf-mcp`, `nuclei-mcp`, `sqlmap-mcp`, `nikto-mcp`, `externalattacker-mcp`, `turnstile-solver`
- **`exploit`** (5) — `searchsploit-mcp`, `pwntools-mcp`, `ropgadget-mcp`, `pentest-host-mcp`, `metasploit-mcp`
- **`fuzz`** (4) — `dharma-mcp`, `boofuzz-mcp`, `go-fuzzer-mcp`, `go-analyzer-mcp`
- **`network`** (3) — `nmap-mcp`, `masscan-mcp`, `wireshark-mcp`
- **`osint`** (4) — `zoomeye-mcp`, `maigret-mcp`, `otx-mcp`, `dnstwist-mcp`
- **`proxy`** (2) — `caido-mcp`, `burp-mcp`
- **`crack`** (2) — `hashcat-mcp`, `sec-hashcat-hub`
- **`web3`** (2) — `medusa-mcp`, `solazy-mcp`

## Authoring a custom preset

Edit `zig/src/presets.zig` (Zig) and/or `src/mcp_ctl/cli.py::PRESETS` (Python) and add a one-liner:

```zig
.{ .name = "ml", .desc = "ML / data science", .mcps = &.{ "filesystem", "jupyter", "duckdb-mcp", "time" } },
```

Rebuild with `cd zig && zig build -Doptimize=ReleaseFast`. Done.

## Recommendations

- Default to `coding` or `no-key` for ambient agentic use.
- Switch to a domain preset (`re`, `recon`, `web`, `mobile`) at engagement start.
- Run `mcp-ctl preset minimal` at engagement end to free RAM. The idle reaper does this automatically after `idle_minutes`, but explicit is fast.
- `mcp-ctl preset full` is rarely what you want — most workstations can't actually run all 100+ MCPs simultaneously.
