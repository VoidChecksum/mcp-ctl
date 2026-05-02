const std = @import("std");

/// Translate an MCP entry from SOT-shape into opencode "mcp" shape.
/// Mirrors Python to_opencode_mcp.
pub fn toOpencode(allocator: std.mem.Allocator, mc: std.json.Value) !std.json.Value {
    var out = std.json.ObjectMap.init(allocator);

    var disabled = false;
    if (mc == .object) {
        if (mc.object.get("disabled")) |d| {
            if (d == .bool) disabled = d.bool;
        }
    }
    try out.put("enabled", .{ .bool = !disabled });

    // env / environment
    if (mc == .object) {
        const env = mc.object.get("environment") orelse mc.object.get("env");
        if (env) |e| {
            if (e == .object and e.object.count() > 0) {
                try out.put("environment", try cloneInto(allocator, e));
            }
        }
    }

    var typ: ?[]const u8 = null;
    var has_url = false;
    if (mc == .object) {
        if (mc.object.get("type")) |t| {
            if (t == .string) typ = t.string;
        }
        has_url = mc.object.get("url") != null;
    }

    const has_command = if (mc == .object) (mc.object.get("command") != null) else false;
    const is_remote = (typ != null and (std.mem.eql(u8, typ.?, "sse") or std.mem.eql(u8, typ.?, "http"))) or (has_url and !has_command);

    if (is_remote) {
        try out.put("type", .{ .string = try allocator.dupe(u8, "remote") });
        if (mc == .object) {
            if (mc.object.get("url")) |u| try out.put("url", try cloneInto(allocator, u));
            if (mc.object.get("headers")) |h| try out.put("headers", try cloneInto(allocator, h));
            if (mc.object.get("oauth")) |o| try out.put("oauth", try cloneInto(allocator, o));
        }
        return .{ .object = out };
    }

    try out.put("type", .{ .string = try allocator.dupe(u8, "local") });

    var cmd_list = std.json.Array.init(allocator);
    if (mc == .object) {
        if (mc.object.get("command")) |c| {
            switch (c) {
                .string => |s| try cmd_list.append(.{ .string = try allocator.dupe(u8, s) }),
                .array => |arr| for (arr.items) |it| try cmd_list.append(try cloneInto(allocator, it)),
                else => {},
            }
        }
        if (mc.object.get("args")) |a| {
            switch (a) {
                .string => |s| try cmd_list.append(.{ .string = try allocator.dupe(u8, s) }),
                .array => |arr| for (arr.items) |it| try cmd_list.append(try cloneInto(allocator, it)),
                else => {},
            }
        }
    }
    try out.put("command", .{ .array = cmd_list });
    return .{ .object = out };
}

/// Reverse: opencode -> SOT shape. Mirrors Python from_opencode_mcp.
pub fn fromOpencode(allocator: std.mem.Allocator, mc: std.json.Value) !std.json.Value {
    var out = std.json.ObjectMap.init(allocator);
    var enabled = true;
    if (mc == .object) {
        if (mc.object.get("enabled")) |e| if (e == .bool) {
            enabled = e.bool;
        };
    }
    try out.put("disabled", .{ .bool = !enabled });

    if (mc == .object) {
        if (mc.object.get("environment")) |env| {
            if (env == .object and env.object.count() > 0) {
                try out.put("env", try cloneInto(allocator, env));
            }
        }
    }

    var is_remote = false;
    if (mc == .object) {
        if (mc.object.get("type")) |t| if (t == .string and std.mem.eql(u8, t.string, "remote")) {
            is_remote = true;
        };
    }
    if (is_remote) {
        try out.put("type", .{ .string = try allocator.dupe(u8, "sse") });
        if (mc == .object) if (mc.object.get("url")) |u| try out.put("url", try cloneInto(allocator, u));
        return .{ .object = out };
    }

    var first: []const u8 = "";
    var rest = std.json.Array.init(allocator);
    if (mc == .object) {
        if (mc.object.get("command")) |c| {
            switch (c) {
                .string => |s| first = s,
                .array => |arr| {
                    if (arr.items.len > 0) {
                        if (arr.items[0] == .string) first = arr.items[0].string;
                        for (arr.items[1..]) |it| try rest.append(try cloneInto(allocator, it));
                    }
                },
                else => {},
            }
        }
    }
    try out.put("type", .{ .string = try allocator.dupe(u8, "stdio") });
    try out.put("command", .{ .string = try allocator.dupe(u8, first) });
    try out.put("args", .{ .array = rest });
    return .{ .object = out };
}

fn cloneInto(allocator: std.mem.Allocator, v: std.json.Value) anyerror!std.json.Value {
    const jio = @import("json_io.zig");
    return jio.cloneValue(allocator, v);
}
