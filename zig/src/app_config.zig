const std = @import("std");
const cfg = @import("config.zig");
const jio = @import("json_io.zig");

pub const Config = struct {
    idle_minutes: i64 = 15,
    auto_heal: bool = true,
    watch_interval: i64 = 120,
    per_mcp_idle: std.json.Value, // ObjectMap of name→int
};

pub fn path(a: std.mem.Allocator) ![]u8 {
    return cfg.joinHome(a, ".config/mcp-ctl/config.json");
}

pub fn load(a: std.mem.Allocator) !Config {
    const p = try path(a);
    defer a.free(p);
    var parsed = try jio.load(a, p);
    var out = Config{
        .per_mcp_idle = .{ .object = std.json.ObjectMap.init(a) },
    };
    if (parsed.value != .object) return out;
    if (parsed.value.object.get("idle_minutes")) |v| if (v == .integer) {
        out.idle_minutes = v.integer;
    };
    if (parsed.value.object.get("auto_heal")) |v| if (v == .bool) {
        out.auto_heal = v.bool;
    };
    if (parsed.value.object.get("watch_interval")) |v| if (v == .integer) {
        out.watch_interval = v.integer;
    };
    if (parsed.value.object.get("per_mcp_idle")) |v| if (v == .object) {
        out.per_mcp_idle = try jio.cloneValue(a, v);
    };
    return out;
}

pub fn save(a: std.mem.Allocator, c: Config) !void {
    const p = try path(a);
    defer a.free(p);
    var root = std.json.ObjectMap.init(a);
    try root.put("idle_minutes", .{ .integer = c.idle_minutes });
    try root.put("auto_heal", .{ .bool = c.auto_heal });
    try root.put("watch_interval", .{ .integer = c.watch_interval });
    try root.put("per_mcp_idle", c.per_mcp_idle);
    try jio.save(a, p, .{ .object = root });
}

/// Get idle threshold (minutes) for a container, falling back to global.
pub fn idleFor(c: Config, name: []const u8) i64 {
    if (c.per_mcp_idle == .object) {
        if (c.per_mcp_idle.object.get(name)) |v| {
            if (v == .integer) return v.integer;
            if (v == .float) return @intFromFloat(v.float);
        }
    }
    return c.idle_minutes;
}
