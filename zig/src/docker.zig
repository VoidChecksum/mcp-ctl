const std = @import("std");

/// Run a command, capture stdout. Returns "" on error/timeout. Uses argv directly.
pub fn run(allocator: std.mem.Allocator, argv: []const []const u8) ![]u8 {
    var child = std.process.Child.init(argv, allocator);
    child.stdin_behavior = .Ignore;
    child.stdout_behavior = .Pipe;
    child.stderr_behavior = .Ignore;
    child.spawn() catch return try allocator.dupe(u8, "");
    const stdout = child.stdout.?.reader().readAllAlloc(allocator, 4 * 1024 * 1024) catch {
        _ = child.wait() catch {};
        return try allocator.dupe(u8, "");
    };
    _ = child.wait() catch {};
    return stdout;
}

/// Run a shell command via /bin/sh -c. Captures stdout. Returns "" on error.
pub fn runShell(allocator: std.mem.Allocator, cmd: []const u8) ![]u8 {
    return run(allocator, &.{ "/bin/sh", "-c", cmd });
}

/// Returns exit code from /bin/sh -c command. -1 on spawn error.
pub fn shellExit(allocator: std.mem.Allocator, cmd: []const u8) i32 {
    var child = std.process.Child.init(&.{ "/bin/sh", "-c", cmd }, allocator);
    child.stdin_behavior = .Ignore;
    child.stdout_behavior = .Ignore;
    child.stderr_behavior = .Ignore;
    child.spawn() catch return -1;
    const term = child.wait() catch return -1;
    return switch (term) {
        .Exited => |c| @intCast(c),
        else => -1,
    };
}

/// `docker images` filtered to *-mcp images. Returns owned slice of owned strings.
pub fn images(allocator: std.mem.Allocator) ![][]u8 {
    const out = try run(allocator, &.{ "docker", "images", "--format", "{{.Repository}}" });
    defer allocator.free(out);
    var list = std.ArrayList([]u8).init(allocator);
    var it = std.mem.tokenizeScalar(u8, out, '\n');
    while (it.next()) |line| {
        const t = std.mem.trim(u8, line, " \t\r");
        if (t.len == 0) continue;
        if (std.mem.endsWith(u8, t, "-mcp")) {
            try list.append(try allocator.dupe(u8, t));
        }
    }
    return list.toOwnedSlice();
}

pub const RunningContainer = struct {
    name: []u8,
    status: []u8,
};

/// `docker ps` with mcp-name filter (case-insensitive substring "mcp"). Returns owned.
pub fn running(allocator: std.mem.Allocator) ![]RunningContainer {
    const out = try run(allocator, &.{ "docker", "ps", "--format", "{{.Names}}\t{{.Status}}" });
    defer allocator.free(out);
    var list = std.ArrayList(RunningContainer).init(allocator);
    var it = std.mem.tokenizeScalar(u8, out, '\n');
    while (it.next()) |line| {
        if (line.len == 0) continue;
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse continue;
        const name = line[0..tab];
        const status = line[tab + 1 ..];
        // case-insensitive contains "mcp"
        if (!containsLower(name, "mcp")) continue;
        try list.append(.{
            .name = try allocator.dupe(u8, name),
            .status = try allocator.dupe(u8, status),
        });
    }
    return list.toOwnedSlice();
}

fn containsLower(hay: []const u8, needle: []const u8) bool {
    if (hay.len < needle.len) return false;
    var i: usize = 0;
    while (i + needle.len <= hay.len) : (i += 1) {
        var ok = true;
        for (needle, 0..) |nc, j| {
            if (std.ascii.toLower(hay[i + j]) != std.ascii.toLower(nc)) {
                ok = false;
                break;
            }
        }
        if (ok) return true;
    }
    return false;
}

/// `docker stats <name> --no-stream --format {{.CPUPerc}}` → float (0 on error).
pub fn cpuPercent(allocator: std.mem.Allocator, name: []const u8) f64 {
    const out = run(allocator, &.{ "docker", "stats", name, "--no-stream", "--format", "{{.CPUPerc}}" }) catch return 0;
    defer allocator.free(out);
    const t = std.mem.trim(u8, out, " \t\r\n%");
    if (t.len == 0) return 0;
    return std.fmt.parseFloat(f64, t) catch 0;
}

/// True if container with this exact name is running.
pub fn containerRunning(allocator: std.mem.Allocator, name: []const u8) bool {
    const cmd = std.fmt.allocPrint(allocator, "docker ps -q -f name=^{s}$", .{name}) catch return false;
    defer allocator.free(cmd);
    const out = runShell(allocator, cmd) catch return false;
    defer allocator.free(out);
    return std.mem.trim(u8, out, " \t\r\n").len > 0;
}

/// Start container (image:latest). image=null → use name as image. Returns true on success.
/// Sleeps 2s after run so caller can verify state immediately.
pub fn startContainer(allocator: std.mem.Allocator, name: []const u8, image: ?[]const u8) bool {
    if (containerRunning(allocator, name)) return true;
    // remove any leftover stopped container with the same name
    const rm = std.fmt.allocPrint(allocator, "docker rm {s} 2>/dev/null", .{name}) catch return false;
    defer allocator.free(rm);
    _ = shellExit(allocator, rm);

    const img = image orelse name;
    const cmd = std.fmt.allocPrint(allocator, "docker run -d --name {s} --restart unless-stopped {s}:latest", .{ name, img }) catch return false;
    defer allocator.free(cmd);
    const code = shellExit(allocator, cmd);
    // wait for container to come up before caller checks status
    std.time.sleep(2 * std.time.ns_per_s);
    return code == 0;
}

pub fn stopContainer(allocator: std.mem.Allocator, name: []const u8) void {
    const cmd = std.fmt.allocPrint(allocator, "docker stop {s} 2>/dev/null; docker rm {s} 2>/dev/null", .{ name, name }) catch return;
    defer allocator.free(cmd);
    _ = shellExit(allocator, cmd);
}
