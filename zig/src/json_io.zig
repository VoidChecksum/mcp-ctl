const std = @import("std");

/// Load a JSON file into a parsed Value. Returns an empty object Value on any error.
pub fn load(allocator: std.mem.Allocator, path: []const u8) !std.json.Parsed(std.json.Value) {
    const file = std.fs.openFileAbsolute(path, .{}) catch {
        return emptyObject(allocator);
    };
    defer file.close();
    const data = file.readToEndAlloc(allocator, 64 * 1024 * 1024) catch {
        return emptyObject(allocator);
    };
    defer allocator.free(data);
    return std.json.parseFromSlice(std.json.Value, allocator, data, .{}) catch {
        return emptyObject(allocator);
    };
}

pub fn emptyObject(allocator: std.mem.Allocator) !std.json.Parsed(std.json.Value) {
    // Build a Parsed that owns an empty object via its arena.
    return std.json.parseFromSlice(std.json.Value, allocator, "{}", .{});
}

/// Save Value as pretty JSON (2-space indent, matching Python json.dump(indent=2)).
pub fn save(allocator: std.mem.Allocator, path: []const u8, value: std.json.Value) !void {
    if (std.fs.path.dirname(path)) |d| {
        std.fs.makeDirAbsolute(d) catch |err| switch (err) {
            error.PathAlreadyExists => {},
            else => {
                // Try makepath via cwd
                std.fs.cwd().makePath(d) catch {};
            },
        };
        std.fs.cwd().makePath(d) catch {};
    }

    var buf = std.ArrayList(u8).init(allocator);
    defer buf.deinit();
    try std.json.stringify(value, .{ .whitespace = .indent_2 }, buf.writer());

    const file = try std.fs.createFileAbsolute(path, .{ .truncate = true });
    defer file.close();
    try file.writeAll(buf.items);
}

/// Deep clone a JSON Value into the target allocator's arena (use with std.json.parseFromValue style).
pub fn cloneValue(allocator: std.mem.Allocator, v: std.json.Value) anyerror!std.json.Value {
    return switch (v) {
        .null => .null,
        .bool => |b| .{ .bool = b },
        .integer => |i| .{ .integer = i },
        .float => |f| .{ .float = f },
        .number_string => |s| .{ .number_string = try allocator.dupe(u8, s) },
        .string => |s| .{ .string = try allocator.dupe(u8, s) },
        .array => |arr| blk: {
            var out = std.json.Array.init(allocator);
            try out.ensureTotalCapacity(arr.items.len);
            for (arr.items) |item| try out.append(try cloneValue(allocator, item));
            break :blk .{ .array = out };
        },
        .object => |obj| blk: {
            var out = std.json.ObjectMap.init(allocator);
            var it = obj.iterator();
            while (it.next()) |e| {
                const k = try allocator.dupe(u8, e.key_ptr.*);
                try out.put(k, try cloneValue(allocator, e.value_ptr.*));
            }
            break :blk .{ .object = out };
        },
    };
}
