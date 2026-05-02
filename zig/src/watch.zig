const std = @import("std");
const cfg = @import("config.zig");
const jio = @import("json_io.zig");
const sot_mod = @import("sot.zig");
const sync_mod = @import("sync.zig");
const docker = @import("docker.zig");
const daemons_mod = @import("daemons.zig");

const SKIP_DIRS = [_][]const u8{ "node_modules", ".git", "__pycache__", "dist", "build", ".next", ".cache", ".npm", "venv", ".venv" };

fn shouldSkip(name: []const u8) bool {
    for (SKIP_DIRS) |s| if (std.mem.eql(u8, name, s)) return true;
    return false;
}

fn scanDirs(a: std.mem.Allocator) ![][]u8 {
    const home = try cfg.home(a);
    defer a.free(home);
    var list = std.ArrayList([]u8).init(a);
    const rels = [_][]const u8{ "", "security-tools", "tools", "tools/repos", ".local/share", ".config", "projects", "code" };
    for (rels) |r| {
        if (r.len == 0) {
            try list.append(try a.dupe(u8, home));
        } else {
            try list.append(try std.fs.path.join(a, &.{ home, r }));
        }
    }
    try list.append(try a.dupe(u8, "/opt"));
    try list.append(try a.dupe(u8, "/tmp"));
    return list.toOwnedSlice();
}

/// Walk dir, depth ≤ 6, skipping SKIP_DIRS. Calls handler for each .json file under 1MB.
fn walk(a: std.mem.Allocator, root: []const u8, sot: *std.json.Value, new_count: *usize, quiet: bool) !void {
    const stdout = std.io.getStdOut().writer();
    var dir = std.fs.openDirAbsolute(root, .{ .iterate = true }) catch return;
    defer dir.close();
    var walker = dir.walk(a) catch return;
    defer walker.deinit();

    while (true) {
        const maybe = walker.next() catch continue;
        const entry = maybe orelse break;
        // depth check via path separators
        var depth: usize = 0;
        for (entry.path) |c| if (c == std.fs.path.sep) {
            depth += 1;
        };
        if (depth > 6) continue;

        // skip if any path segment is in SKIP_DIRS
        var seg_it = std.mem.tokenizeScalar(u8, entry.path, std.fs.path.sep);
        var skip = false;
        while (seg_it.next()) |seg| {
            if (shouldSkip(seg)) {
                skip = true;
                break;
            }
        }
        if (skip) continue;

        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.basename, ".json")) continue;

        const stat = entry.dir.statFile(entry.basename) catch continue;
        if (stat.size > 1_000_000) continue;

        const fp = try std.fs.path.join(a, &.{ root, entry.path });
        defer a.free(fp);

        var p = jio.load(a, fp) catch continue;
        if (p.value != .object) continue;
        const servers = p.value.object.get("mcpServers") orelse continue;
        if (servers != .object) continue;

        var it = servers.object.iterator();
        while (it.next()) |e| {
            const n = e.key_ptr.*;
            const c = e.value_ptr.*;
            if (c != .object) continue;
            if (sot.object.contains(n)) continue;
            var clone = try jio.cloneValue(a, c);
            // ensure disabled=true
            if (clone == .object) {
                if (!clone.object.contains("disabled")) try clone.object.put("disabled", .{ .bool = true });
            }
            try sot.object.put(try a.dupe(u8, n), clone);
            new_count.* += 1;
            if (!quiet) try stdout.print("  ✅ NEW: {s}\n", .{n});
        }
    }
}

pub fn scan(a: std.mem.Allocator, quiet: bool) !struct { mcps: usize, daemons: usize } {
    const stdout = std.io.getStdOut().writer();
    const sot_p = try sot_mod.load(a);
    var sot = sot_p.value;
    if (sot != .object) sot = .{ .object = std.json.ObjectMap.init(a) };
    var daemons = try daemons_mod.load(a);

    var new_mcps: usize = 0;
    var new_daemons: usize = 0;

    const dirs = try scanDirs(a);
    for (dirs) |d| {
        // verify exists
        var dh = std.fs.openDirAbsolute(d, .{}) catch continue;
        dh.close();
        walk(a, d, &sot, &new_mcps, quiet) catch {};
    }

    // Docker images → register as MCPs + daemons
    const imgs = try docker.images(a);
    for (imgs) |img| {
        // daemon name = img minus "-mcp"
        const dn = if (std.mem.endsWith(u8, img, "-mcp")) img[0 .. img.len - 4] else img;
        if (!daemons.object.contains(dn)) {
            var entry = std.json.ObjectMap.init(a);
            const check = try std.fmt.allocPrint(a, "docker ps -q -f name=^{s}$", .{img});
            const start = try std.fmt.allocPrint(a, "docker run -d --name {s} --restart unless-stopped {s}:latest", .{ img, img });
            const stop = try std.fmt.allocPrint(a, "docker stop {s} 2>/dev/null; docker rm {s} 2>/dev/null", .{ img, img });
            const desc = try std.fmt.allocPrint(a, "Docker: {s}", .{img});
            try entry.put("check", .{ .string = check });
            try entry.put("start", .{ .string = start });
            try entry.put("stop", .{ .string = stop });
            var arr = std.json.Array.init(a);
            try arr.append(.{ .string = try a.dupe(u8, img) });
            try entry.put("mcps", .{ .array = arr });
            try entry.put("desc", .{ .string = desc });
            try daemons.object.put(try a.dupe(u8, dn), .{ .object = entry });
            new_daemons += 1;
        }
        if (!sot.object.contains(img)) {
            var mcp_entry = std.json.ObjectMap.init(a);
            try mcp_entry.put("command", .{ .string = try a.dupe(u8, "docker") });
            var args = std.json.Array.init(a);
            try args.append(.{ .string = try a.dupe(u8, "run") });
            try args.append(.{ .string = try a.dupe(u8, "--rm") });
            try args.append(.{ .string = try a.dupe(u8, "-i") });
            try args.append(.{ .string = try a.dupe(u8, try std.fmt.allocPrint(a, "{s}:latest", .{img})) });
            try mcp_entry.put("args", .{ .array = args });
            try mcp_entry.put("disabled", .{ .bool = true });
            try sot.object.put(try a.dupe(u8, img), .{ .object = mcp_entry });
            new_mcps += 1;
            if (!quiet) try stdout.print("  🐳 NEW: {s}\n", .{img});
        }
    }

    if (new_daemons > 0) try daemons_mod.save(a, daemons);
    if (new_mcps > 0) {
        try sot_mod.save(a, sot);
        _ = try sync_mod.syncAll(a, sot);
    }
    return .{ .mcps = new_mcps, .daemons = new_daemons };
}
