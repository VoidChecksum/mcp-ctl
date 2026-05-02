const std = @import("std");
const cfg = @import("config.zig");
const jio = @import("json_io.zig");
const docker = @import("docker.zig");

pub fn path(allocator: std.mem.Allocator) ![]u8 {
    return cfg.joinHome(allocator, ".config/mcp-ctl/daemons.json");
}

/// Load daemons.json. Auto-create with default 4 entries if missing/empty.
pub fn load(allocator: std.mem.Allocator) !std.json.Value {
    const p = try path(allocator);
    defer allocator.free(p);
    var parsed = try jio.load(allocator, p);
    if (parsed.value == .object and parsed.value.object.count() > 0) return parsed.value;
    const def = try defaults(allocator);
    try jio.save(allocator, p, def);
    return def;
}

pub fn save(allocator: std.mem.Allocator, v: std.json.Value) !void {
    const p = try path(allocator);
    defer allocator.free(p);
    try jio.save(allocator, p, v);
}

fn putStr(a: std.mem.Allocator, m: *std.json.ObjectMap, k: []const u8, v: []const u8) !void {
    try m.put(k, .{ .string = try a.dupe(u8, v) });
}

fn mkDaemon(a: std.mem.Allocator, start_cmd: []const u8, stop_cmd: []const u8, check: []const u8, mcps: []const []const u8, desc: []const u8) !std.json.Value {
    var o = std.json.ObjectMap.init(a);
    try putStr(a, &o, "start", start_cmd);
    try putStr(a, &o, "stop", stop_cmd);
    try putStr(a, &o, "check", check);
    var arr = std.json.Array.init(a);
    for (mcps) |m| try arr.append(.{ .string = try a.dupe(u8, m) });
    try o.put("mcps", .{ .array = arr });
    try putStr(a, &o, "desc", desc);
    return .{ .object = o };
}

pub fn defaults(a: std.mem.Allocator) !std.json.Value {
    var root = std.json.ObjectMap.init(a);
    try root.put("metasploit", try mkDaemon(
        a,
        "docker run -d --name msfrpcd --restart unless-stopped -p 55553:55553 metasploitframework/metasploit-framework ./msfrpcd -P password -S -a 0.0.0.0",
        "docker stop msfrpcd 2>/dev/null; docker rm msfrpcd 2>/dev/null",
        "docker ps -q -f name=^msfrpcd$",
        &.{"metasploit-mcp"},
        "Metasploit RPC",
    ));
    try root.put("ghidra", try mkDaemon(
        a,
        "docker run -d --name ghidra-server --restart unless-stopped -p 18489:18489 ghidra-mcp:latest",
        "docker stop ghidra-server 2>/dev/null; docker rm ghidra-server 2>/dev/null",
        "docker ps -q -f name=^ghidra",
        &.{ "ghidra-mcp", "ghidra-mcp-lauriewired", "ghidra-mcp-http" },
        "Ghidra",
    ));
    try root.put("bloodhound", try mkDaemon(
        a,
        "docker run -d --name bloodhound --restart unless-stopped -p 8080:8080 specterops/bloodhound:latest",
        "docker stop bloodhound 2>/dev/null; docker rm bloodhound 2>/dev/null",
        "docker ps -q -f name=^bloodhound$",
        &.{"bloodhound-mcp"},
        "BloodHound CE",
    ));
    try root.put("mobsf", try mkDaemon(
        a,
        "docker run -d --name mobsf --restart unless-stopped -p 8000:8000 opensecurity/mobile-security-framework-mobsf:latest",
        "docker stop mobsf 2>/dev/null; docker rm mobsf 2>/dev/null",
        "docker ps -q -f name=^mobsf$",
        &.{"android-re-mcp"},
        "MobSF",
    ));
    return .{ .object = root };
}

/// Map mcp-name → daemon-name.
pub const McpToDaemon = std.StringHashMap([]const u8);

pub fn mcpToDaemon(a: std.mem.Allocator, daemons: std.json.Value) !McpToDaemon {
    var m = McpToDaemon.init(a);
    if (daemons != .object) return m;
    var it = daemons.object.iterator();
    while (it.next()) |e| {
        if (e.value_ptr.* != .object) continue;
        const mcps = e.value_ptr.object.get("mcps") orelse continue;
        if (mcps != .array) continue;
        for (mcps.array.items) |x| {
            if (x != .string) continue;
            try m.put(x.string, e.key_ptr.*);
        }
    }
    return m;
}

pub fn isRunning(a: std.mem.Allocator, daemons: std.json.Value, name: []const u8) bool {
    const d = daemons.object.get(name) orelse return false;
    if (d != .object) return false;
    const ck = d.object.get("check") orelse return false;
    if (ck != .string) return false;
    const out = docker.runShell(a, ck.string) catch return false;
    defer a.free(out);
    return std.mem.trim(u8, out, " \t\r\n").len > 0;
}

pub fn start(a: std.mem.Allocator, daemons: std.json.Value, name: []const u8, quiet: bool) bool {
    const stdout = std.io.getStdOut().writer();
    const d = daemons.object.get(name) orelse return false;
    if (d != .object) return false;
    if (isRunning(a, daemons, name)) {
        if (!quiet) stdout.print("  ⚡ {s} already running\n", .{name}) catch {};
        return true;
    }
    if (!quiet) stdout.print("  🚀 Starting {s}...\n", .{name}) catch {};
    const cmd = d.object.get("start") orelse return false;
    if (cmd != .string) return false;
    _ = docker.shellExit(a, cmd.string);
    // sleep 2s — container needs time to come up before we can verify
    std.time.sleep(2 * std.time.ns_per_s);
    const ok = isRunning(a, daemons, name);
    if (!quiet) stdout.print("  {s} {s} {s}\n", .{ if (ok) "✅" else "⚠️ ", name, if (ok) "started" else "may need manual start" }) catch {};
    return ok;
}

pub fn stop(a: std.mem.Allocator, daemons: std.json.Value, name: []const u8, quiet: bool) void {
    const stdout = std.io.getStdOut().writer();
    const d = daemons.object.get(name) orelse return;
    if (d != .object) return;
    if (!isRunning(a, daemons, name)) {
        if (!quiet) stdout.print("  ⚪ {s} not running\n", .{name}) catch {};
        return;
    }
    if (!quiet) stdout.print("  🛑 Stopping {s}...\n", .{name}) catch {};
    const cmd = d.object.get("stop") orelse return;
    if (cmd != .string) return;
    _ = docker.shellExit(a, cmd.string);
}
