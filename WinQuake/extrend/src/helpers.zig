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

pub fn read_any(comptime T: type, log: anytype, io: Io, reader: *Io.Reader) !T {
    return switch (@typeInfo(T)) {
        .int => try reader.takeInt(T, .little),
        .float => |ti_float| @bitCast(try reader.takeInt(@Int(.unsigned, ti_float.bits), .little)),
        .@"enum" => |ti_enum| @fromBackingInt(try read_any(ti_enum.tag_type, log, io, reader)),
        .array => {
            var result: T = undefined;
            for (&result) |*d| {
                d.* = try read_any(@TypeOf(result[0]), log, io, reader);
            }
            return result;
        },
        .@"union" => |ti_union| {
            // Read tag
            const tag = try read_any(ti_union.tag_type.?, log, io, reader);
            switch (tag) {
                _ => {
                    log.err("tag mismatch for type {s}: {X:0>4}", .{ @typeName(ti_union.tag_type.?), @backingInt(tag) });
                    return error.InvalidInput;
                },
                inline else => |ct_tag| {
                    const result_type = @TypeOf(@field(@unionInit(T, @tagName(ct_tag), undefined), @tagName(ct_tag)));
                    return @unionInit(T, @tagName(ct_tag), try read_any(result_type, log, io, reader));
                },
            }
        },
        .@"struct" => |ti_struct| {
            var result: T = undefined;
            if (ti_struct.field_types.len >= 1 and ti_struct.field_types[ti_struct.field_types.len - 1] == []const u8) {
                // Load the first fields then point to the last bytes in the buffer
                // DO NOT ADVANCE THE READER!
                inline for (
                    ti_struct.field_names[0 .. ti_struct.field_names.len - 1],
                    ti_struct.field_types[0 .. ti_struct.field_types.len - 1],
                ) |fi_name, fi_type| {
                    @field(result, fi_name) = try read_any(fi_type, log, io, reader);
                }
                @field(result, ti_struct.field_names[ti_struct.field_names.len - 1]) = reader.buffered();
            } else {
                inline for (ti_struct.field_names, ti_struct.field_types) |fi_name, fi_type| {
                    @field(result, fi_name) = try read_any(fi_type, log, io, reader);
                }
            }
            return result;
        },
        else => |ct_ti| @compileError("unhandled typeinfo " ++ @tagName(ct_ti) ++ " for type " ++ @typeName(T)),
    };
}
