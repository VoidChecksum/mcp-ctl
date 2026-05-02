# mcp-ctl (Zig port)

Native Zig 0.13.0 port of the Python `mcp-ctl` for fast startup. Implements
the read-only and config-mutation commands. Heavy/daemon/docker/health/watch
ops shell out to `python3 -m mcp_ctl ...` as fallback.

## Build

```
cd zig
zig build -Doptimize=ReleaseFast
./zig-out/bin/mcp-ctl list
```

## Implemented natively

- `list` / `ls` / `status`
- `on <name>...`
- `off <name>...`
- `toggle <name>`
- `preset <group>` / `presets [-v]`
- `sync`
- `import`
- `targets`
- `search <q>`
- `add <name> <cmd> [args...]`
- `rm <name>`
- `backup` / `restore`

## Falls back to Python

`running`, `start`, `stop`, `health`, `watch`, `daemon`, `deps`, `config` —
exec'd as `python3 -m mcp_ctl <args>`.

## SOT path

`~/.config/mcp-ctl/mcps.json` (same as Python). Backup snapshots go to
`~/.recon/mcp-backups/<YYYYMMDD-HHMMSS>/`.
