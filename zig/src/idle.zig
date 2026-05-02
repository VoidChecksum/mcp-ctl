const std = @import("std");
const cfg = @import("config.zig");
const jio = @import("json_io.zig");
const docker = @import("docker.zig");
const sot_mod = @import("sot.zig");
const sync_mod = @import("sync.zig");
const app_cfg = @import("app_config.zig");

fn activityPath(a: std.mem.Allocator) ![]u8 {
    return cfg.joinHome(a, ".config/mcp-ctl/activity.json");
}

/// ISO 8601 like Python's datetime.isoformat() — "YYYY-MM-DDTHH:MM:SS".
pub fn isoNow(a: std.mem.Allocator) ![]u8 {
    const ts = std.time.timestamp();
    const epoch_secs = std.time.epoch.EpochSeconds{ .secs = @intCast(ts) };
    const day_secs = epoch_secs.getDaySeconds();
    const epoch_day = epoch_secs.getEpochDay();
    const yd = epoch_day.calculateYearDay();
    const md = yd.calculateMonthDay();
    return std.fmt.allocPrint(a, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}", .{
        yd.year,
        @intFromEnum(md.month),
        md.day_index + 1,
        day_secs.getHoursIntoDay(),
        day_secs.getMinutesIntoHour(),
        day_secs.getSecondsIntoMinute(),
    });
}

/// Parse ISO 8601 (subset: YYYY-MM-DDTHH:MM:SS[.frac][Z]) → unix seconds. Returns null on parse failure.
pub fn parseIso(s: []const u8) ?i64 {
    if (s.len < 19) return null;
    const year = std.fmt.parseInt(i32, s[0..4], 10) catch return null;
    const month = std.fmt.parseInt(u8, s[5..7], 10) catch return null;
    const day = std.fmt.parseInt(u8, s[8..10], 10) catch return null;
    const hour = std.fmt.parseInt(u8, s[11..13], 10) catch return null;
    const minute = std.fmt.parseInt(u8, s[14..16], 10) catch return null;
    const second = std.fmt.parseInt(u8, s[17..19], 10) catch return null;
    // days since 1970 — use Howard Hinnant's algorithm
    var y: i32 = year;
    const m: i32 = month;
    if (m <= 2) y -= 1;
    const era = @divFloor(if (y >= 0) y else y - 399, 400);
    const yoe: u32 = @intCast(y - era * 400);
    const m_adj: u32 = @intCast(if (m > 2) m - 3 else m + 9);
    const doy = (153 * m_adj + 2) / 5 + @as(u32, day) - 1;
    const doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    const days = era * 146097 + @as(i64, doe) - 719468;
    return days * 86400 + @as(i64, hour) * 3600 + @as(i64, minute) * 60 + @as(i64, second);
}

pub fn reap(a: std.mem.Allocator, quiet: bool) !usize {
    const stdout = std.io.getStdOut().writer();
    const conf = try app_cfg.load(a);
    const ap = try activityPath(a);
    defer a.free(ap);
    var act_p = try jio.load(a, ap);
    if (act_p.value != .object) act_p.value = .{ .object = std.json.ObjectMap.init(a) };

    const containers = try docker.running(a);
    const now_ts = std.time.timestamp();
    const now_iso = try isoNow(a);
    var reaped: usize = 0;

    for (containers) |c| {
        const cpu = docker.cpuPercent(a, c.name);
        if (cpu > 0.5) {
            var entry = std.json.ObjectMap.init(a);
            try entry.put("ts", .{ .string = try a.dupe(u8, now_iso) });
            try entry.put("cpu", .{ .float = cpu });
            try act_p.value.object.put(try a.dupe(u8, c.name), .{ .object = entry });
        } else {
            const prev = act_p.value.object.get(c.name);
            const last_iso: ?[]const u8 = blk: {
                if (prev) |p| if (p == .object) {
                    if (p.object.get("ts")) |t| if (t == .string) break :blk t.string;
                };
                break :blk null;
            };
            if (last_iso == null) {
                var entry = std.json.ObjectMap.init(a);
                try entry.put("ts", .{ .string = try a.dupe(u8, now_iso) });
                try entry.put("cpu", .{ .float = 0 });
                try act_p.value.object.put(try a.dupe(u8, c.name), .{ .object = entry });
            } else {
                const last_ts = parseIso(last_iso.?) orelse now_ts;
                const idle_min: f64 = @as(f64, @floatFromInt(now_ts - last_ts)) / 60.0;
                const threshold: f64 = @floatFromInt(app_cfg.idleFor(conf, c.name));
                if (idle_min >= threshold) {
                    if (!quiet) try stdout.print("  💀 {s}: idle {d:.0}m ≥ {d:.0}m → reaping\n", .{ c.name, idle_min, threshold });
                    docker.stopContainer(a, c.name);
                    var sot_p = try sot_mod.load(a);
                    if (sot_p.value == .object) {
                        if (sot_p.value.object.getPtr(c.name)) |entry| {
                            if (entry.* == .object) try entry.object.put("disabled", .{ .bool = true });
                            try sot_mod.save(a, sot_p.value);
                            _ = try sync_mod.syncAll(a, sot_p.value);
                        }
                    }
                    _ = act_p.value.object.swapRemove(c.name);
                    reaped += 1;
                }
            }
        }
    }
    try jio.save(a, ap, act_p.value);
    return reaped;
}
