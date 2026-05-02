const std = @import("std");
const cfg = @import("config.zig");
const jio = @import("json_io.zig");
const opencode = @import("opencode.zig");

pub const SyncResult = struct {
    name: []const u8,
    path: []const u8,
    count: usize,
};

/// Sync SOT into all targets. Mirrors Python sync().
/// `sot_value` must be an object Value.
pub fn syncAll(allocator: std.mem.Allocator, sot_value: std.json.Value) !std.ArrayList(SyncResult) {
    var results = std.ArrayList(SyncResult).init(allocator);

    if (sot_value != .object) return results;

    for (cfg.SYNC_TARGETS) |t| {
        const tp = try cfg.targetPath(allocator, t);
        // dir create
        if (std.fs.path.dirname(tp)) |d| std.fs.cwd().makePath(d) catch {};

        // load existing
        var ex_parsed = try jio.load(allocator, tp);
        defer ex_parsed.deinit();
        var ex = ex_parsed.value;
        if (ex != .object) ex = .{ .object = std.json.ObjectMap.init(allocator) };

        const key = cfg.targetMcpKey(t.name);

        const old: std.json.Value = ex.object.get(key) orelse .{ .object = std.json.ObjectMap.init(allocator) };

        var merged = std.json.ObjectMap.init(allocator);

        var it = sot_value.object.iterator();
        while (it.next()) |e| {
            const mn = e.key_ptr.*;
            const mc = e.value_ptr.*;
            // skip disabled
            var disabled = false;
            if (mc == .object) {
                if (mc.object.get("disabled")) |d| if (d == .bool) {
                    disabled = d.bool;
                };
            }
            if (disabled) continue;

            var entry: std.json.Value = undefined;
            const old_has = (old == .object) and (old.object.get(mn) != null) and (old.object.get(mn).? == .object);

            if (std.mem.eql(u8, t.name, "opencode")) {
                if (old_has) {
                    entry = try jio.cloneValue(allocator, old.object.get(mn).?);
                    if (entry.object.contains("disabled")) _ = entry.object.swapRemove("disabled");
                    var dis = false;
                    if (mc == .object) if (mc.object.get("disabled")) |d| if (d == .bool) {
                        dis = d.bool;
                    };
                    try entry.object.put("enabled", .{ .bool = !dis });
                } else {
                    entry = try opencode.toOpencode(allocator, mc);
                }
            } else if (old_has) {
                entry = try jio.cloneValue(allocator, old.object.get(mn).?);
                var dis = false;
                if (mc == .object) if (mc.object.get("disabled")) |d| if (d == .bool) {
                    dis = d.bool;
                };
                try entry.object.put("disabled", .{ .bool = dis });
            } else {
                entry = try jio.cloneValue(allocator, mc);
            }
            const k = try allocator.dupe(u8, mn);
            try merged.put(k, entry);
        }

        try ex.object.put(try allocator.dupe(u8, key), .{ .object = merged });
        if (std.mem.eql(u8, t.name, "opencode")) {
            if (ex.object.contains(cfg.MCP_KEY)) _ = ex.object.swapRemove(cfg.MCP_KEY);
        }

        try jio.save(allocator, tp, ex);
        try results.append(.{ .name = t.name, .path = tp, .count = merged.count() });
    }
    return results;
}
