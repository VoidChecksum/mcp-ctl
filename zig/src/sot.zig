const std = @import("std");
const cfg = @import("config.zig");
const jio = @import("json_io.zig");

pub fn load(allocator: std.mem.Allocator) !std.json.Parsed(std.json.Value) {
    const p = try cfg.sotPath(allocator);
    defer allocator.free(p);
    return jio.load(allocator, p);
}

pub fn save(allocator: std.mem.Allocator, v: std.json.Value) !void {
    const p = try cfg.sotPath(allocator);
    defer allocator.free(p);
    try jio.save(allocator, p, v);
}

pub fn isDisabled(entry: std.json.Value) bool {
    if (entry != .object) return false;
    const d = entry.object.get("disabled") orelse return false;
    return d == .bool and d.bool;
}

pub fn setDisabled(entry: *std.json.Value, allocator: std.mem.Allocator, val: bool) !void {
    _ = allocator;
    if (entry.* != .object) return;
    try entry.object.put("disabled", .{ .bool = val });
}
