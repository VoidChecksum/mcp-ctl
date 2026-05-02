const std = @import("std");
const cfg = @import("config.zig");
const jio = @import("json_io.zig");
const sot_mod = @import("sot.zig");
const sync_mod = @import("sync.zig");
const presets = @import("presets.zig");
const opencode = @import("opencode.zig");
const backup_mod = @import("backup.zig");
const docker = @import("docker.zig");
const daemons_mod = @import("daemons.zig");
const watch_mod = @import("watch.zig");
const health_mod = @import("health.zig");
const idle_mod = @import("idle.zig");
const app_cfg = @import("app_config.zig");

const USAGE =
    \\mcp-ctl — Zero-intervention MCP lifecycle manager (Zig port)
    \\
    \\Commands:
    \\  list / ls / status         Status dashboard
    \\  on <name> [...]            Enable + sync
    \\  off <name> [...]           Disable + sync
    \\  toggle <name>              Flip enabled state
    \\  preset <group>             Activate preset
    \\  presets [-v]               List presets
    \\  sync                       Force sync → all CLIs
    \\  import                     Pull from CLIs into SOT
    \\  targets                    Show managed CLIs
    \\  search <q>                 Find MCPs
    \\  add <name> <cmd> [args...] Register new MCP
    \\  rm <name>                  Remove MCP
    \\  backup / restore           Snapshot + restore configs
    \\  running                    Daemons + docker MCP containers
    \\  start <name>               Start daemon/docker container
    \\  stop <name>                Stop daemon/docker container
    \\  deps <name>                Dependencies + daemon status
    \\  health                     Check enabled, restart crashed
    \\  watch                      One scan cycle (fs + docker + heal + reap)
    \\  daemon                     Long-running watch loop
    \\  config [...]               Get/set idle/heal/interval/per-mcp idle
    \\
;

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const alloc = gpa.allocator();

    var arena = std.heap.ArenaAllocator.init(alloc);
    defer arena.deinit();
    const a = arena.allocator();

    const argv = try std.process.argsAlloc(a);
    if (argv.len < 2) {
        try std.io.getStdOut().writeAll(USAGE);
        return;
    }
    const cmd = argv[1];
    const args = argv[2..];

    // Load SOT
    var sot_value = blk: {
        const p = try sot_mod.load(a);
        break :blk p.value;
    };
    if (sot_value != .object) sot_value = .{ .object = std.json.ObjectMap.init(a) };

    // If SOT empty and not import, do import_all + save (matches Python bootstrap).
    if (sot_value.object.count() == 0 and !std.mem.eql(u8, cmd, "import")) {
        sot_value = try importAll(a);
        try sot_mod.save(a, sot_value);
        std.debug.print("Imported {d} MCPs.\n\n", .{sot_value.object.count()});
    }

    // Load registry (may be empty)
    const reg_path = try cfg.registryPath(a);
    var reg_val = blk: {
        const p = try jio.load(a, reg_path);
        break :blk p.value;
    };
    if (reg_val != .object) reg_val = .{ .object = std.json.ObjectMap.init(a) };

    const stdout = std.io.getStdOut().writer();

    if (eqAny(cmd, &.{ "list", "ls", "status" })) {
        try cmdList(a, stdout, sot_value, reg_val);
    } else if (std.mem.eql(u8, cmd, "on")) {
        if (args.len == 0) std.process.exit(1);
        _ = backup_mod.snapshot(a) catch {};
        for (args) |n| {
            if (sot_value.object.getPtr(n)) |entry| {
                if (entry.* == .object) try entry.object.put("disabled", .{ .bool = false });
                try stdout.print("  ✅ {s}\n", .{n});
            } else {
                try stdout.print("  ⚪ {s} not found\n", .{n});
            }
        }
        try sot_mod.save(a, sot_value);
        const r = try sync_mod.syncAll(a, sot_value);
        try stdout.print("\n  → {d} CLIs synced. 🔄 Restart sessions.\n", .{r.items.len});
    } else if (std.mem.eql(u8, cmd, "off")) {
        if (args.len == 0) std.process.exit(1);
        _ = backup_mod.snapshot(a) catch {};
        for (args) |n| {
            if (sot_value.object.getPtr(n)) |entry| {
                if (entry.* == .object) try entry.object.put("disabled", .{ .bool = true });
                try stdout.print("  ❌ {s}\n", .{n});
            }
        }
        try sot_mod.save(a, sot_value);
        const r = try sync_mod.syncAll(a, sot_value);
        try stdout.print("\n  → {d} CLIs synced. 🔄 Restart sessions.\n", .{r.items.len});
    } else if (std.mem.eql(u8, cmd, "toggle")) {
        if (args.len == 0) std.process.exit(1);
        _ = backup_mod.snapshot(a) catch {};
        const n = args[0];
        if (sot_value.object.getPtr(n)) |entry| {
            const was_off = sot_mod.isDisabled(entry.*);
            if (entry.* == .object) try entry.object.put("disabled", .{ .bool = !was_off });
            if (was_off) try stdout.print("  ✅ {s}\n", .{n}) else try stdout.print("  ❌ {s}\n", .{n});
            try sot_mod.save(a, sot_value);
            _ = try sync_mod.syncAll(a, sot_value);
            try stdout.writeAll("  → Synced.\n");
        }
    } else if (std.mem.eql(u8, cmd, "preset")) {
        if (args.len == 0) {
            try printPresetList(stdout, false);
            return;
        }
        const g = args[0];
        if (std.mem.eql(u8, g, "full")) {
            _ = backup_mod.snapshot(a) catch {};
            var it = sot_value.object.iterator();
            while (it.next()) |e| {
                if (e.value_ptr.* == .object) try e.value_ptr.object.put("disabled", .{ .bool = false });
            }
            try sot_mod.save(a, sot_value);
            _ = try sync_mod.syncAll(a, sot_value);
            try stdout.print("  All {d} on. 🔄 Restart.\n", .{sot_value.object.count()});
        } else if (std.mem.eql(u8, g, "minimal")) {
            _ = backup_mod.snapshot(a) catch {};
            var it = sot_value.object.iterator();
            while (it.next()) |e| {
                const tier = registryTier(reg_val, e.key_ptr.*);
                if (e.value_ptr.* == .object) try e.value_ptr.object.put("disabled", .{ .bool = tier != 0 });
            }
            try sot_mod.save(a, sot_value);
            _ = try sync_mod.syncAll(a, sot_value);
            try stdout.writeAll("  Minimal. 🔄 Restart.\n");
        } else if (presets.find(g)) |p| {
            _ = backup_mod.snapshot(a) catch {};
            try stdout.print("Activating: {s} — {s}\n", .{ p.name, p.desc });
            for (p.mcps) |mn| {
                if (sot_value.object.getPtr(mn)) |entry| {
                    if (entry.* == .object) try entry.object.put("disabled", .{ .bool = false });
                    try stdout.print("  ✅ {s}\n", .{mn});
                }
            }
            try sot_mod.save(a, sot_value);
            _ = try sync_mod.syncAll(a, sot_value);
            try stdout.writeAll("\n  → Synced. 🔄 Restart.\n");
        } else {
            try stdout.print("Unknown: {s}\n", .{g});
        }
    } else if (std.mem.eql(u8, cmd, "presets")) {
        var verbose = false;
        for (args) |x| if (std.mem.eql(u8, x, "-v")) {
            verbose = true;
        };
        try printPresetList(stdout, verbose);
    } else if (std.mem.eql(u8, cmd, "search")) {
        if (args.len == 0) std.process.exit(1);
        var qbuf = std.ArrayList(u8).init(a);
        for (args, 0..) |x, i| {
            if (i > 0) try qbuf.append(' ');
            try qbuf.appendSlice(x);
        }
        const q = try toLower(a, qbuf.items);
        const names = try sortedKeys(a, sot_value.object);
        for (names) |n| {
            const r = if (reg_val.object.get(n)) |x| x else std.json.Value{ .object = std.json.ObjectMap.init(a) };
            const desc = strField(r, "desc");
            const grp = arrJoin(a, r, "group") catch "";
            const hay_raw = try std.fmt.allocPrint(a, "{s} {s} {s}", .{ n, desc, grp });
            const hay = try toLower(a, hay_raw);
            if (std.mem.indexOf(u8, hay, q) != null) {
                const dis = sot_mod.isDisabled(sot_value.object.get(n).?);
                const t_str = tierStr(r);
                const desc_clip = clip(desc, 40);
                try stdout.print("  {s} T{s} {s:<35}  {s}\n", .{ if (dis) "❌" else "✅", t_str, n, desc_clip });
            }
        }
    } else if (std.mem.eql(u8, cmd, "add")) {
        if (args.len < 2) std.process.exit(1);
        _ = backup_mod.snapshot(a) catch {};
        var entry = std.json.ObjectMap.init(a);
        try entry.put("command", .{ .string = try a.dupe(u8, args[1]) });
        var arr = std.json.Array.init(a);
        if (args.len > 2) for (args[2..]) |x| try arr.append(.{ .string = try a.dupe(u8, x) });
        try entry.put("args", .{ .array = arr });
        try entry.put("disabled", .{ .bool = true });
        try sot_value.object.put(try a.dupe(u8, args[0]), .{ .object = entry });
        try sot_mod.save(a, sot_value);
        _ = try sync_mod.syncAll(a, sot_value);
        try stdout.print("  ✅ {s} added → {d} CLIs. Run: mcp-ctl on {s}\n", .{ args[0], cfg.SYNC_TARGETS.len, args[0] });
    } else if (std.mem.eql(u8, cmd, "rm")) {
        if (args.len == 0) std.process.exit(1);
        _ = backup_mod.snapshot(a) catch {};
        if (sot_value.object.contains(args[0])) {
            _ = sot_value.object.swapRemove(args[0]);
            try sot_mod.save(a, sot_value);
            _ = try sync_mod.syncAll(a, sot_value);
            try stdout.print("  ✅ {s} removed\n", .{args[0]});
        }
    } else if (std.mem.eql(u8, cmd, "sync")) {
        _ = backup_mod.snapshot(a) catch {};
        const r = try sync_mod.syncAll(a, sot_value);
        try stdout.print("Synced {d} MCPs → {d} CLIs. 🔄 Restart.\n", .{ sot_value.object.count(), r.items.len });
    } else if (std.mem.eql(u8, cmd, "import")) {
        _ = backup_mod.snapshot(a) catch {};
        const imp = try importAll(a);
        var new: usize = 0;
        var it = imp.object.iterator();
        while (it.next()) |e| {
            if (!sot_value.object.contains(e.key_ptr.*)) {
                try sot_value.object.put(try a.dupe(u8, e.key_ptr.*), try jio.cloneValue(a, e.value_ptr.*));
                new += 1;
            }
        }
        try sot_mod.save(a, sot_value);
        try stdout.print("Imported {d} new ({d} total)\n", .{ new, sot_value.object.count() });
    } else if (std.mem.eql(u8, cmd, "targets")) {
        // Sorted by name like Python.
        var idxs: [cfg.SYNC_TARGETS.len]usize = undefined;
        for (0..cfg.SYNC_TARGETS.len) |i| idxs[i] = i;
        std.mem.sort(usize, &idxs, {}, struct {
            fn lt(_: void, x: usize, y: usize) bool {
                return std.mem.order(u8, cfg.SYNC_TARGETS[x].name, cfg.SYNC_TARGETS[y].name) == .lt;
            }
        }.lt);
        const home = try cfg.home(a);
        for (idxs) |i| {
            const t = cfg.SYNC_TARGETS[i];
            const tp = try cfg.targetPath(a, t);
            const exists = blk: {
                const f = std.fs.openFileAbsolute(tp, .{}) catch break :blk false;
                f.close();
                break :blk true;
            };
            var count_str: []const u8 = "";
            if (exists) {
                var p = try jio.load(a, tp);
                const key = cfg.targetMcpKey(t.name);
                var cnt: usize = 0;
                if (p.value == .object) {
                    if (p.value.object.get(key)) |v| if (v == .object) {
                        cnt = v.object.count();
                    };
                }
                count_str = try std.fmt.allocPrint(a, "({d} MCPs)", .{cnt});
            }
            // Replace HOME prefix with ~
            var disp = tp;
            if (std.mem.startsWith(u8, tp, home)) {
                disp = try std.fmt.allocPrint(a, "~{s}", .{tp[home.len..]});
            }
            try stdout.print("  {s} {s:<20} {s} {s}\n", .{ if (exists) "✅" else "❌", t.name, disp, count_str });
        }
    } else if (std.mem.eql(u8, cmd, "running")) {
        try cmdRunning(a, stdout);
    } else if (std.mem.eql(u8, cmd, "start")) {
        if (args.len == 0) std.process.exit(1);
        try cmdStart(a, args[0]);
    } else if (std.mem.eql(u8, cmd, "stop")) {
        if (args.len == 0) std.process.exit(1);
        try cmdStop(a, args[0]);
    } else if (std.mem.eql(u8, cmd, "deps")) {
        if (args.len == 0) std.process.exit(1);
        try cmdDeps(a, stdout, args[0], reg_val);
    } else if (std.mem.eql(u8, cmd, "health")) {
        try health_mod.cmdHealth(a);
    } else if (std.mem.eql(u8, cmd, "watch")) {
        const r = try watch_mod.scan(a, false);
        const h = try health_mod.check(a, false);
        const rp = try idle_mod.reap(a, false);
        try stdout.print("Watch: {d} new MCPs, {d} new daemons, {d} healed, {d} reaped\n", .{ r.mcps, r.daemons, h, rp });
    } else if (std.mem.eql(u8, cmd, "daemon")) {
        try cmdDaemon(a);
    } else if (std.mem.eql(u8, cmd, "config")) {
        try cmdConfig(a, stdout, args);
    } else if (std.mem.eql(u8, cmd, "backup")) {
        const bd = try backup_mod.snapshot(a);
        try stdout.print("✅ {s}\n", .{bd});
    } else if (std.mem.eql(u8, cmd, "restore")) {
        try backup_mod.restoreLatest(a);
    } else {
        try stdout.print("Unknown: {s}\n", .{cmd});
        try std.io.getStdOut().writeAll(USAGE);
        std.process.exit(1);
    }
}

fn cmdList(a: std.mem.Allocator, stdout: anytype, sot_value: std.json.Value, reg_val: std.json.Value) !void {
    const Tier = struct { name: []const u8, enabled: bool, desc: []const u8 };
    var tiers: [3]std.ArrayList(Tier) = .{
        std.ArrayList(Tier).init(a),
        std.ArrayList(Tier).init(a),
        std.ArrayList(Tier).init(a),
    };

    const names = try sortedKeys(a, sot_value.object);
    for (names) |n| {
        const entry = sot_value.object.get(n).?;
        const r = if (reg_val.object.get(n)) |x| x else std.json.Value{ .object = std.json.ObjectMap.init(a) };
        const t = tierFromVal(r);
        const enabled = !sot_mod.isDisabled(entry);
        var desc: []const u8 = strField(r, "desc");
        if (desc.len == 0) {
            // fallback to entry.command
            if (entry == .object) {
                if (entry.object.get("command")) |c| {
                    if (c == .string) desc = c.string;
                }
            }
            if (desc.len == 0) desc = "?";
        }
        try tiers[t].append(.{ .name = n, .enabled = enabled, .desc = clip(desc, 42) });
    }

    const tier_names = [_][]const u8{ "CORE (always on)", "ON-DEMAND", "HEAVY (auto-daemon)" };
    for (0..3) |t| {
        var on: usize = 0;
        for (tiers[t].items) |it| if (it.enabled) {
            on += 1;
        };
        try stdout.print("\n{s}\n  TIER {d}: {s}  ({d} on, {d} off)\n{s}\n", .{
            "================================================================================",
            t,
            tier_names[t],
            on,
            tiers[t].items.len - on,
            "================================================================================",
        });
        for (tiers[t].items) |it| {
            const mark = if (it.enabled) "✅ ON " else "❌ OFF";
            try stdout.print("  {s}  {s:<35}  {s}\n", .{ mark, it.name, it.desc });
        }
    }

    var on_total: usize = 0;
    var it2 = sot_value.object.iterator();
    while (it2.next()) |e| if (!sot_mod.isDisabled(e.value_ptr.*)) {
        on_total += 1;
    };
    var clis_present: usize = 0;
    for (cfg.SYNC_TARGETS) |t| {
        const tp = try cfg.targetPath(a, t);
        const f = std.fs.openFileAbsolute(tp, .{}) catch continue;
        f.close();
        clis_present += 1;
    }
    try stdout.print("\n  {d} MCPs | {d} on | {d} off | {d} CLIs\n", .{ sot_value.object.count(), on_total, sot_value.object.count() - on_total, clis_present });
}

fn printPresetList(stdout: anytype, verbose: bool) !void {
    const names = try presets.sortedNames(std.heap.page_allocator);
    defer std.heap.page_allocator.free(names);
    for (names) |n| {
        const p = presets.find(n).?;
        try stdout.print("  {s:<12} ({d:>2}) {s}\n", .{ p.name, p.mcps.len, p.desc });
        if (verbose) for (p.mcps) |m| try stdout.print("               - {s}\n", .{m});
    }
}

fn importAll(a: std.mem.Allocator) !std.json.Value {
    var out = std.json.ObjectMap.init(a);
    for (cfg.SYNC_TARGETS) |t| {
        const tp = try cfg.targetPath(a, t);
        var p = try jio.load(a, tp);
        if (p.value != .object) continue;
        const key = cfg.targetMcpKey(t.name);
        const sub = p.value.object.get(key) orelse continue;
        if (sub != .object) continue;
        var it = sub.object.iterator();
        while (it.next()) |e| {
            const n = e.key_ptr.*;
            const c = e.value_ptr.*;
            if (c != .object) continue;
            if (out.contains(n)) continue;
            const val = if (std.mem.eql(u8, t.name, "opencode")) try opencode.fromOpencode(a, c) else try jio.cloneValue(a, c);
            try out.put(try a.dupe(u8, n), val);
        }
    }
    return .{ .object = out };
}

fn registryTier(reg_val: std.json.Value, name: []const u8) u8 {
    if (reg_val != .object) return 2;
    const r = reg_val.object.get(name) orelse return 2;
    return tierFromVal(r);
}

fn tierFromVal(r: std.json.Value) u8 {
    if (r != .object) return 2;
    const t = r.object.get("tier") orelse return 2;
    return switch (t) {
        .integer => |i| @intCast(@max(0, @min(2, i))),
        .float => |f| @intFromFloat(@max(@as(f64, 0), @min(@as(f64, 2), f))),
        else => 2,
    };
}

fn tierStr(r: std.json.Value) []const u8 {
    if (r != .object) return "?";
    const t = r.object.get("tier") orelse return "?";
    return switch (t) {
        .integer => |i| switch (i) {
            0 => "0",
            1 => "1",
            2 => "2",
            else => "?",
        },
        else => "?",
    };
}

fn strField(v: std.json.Value, key: []const u8) []const u8 {
    if (v != .object) return "";
    const x = v.object.get(key) orelse return "";
    return if (x == .string) x.string else "";
}

fn arrJoin(a: std.mem.Allocator, v: std.json.Value, key: []const u8) ![]u8 {
    if (v != .object) return try a.dupe(u8, "");
    const x = v.object.get(key) orelse return try a.dupe(u8, "");
    if (x != .array) return try a.dupe(u8, "");
    var buf = std.ArrayList(u8).init(a);
    for (x.array.items, 0..) |it, i| {
        if (i > 0) try buf.append(' ');
        if (it == .string) try buf.appendSlice(it.string);
    }
    return buf.toOwnedSlice();
}

fn clip(s: []const u8, n: usize) []const u8 {
    return if (s.len <= n) s else s[0..n];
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

fn eqAny(s: []const u8, opts: []const []const u8) bool {
    for (opts) |o| if (std.mem.eql(u8, s, o)) return true;
    return false;
}

fn cmdRunning(a: std.mem.Allocator, stdout: anytype) !void {
    const daemons = try daemons_mod.load(a);
    try stdout.writeAll("Daemons:\n");
    if (daemons == .object) {
        const names = try sortedKeys(a, daemons.object);
        for (names) |n| {
            const r = daemons_mod.isRunning(a, daemons, n);
            const desc_v = daemons.object.get(n).?.object.get("desc") orelse std.json.Value{ .string = "" };
            const desc = if (desc_v == .string) desc_v.string else "";
            try stdout.print("  {s} {s:<25} {s}\n", .{ if (r) "✅" else "❌", n, desc });
        }
    }
    try stdout.writeAll("\nDocker MCP containers:\n");
    const cont = try docker.running(a);
    if (cont.len == 0) {
        try stdout.writeAll("  (none)\n");
    } else {
        for (cont) |c| try stdout.print("  🐳 {s:<25} {s}\n", .{ c.name, c.status });
    }
}

fn cmdStart(a: std.mem.Allocator, name: []const u8) !void {
    const stdout = std.io.getStdOut().writer();
    const daemons = try daemons_mod.load(a);
    var m2d = try daemons_mod.mcpToDaemon(a, daemons);
    defer m2d.deinit();
    if (daemons.object.contains(name)) {
        _ = daemons_mod.start(a, daemons, name, false);
        return;
    }
    if (m2d.get(name)) |dn| {
        _ = daemons_mod.start(a, daemons, dn, false);
        return;
    }
    const imgs = try docker.images(a);
    for (imgs) |img| {
        if (std.mem.eql(u8, img, name)) {
            _ = docker.startContainer(a, name, null);
            try stdout.print("  🐳 {s} started\n", .{name});
            return;
        }
    }
    try stdout.print("  ⚪ No daemon for {s}\n", .{name});
}

fn cmdStop(a: std.mem.Allocator, name: []const u8) !void {
    const stdout = std.io.getStdOut().writer();
    const daemons = try daemons_mod.load(a);
    var m2d = try daemons_mod.mcpToDaemon(a, daemons);
    defer m2d.deinit();
    if (daemons.object.contains(name)) {
        daemons_mod.stop(a, daemons, name, false);
        return;
    }
    if (m2d.get(name)) |dn| {
        daemons_mod.stop(a, daemons, dn, false);
        return;
    }
    docker.stopContainer(a, name);
    try stdout.print("  🛑 {s}\n", .{name});
}

fn cmdDeps(a: std.mem.Allocator, stdout: anytype, name: []const u8, reg_val: std.json.Value) !void {
    const daemons = try daemons_mod.load(a);
    var m2d = try daemons_mod.mcpToDaemon(a, daemons);
    defer m2d.deinit();
    const reg_entry = if (reg_val == .object) reg_val.object.get(name) else null;
    var deps_list: []const std.json.Value = &.{};
    if (reg_entry) |re| if (re == .object) {
        if (re.object.get("deps")) |d| if (d == .array) {
            deps_list = d.array.items;
        };
    };
    const dn = m2d.get(name);
    try stdout.print("{s}:\n", .{name});
    if (deps_list.len > 0) {
        try stdout.writeAll("  Deps: ");
        for (deps_list, 0..) |x, i| {
            if (i > 0) try stdout.writeAll(", ");
            if (x == .string) try stdout.writeAll(x.string);
        }
        try stdout.writeAll("\n");
    }
    if (dn) |d| {
        const r = daemons_mod.isRunning(a, daemons, d);
        try stdout.print("  Daemon: {s} ({s})\n", .{ d, if (r) "✅ running" else "❌ stopped" });
    }
    if (deps_list.len == 0 and dn == null) try stdout.writeAll("  No dependencies. Lightweight.\n");
}

fn cmdConfig(a: std.mem.Allocator, stdout: anytype, args: []const []const u8) !void {
    var c = try app_cfg.load(a);
    if (args.len == 0) {
        try stdout.print("  idle_minutes: {d}\n", .{c.idle_minutes});
        try stdout.print("  auto_heal: {s}\n", .{if (c.auto_heal) "true" else "false"});
        try stdout.print("  watch_interval: {d}s\n", .{c.watch_interval});
        if (c.per_mcp_idle == .object and c.per_mcp_idle.object.count() > 0) {
            var buf = std.ArrayList(u8).init(a);
            try std.json.stringify(c.per_mcp_idle, .{}, buf.writer());
            try stdout.print("  per_mcp_idle: {s}\n", .{buf.items});
        }
        return;
    }
    if (std.mem.eql(u8, args[0], "idle")) {
        if (args.len == 2) {
            c.idle_minutes = try std.fmt.parseInt(i64, args[1], 10);
            try app_cfg.save(a, c);
            try stdout.print("  Global idle → {s}min\n", .{args[1]});
        } else if (args.len == 3) {
            const v = try std.fmt.parseInt(i64, args[2], 10);
            try c.per_mcp_idle.object.put(try a.dupe(u8, args[1]), .{ .integer = v });
            try app_cfg.save(a, c);
            try stdout.print("  {s} idle → {s}min\n", .{ args[1], args[2] });
        }
    } else if (std.mem.eql(u8, args[0], "heal")) {
        if (args.len > 1) {
            const lower = try toLower(a, args[1]);
            c.auto_heal = std.mem.eql(u8, lower, "true") or std.mem.eql(u8, lower, "on") or std.mem.eql(u8, lower, "1") or std.mem.eql(u8, lower, "yes");
        } else {
            c.auto_heal = !c.auto_heal;
        }
        try app_cfg.save(a, c);
        try stdout.print("  auto_heal → {s}\n", .{if (c.auto_heal) "true" else "false"});
    } else if (std.mem.eql(u8, args[0], "interval")) {
        if (args.len > 1) {
            c.watch_interval = try std.fmt.parseInt(i64, args[1], 10);
            try app_cfg.save(a, c);
        }
        try stdout.print("  watch_interval → {d}s\n", .{c.watch_interval});
    }
}

var g_pid_path_buf: [512]u8 = undefined;
var g_pid_path_len: usize = 0;

fn sigtermHandler(_: c_int) callconv(.C) void {
    if (g_pid_path_len > 0) {
        std.fs.deleteFileAbsolute(g_pid_path_buf[0..g_pid_path_len]) catch {};
    }
    std.process.exit(0);
}

fn cmdDaemon(a: std.mem.Allocator) !void {
    const stdout = std.io.getStdOut().writer();
    const pid = std.os.linux.getpid();
    try stdout.print("mcp-ctl daemon running (PID {d}). Ctrl+C to stop.\n", .{pid});

    const pid_path = try cfg.joinHome(a, ".config/mcp-ctl/daemon.pid");
    @memcpy(g_pid_path_buf[0..pid_path.len], pid_path);
    g_pid_path_len = pid_path.len;

    var pid_obj = std.json.ObjectMap.init(a);
    try pid_obj.put("pid", .{ .integer = pid });
    const iso = try idle_mod.isoNow(a);
    try pid_obj.put("started", .{ .string = iso });
    try jio.save(a, pid_path, .{ .object = pid_obj });

    var act = std.posix.Sigaction{
        .handler = .{ .handler = sigtermHandler },
        .mask = std.posix.empty_sigset,
        .flags = 0,
    };
    try std.posix.sigaction(std.posix.SIG.TERM, &act, null);
    try std.posix.sigaction(std.posix.SIG.INT, &act, null);

    while (true) {
        _ = watch_mod.scan(a, true) catch null;
        _ = health_mod.check(a, true) catch 0;
        _ = idle_mod.reap(a, true) catch 0;
        const conf = try app_cfg.load(a);
        const secs: u64 = @intCast(@max(@as(i64, 1), conf.watch_interval));
        std.time.sleep(secs * std.time.ns_per_s);
    }
}
