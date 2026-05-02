const std = @import("std");

pub const SyncTarget = struct {
    name: []const u8,
    rel: []const u8, // path relative to HOME
};

// Match Python SYNC_TARGETS exactly. Order preserved.
pub const SYNC_TARGETS = [_]SyncTarget{
    .{ .name = "claude-code", .rel = ".claude.json" },
    .{ .name = "claude-settings", .rel = ".claude/settings.json" },
    .{ .name = "claude-desktop", .rel = ".config/Claude/claude_desktop_config.json" },
    .{ .name = "claude-desktop2", .rel = ".config/Claude/config.json" },
    .{ .name = "claude-omc", .rel = ".config/claude-omc/default-mcp.json" },
    .{ .name = "openclaude", .rel = ".openclaude/settings.json" },
    .{ .name = "openclaude-mcp", .rel = ".openclaude/.mcp.json" },
    .{ .name = "opencode", .rel = ".config/opencode/opencode.json" },
    .{ .name = "opencode-home", .rel = ".opencode/config.json" },
    .{ .name = "codex", .rel = ".codex/config.json" },
    .{ .name = "cursor", .rel = ".cursor/mcp.json" },
    .{ .name = "windsurf", .rel = ".codeium/windsurf/mcp_config.json" },
    .{ .name = "copilot-cli", .rel = ".copilot/mcp.json" },
    .{ .name = "copilot-config", .rel = ".config/github-copilot/mcp.json" },
    .{ .name = "hermes", .rel = ".hermes/mcp.json" },
    .{ .name = "pi-cli", .rel = ".pi/mcp.json" },
    .{ .name = "pi-cli-omp", .rel = ".omp/mcp.json" },
    .{ .name = "mcp-fleet", .rel = ".config/mcp-fleet/servers.json" },
    .{ .name = "generic", .rel = ".mcp.json" },
};

pub const MCP_KEY = "mcpServers";

pub fn home(allocator: std.mem.Allocator) ![]u8 {
    if (std.process.getEnvVarOwned(allocator, "HOME")) |h| return h else |_| {
        return try allocator.dupe(u8, "/root");
    }
}

pub fn joinHome(allocator: std.mem.Allocator, rel: []const u8) ![]u8 {
    const h = try home(allocator);
    defer allocator.free(h);
    return try std.fs.path.join(allocator, &.{ h, rel });
}

pub fn sotPath(allocator: std.mem.Allocator) ![]u8 {
    return joinHome(allocator, ".config/mcp-ctl/mcps.json");
}

pub fn registryPath(allocator: std.mem.Allocator) ![]u8 {
    return joinHome(allocator, ".config/mcp-ctl/registry.json");
}

pub fn backupDir(allocator: std.mem.Allocator) ![]u8 {
    return joinHome(allocator, ".recon/mcp-backups");
}

pub fn targetMcpKey(target_name: []const u8) []const u8 {
    if (std.mem.eql(u8, target_name, "opencode")) return "mcp";
    return MCP_KEY;
}

pub fn targetPath(allocator: std.mem.Allocator, t: SyncTarget) ![]u8 {
    return joinHome(allocator, t.rel);
}
