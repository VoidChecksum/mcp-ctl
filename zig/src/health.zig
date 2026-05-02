const std = @import("std");
const sot_mod = @import("sot.zig");
const daemons_mod = @import("daemons.zig");
const docker = @import("docker.zig");
const app_cfg = @import("app_config.zig");

pub fn check(a: std.mem.Allocator, quiet: bool) !usize {
    const stdout = std.io.getStdOut().writer();
    const sot_p = try sot_mod.load(a);
    const sot = sot_p.value;
    const daemons = try daemons_mod.load(a);
    var m2d = try daemons_mod.mcpToDaemon(a, daemons);
    defer m2d.deinit();
    const conf = try app_cfg.load(a);
    const auto_heal = conf.auto_heal;
    var healed: usize = 0;
    if (sot != .object) return 0;
    var it = sot.object.iterator();
    while (it.next()) |e| {
        if (sot_mod.isDisabled(e.value_ptr.*)) continue;
        const dn = m2d.get(e.key_ptr.*) orelse continue;
        if (!daemons_mod.isRunning(a, daemons, dn)) {
            if (auto_heal) {
                if (!quiet) try stdout.print("  💊 Healing {s} (was crashed)...\n", .{dn});
                _ = daemons_mod.start(a, daemons, dn, true);
                healed += 1;
            } else {
                if (!quiet) try stdout.print("  ⚠️  {s} down (auto-heal disabled)\n", .{dn});
            }
        }
    }
    return healed;
}

/// `health` command: print every enabled MCP's daemon status + container health.
pub fn cmdHealth(a: std.mem.Allocator) !void {
    const stdout = std.io.getStdOut().writer();
    try stdout.writeAll("Health check:\n");
    const sot_p = try sot_mod.load(a);
    const sot = sot_p.value;
    const daemons = try daemons_mod.load(a);
    var m2d = try daemons_mod.mcpToDaemon(a, daemons);
    defer m2d.deinit();
    const conf = try app_cfg.load(a);

    if (sot == .object) {
        const names = try sortedKeys(a, sot.object);
        for (names) |n| {
            const v = sot.object.get(n).?;
            if (sot_mod.isDisabled(v)) continue;
            const dn = m2d.get(n) orelse continue;
            const ok = daemons_mod.isRunning(a, daemons, dn);
            try stdout.print("  {s} {s} → {s}\n", .{ if (ok) "✅" else "❌ CRASHED", n, dn });
            if (!ok and conf.auto_heal) _ = daemons_mod.start(a, daemons, dn, false);
        }
    }
    const cont = try docker.running(a);
    for (cont) |c| {
        const lower = try toLower(a, c.status);
        const healthy = std.mem.indexOf(u8, lower, "unhealthy") == null;
        try stdout.print("  {s} {s}: {s}\n", .{ if (healthy) "✅" else "⚠️  UNHEALTHY", c.name, c.status });
    }
}

fn sortedKeys(a: std.mem.Allocator, m: std.json.ObjectMap) ![][]const u8 {
    var out = try a.alloc([]const u8, m.count());
    var it = m.iterator();
    var i: usize = 0;
    while (it.next()) |e| : (i += 1) out[i] = e.key_ptr.*;
    std.mem.sort([]const u8, out, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.order(u8, x, y) == .lt;
        }
    }.lt);
    return out;
}

fn toLower(a: std.mem.Allocator, s: []const u8) ![]u8 {
    const out = try a.alloc(u8, s.len);
    for (s, 0..) |c, i| out[i] = std.ascii.toLower(c);
    return out;
}
