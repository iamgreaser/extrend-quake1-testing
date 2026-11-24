const std = @import("std");
const Io = std.Io;

pub fn ensure_nonzero(log: anytype, v: anytype, fail_type: anyerror, comptime msg_err: []const u8, msg_err_args: anytype) !@TypeOf(v) {
    if (if (@TypeOf(v) == bool) (!v) else (v == @as(@TypeOf(v), 0))) {
        log.err("ERROR: " ++ msg_err, msg_err_args);
        return fail_type;
    } else {
        return v;
    }
}

pub fn ensure_nonnull(log: anytype, v: anytype, fail_type: anyerror, comptime msg_err: []const u8, msg_err_args: anytype) !@typeInfo(@TypeOf(v)).optional.child {
    if (v) |result| {
        return result;
    } else {
        log.err("ERROR: " ++ msg_err, msg_err_args);
        return fail_type;
    }
}

pub fn named_field_offset_ptr(comptime T: type, comptime field_name: []const u8) *allowzero const anyopaque {
    return @ptrCast(&@field(@as(*allowzero const T, @ptrFromInt(0)), field_name));
}

pub fn read_any(comptime T: type, log: anytype, io: Io, reader: *Io.Reader, v: *T) !void {
    switch (@typeInfo(T)) {
        .int => v.* = try reader.takeInt(T, .little),
        .float => |ti_float| v.* = @bitCast(try reader.takeInt(@Int(.unsigned, ti_float.bits), .little)),
        .@"enum" => |ti_enum| v.* = @fromBackingInt(try reader.takeInt(ti_enum.tag_type, .little)),
        .array => {
            // TODO: Optimise for fast read
            for (&v.*) |*d| {
                try read_any(@TypeOf(v[0]), log, io, reader, d);
            }
            return;
        },
        .@"union" => |ti_union| {
            // Read tag
            var tag: ti_union.tag_type.? = undefined;
            try read_any(@TypeOf(tag), log, io, reader, &tag);
            //const tag: ti_union.tag_type.? = @fromBackingInt(try read_any(@typeInfo(ti_union.tag_type.?).@"enum".tag_type, log, io, reader));
            switch (tag) {
                _ => {
                    log.err("tag mismatch for type {s}: {X:0>4}", .{ @typeName(ti_union.tag_type.?), @backingInt(tag) });
                    return error.InvalidInput;
                },
                inline else => |ct_tag| {
                    const result_type = @TypeOf(@field(@unionInit(T, @tagName(ct_tag), undefined), @tagName(ct_tag)));
                    v.* = @unionInit(T, @tagName(ct_tag), undefined);
                    try read_any(result_type, log, io, reader, &@field(v.*, @tagName(ct_tag)));
                    return;
                },
            }
        },
        .@"struct" => |ti_struct| {
            if (ti_struct.field_types.len >= 1 and ti_struct.field_types[ti_struct.field_types.len - 1] == []const u8) {
                // Load the first fields then point to the last bytes in the buffer
                // DO NOT ADVANCE THE READER!
                inline for (
                    ti_struct.field_names[0 .. ti_struct.field_names.len - 1],
                    ti_struct.field_types[0 .. ti_struct.field_types.len - 1],
                ) |fi_name, fi_type| {
                    try read_any(fi_type, log, io, reader, &@field(v.*, fi_name));
                }
                @field(v.*, ti_struct.field_names[ti_struct.field_names.len - 1]) = reader.buffered();
            } else {
                inline for (ti_struct.field_names, ti_struct.field_types) |fi_name, fi_type| {
                    try read_any(fi_type, log, io, reader, &@field(v.*, fi_name));
                }
            }
            return;
        },
        else => |ct_ti| @compileError("unhandled typeinfo " ++ @tagName(ct_ti) ++ " for type " ++ @typeName(T)),
    }
}

pub fn write_any(comptime T: type, log: anytype, io: Io, writer: *Io.Writer, v: T) !void {
    switch (@typeInfo(T)) {
        .int => try writer.writeInt(T, v, .little),
        .float => |ti_float| try writer.writeInt(@Int(.unsigned, ti_float.bits), @bitCast(v), .little),
        .@"enum" => try write_any(@TypeOf(@backingInt(v)), log, io, writer, @backingInt(v)),
        .array => {
            for (&v) |s| {
                try write_any(@TypeOf(s), log, io, writer, s);
            }
        },
        .@"union" => {
            // Read tag
            switch (v) {
                inline else => |body, ct_tag| {
                    try write_any(@TypeOf(ct_tag), log, io, writer, ct_tag);
                    try write_any(@TypeOf(body), log, io, writer, body);
                },
            }
        },
        .@"struct" => |ti_struct| {
            inline for (ti_struct.field_names, ti_struct.field_types) |fi_name, fi_type| {
                try write_any(fi_type, log, io, writer, @field(v, fi_name));
            }
        },
        else => |ct_ti| {
            if (T == []const u8) {
                try writer.writeAll(v);
            } else {
                @compileError("unhandled typeinfo " ++ @tagName(ct_ti) ++ " for type " ++ @typeName(T));
            }
        },
    }
}
