const std = @import("std");

pub const Preset = struct {
    name: []const u8,
    desc: []const u8,
    mcps: []const []const u8,
};

// Curated for agentic-coding workflows. No security/RE/pentest presets ship
// upstream — add your own in your local SOT if you need them.
pub const PRESETS = [_]Preset{
    .{ .name = "no-key", .desc = "Best no-key core", .mcps = &.{ "duckduckgo-search", "fetch", "filesystem", "memory", "git-mcp", "git", "sequential_thinking", "wikipedia", "time", "markitdown", "context7", "playwright" } },
    .{ .name = "research", .desc = "No-key web/GitHub/docs research", .mcps = &.{ "duckduckgo-search", "fetch", "wikipedia", "markitdown", "context7", "playwright", "git", "git-mcp", "time" } },
    .{ .name = "coding", .desc = "Agentic coding/docs/browser", .mcps = &.{ "filesystem", "git-mcp", "git", "sequential_thinking", "context7", "playwright", "chrome-devtools", "serena" } },
    .{ .name = "business", .desc = "Business ops + local analytics", .mcps = &.{ "duckduckgo-search", "fetch", "wikipedia", "markitdown", "filesystem", "memory", "sqlite", "time" } },
    .{ .name = "infra", .desc = "Infra / containers / K8s / IaC", .mcps = &.{ "docker", "kubectl", "terraform", "filesystem", "git-mcp" } },
    .{ .name = "devsec", .desc = "Lint / SAST / supply-chain checks", .mcps = &.{ "semgrep-mcp", "trivy-mcp", "gitleaks-mcp" } },
};

pub fn find(name: []const u8) ?Preset {
    for (PRESETS) |p| if (std.mem.eql(u8, p.name, name)) return p;
    return null;
}

pub fn sortedNames(allocator: std.mem.Allocator) ![][]const u8 {
    var list = try allocator.alloc([]const u8, PRESETS.len);
    for (PRESETS, 0..) |p, i| list[i] = p.name;
    std.mem.sort([]const u8, list, {}, lessThan);
    return list;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}
