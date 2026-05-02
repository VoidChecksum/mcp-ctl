const std = @import("std");
const cfg = @import("config.zig");

/// Snapshot all existing sync targets + SOT into ~/.recon/mcp-backups/<TS>/.
/// Returns the absolute backup directory path (caller frees).
pub fn snapshot(allocator: std.mem.Allocator) ![]u8 {
    const root = try cfg.backupDir(allocator);
    defer allocator.free(root);
    std.fs.cwd().makePath(root) catch {};

    // timestamp YYYYMMDD-HHMMSS in local time
    const now_s = std.time.timestamp();
    const ts = try formatTimestamp(allocator, now_s);
    defer allocator.free(ts);

    const bd = try std.fs.path.join(allocator, &.{ root, ts });
    std.fs.cwd().makePath(bd) catch {};

    for (cfg.SYNC_TARGETS) |t| {
        const tp = try cfg.targetPath(allocator, t);
        defer allocator.free(tp);
        const exists = blk: {
            const f = std.fs.openFileAbsolute(tp, .{}) catch break :blk false;
            f.close();
            break :blk true;
        };
        if (!exists) continue;

        const base = std.fs.path.basename(tp);
        const fname = try std.fmt.allocPrint(allocator, "{s}--{s}", .{ t.name, base });
        defer allocator.free(fname);
        const dst = try std.fs.path.join(allocator, &.{ bd, fname });
        defer allocator.free(dst);
        try copyFile(tp, dst);
    }

    const sp = try cfg.sotPath(allocator);
    defer allocator.free(sp);
    const sot_exists = blk: {
        const f = std.fs.openFileAbsolute(sp, .{}) catch break :blk false;
        f.close();
        break :blk true;
    };
    if (sot_exists) {
        const dst = try std.fs.path.join(allocator, &.{ bd, "mcps.json" });
        defer allocator.free(dst);
        try copyFile(sp, dst);
    }

    return bd;
}

fn copyFile(src: []const u8, dst: []const u8) !void {
    try std.fs.copyFileAbsolute(src, dst, .{});
}

fn formatTimestamp(allocator: std.mem.Allocator, secs: i64) ![]u8 {
    // Use UTC; close enough for backup directory naming.
    const epoch = std.time.epoch;
    const es = epoch.EpochSeconds{ .secs = @intCast(secs) };
    const day = es.getEpochDay();
    const ymd = day.calculateYearDay();
    const md = ymd.calculateMonthDay();
    const day_s = es.getDaySeconds();
    const h = day_s.getHoursIntoDay();
    const m = day_s.getMinutesIntoHour();
    const s = day_s.getSecondsIntoMinute();
    return std.fmt.allocPrint(allocator, "{d:0>4}{d:0>2}{d:0>2}-{d:0>2}{d:0>2}{d:0>2}", .{
        ymd.year,
        @intFromEnum(md.month),
        md.day_index + 1,
        h,
        m,
        s,
    });
}

/// Restore latest backup. Mirrors Python restore().
pub fn restoreLatest(allocator: std.mem.Allocator) !void {
    const root = try cfg.backupDir(allocator);
    defer allocator.free(root);

    var dir = std.fs.openDirAbsolute(root, .{ .iterate = true }) catch {
        std.debug.print("No backups.\n", .{});
        return;
    };
    defer dir.close();

    var entries = std.ArrayList([]u8).init(allocator);
    defer {
        for (entries.items) |e| allocator.free(e);
        entries.deinit();
    }

    var it = dir.iterate();
    while (try it.next()) |entry| {
        if (entry.kind == .directory) try entries.append(try allocator.dupe(u8, entry.name));
    }
    if (entries.items.len == 0) {
        std.debug.print("No backups.\n", .{});
        return;
    }
    std.mem.sort([]u8, entries.items, {}, lessThanU8);
    const latest = entries.items[entries.items.len - 1];
    const latest_path = try std.fs.path.join(allocator, &.{ root, latest });
    defer allocator.free(latest_path);

    var ldir = try std.fs.openDirAbsolute(latest_path, .{ .iterate = true });
    defer ldir.close();
    var lit = ldir.iterate();
    while (try lit.next()) |e| {
        if (e.kind != .file) continue;
        if (!std.mem.endsWith(u8, e.name, ".json")) continue;
        const src = try std.fs.path.join(allocator, &.{ latest_path, e.name });
        defer allocator.free(src);

        if (std.mem.eql(u8, e.name, "mcps.json")) {
            const sp = try cfg.sotPath(allocator);
            defer allocator.free(sp);
            if (std.fs.path.dirname(sp)) |d| std.fs.cwd().makePath(d) catch {};
            try copyFile(src, sp);
            std.debug.print("  ✅ SOT\n", .{});
            continue;
        }
        // parse "<target>--<basename>"
        const stem_end = std.mem.lastIndexOf(u8, e.name, ".json") orelse e.name.len;
        const stem = e.name[0..stem_end];
        const sep = std.mem.indexOf(u8, stem, "--") orelse continue;
        const tname = stem[0..sep];
        for (cfg.SYNC_TARGETS) |t| {
            if (std.mem.eql(u8, t.name, tname)) {
                const dst = try cfg.targetPath(allocator, t);
                defer allocator.free(dst);
                if (std.fs.path.dirname(dst)) |d| std.fs.cwd().makePath(d) catch {};
                try copyFile(src, dst);
                std.debug.print("  ✅ {s}\n", .{tname});
                break;
            }
        }
    }
    std.debug.print("🔄 Restart sessions.\n", .{});
}

fn lessThanU8(_: void, a: []u8, b: []u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}
