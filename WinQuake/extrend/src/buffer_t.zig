const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.buffer_t);

const helpers = @import("helpers.zig");
const GL = @import("GL.zig");

const xtr_context_t = @import("xtr_context_t.zig");

const buffer_t = @This();

pub const buffer_type_t = enum(u8) {
    vertex_attributes = 0x01,
    vertex_indices = 0x02,
    uniform_block_inputs = 0x03,
    _,
};
pub const access_hint_t = enum(u8) {
    no_hint = 0x00,
    draw_streaming = 0x01,
    draw_static = 0x02,
    draw_dynamic = 0x03,
    _,
};

gl_object: GL.GLuint = 0,
size: u32 = 0,
buffer_type: buffer_type_t = .vertex_attributes,
access_hint: access_hint_t = .draw_dynamic,
data: ?[]u8 = null,

gl_buffer_type: GL.buffer_type_t = .ARRAY_BUFFER,
gl_access_hint: GL.buffer_usage_t = .DYNAMIC_DRAW,

pending_flush: bool = false,
mapped_buffer: ?[]u8 = null,

pub fn deallocate_and_reset(buffer: *buffer_t, allocator: std.mem.Allocator) void {
    if (buffer.mapped_buffer != null) {
        GL.BindBuffer(buffer.gl_buffer_type, buffer.gl_object);
        _ = GL.UnmapBuffer(buffer.gl_buffer_type);
        GL.BindBuffer(buffer.gl_buffer_type, 0);
    }
    if (buffer.gl_object != 0) {
        GL.DeleteBuffer(buffer.gl_object);
    }
    if (buffer.data) |data| {
        allocator.free(data);
    }
    buffer.* = .{};
}

pub fn dump_state(buffer: *buffer_t, buffer_idx: u16, proto_writer: *std.Io.Writer) !void {
    try xtr_context_t.write_msg(proto_writer, .{ .buffer_control_buffer_allocate = .{
        .buffer_idx = @intCast(buffer_idx),
        .size = buffer.size,
        .buffer_type = buffer.buffer_type,
        .access_hint = buffer.access_hint,
    } });

    if (buffer.data) |data| {
        var offset: usize = 0;
        const max_slice_len: usize = xtr_context_t.MAX_PACKET_SIZE - 2 - (2 + 4);
        while (offset < data.len) {
            const slice_len = @min(max_slice_len, data.len - offset);
            const slice = data[offset..][0..slice_len];
            try xtr_context_t.write_msg(proto_writer, .{ .buffer_control_buffer_load = .{
                .buffer_idx = @intCast(buffer_idx),
                .offset = @intCast(offset),
                .data = slice,
            } });
            offset += slice_len;
        }
    }
}

pub fn flush(buffer: *buffer_t) !void {
    if (buffer.pending_flush) {
        GL.BindBuffer(buffer.gl_buffer_type, buffer.gl_object);
        GL.FlushMappedBufferRange(buffer.gl_buffer_type, 0, buffer.size);
        if (buffer.mapped_buffer != null) {
            buffer.mapped_buffer = null;
            _ = GL.UnmapBuffer(buffer.gl_buffer_type);
        }
        GL.BindBuffer(buffer.gl_buffer_type, 0);
        buffer.pending_flush = false;
    }
}

pub const submsg_buffer_control_buffer_allocate_t = struct {
    buffer_idx: u16,
    size: u32,
    buffer_type: buffer_type_t,
    access_hint: access_hint_t,

    pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
        _ = .{ msg, context, allocator, io };

        if (try context.buffer_map.ensure_mutable_ptr(msg.buffer_idx)) |buffer| {
            if (buffer.gl_object == 0) {
                buffer.gl_object = (try helpers.ensure_nonzero(log, GL.GenBuffer(), error.Failed, "could not create buffer object", .{}));
            }
            buffer.gl_buffer_type = switch (msg.buffer_type) {
                .vertex_attributes => .ARRAY_BUFFER,
                .vertex_indices => .ELEMENT_ARRAY_BUFFER,
                .uniform_block_inputs => .UNIFORM_BUFFER,
                else => |v| {
                    log.err("unhandled buffer type {X:0>2} ({})", .{ @backingInt(v), v });
                    return error.ProtocolViolation;
                },
            };
            buffer.gl_access_hint = switch (msg.access_hint) {
                .draw_streaming => .STREAM_DRAW,
                .draw_static => .STATIC_DRAW,
                .no_hint, .draw_dynamic => .DYNAMIC_DRAW,
                else => |v| {
                    log.err("unhandled access hint {X:0>2} ({})", .{ @backingInt(v), v });
                    return error.ProtocolViolation;
                },
            };
            buffer.buffer_type = msg.buffer_type;
            buffer.access_hint = msg.access_hint;
            errdefer buffer.deallocate_and_reset(allocator);
            if (buffer.size != msg.size) {
                log.debug("buffer {d} realloc {d} -> {d}", .{ msg.buffer_idx, buffer.size, msg.size });
                buffer.data = if (buffer.data) |data|
                    try allocator.realloc(data, msg.size)
                else
                    try allocator.alloc(u8, msg.size);
                @memset(buffer.data.?, 0);
            } else {
                log.debug("buffer {d} refresh {d}", .{ msg.buffer_idx, msg.size });
            }
            buffer.size = msg.size;
            GL.BindBuffer(buffer.gl_buffer_type, buffer.gl_object);
            if (buffer.mapped_buffer != null) {
                _ = GL.UnmapBuffer(buffer.gl_buffer_type);
                buffer.mapped_buffer = null;
            }
            GL.BufferData(buffer.gl_buffer_type, msg.size, null, buffer.gl_access_hint);
            GL.BindBuffer(buffer.gl_buffer_type, 0);
        }
    }
};

pub const submsg_buffer_control_buffer_load_t = struct {
    buffer_idx: u16,
    offset: u32,
    data: []const u8,
    pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
        _ = .{ msg, context, allocator, io };

        if (try context.buffer_map.existing_mutable_ptr(msg.buffer_idx)) |buffer| {
            if (msg.offset +| msg.data.len > buffer.size) {
                log.err("buffer chunk upload {d} + {d} overflows buffer size {d}", .{ msg.offset, msg.data.len, buffer.size });
                return error.ProtocolViolation;
            }

            //log.debug("loading chunk {d} offs {d} size {d}", .{ msg.buffer_idx, msg.offset, msg.data.len });
            if (buffer.mapped_buffer == null) {
                GL.BindBuffer(buffer.gl_buffer_type, buffer.gl_object);
                {
                    const ptr: [*]u8 = @ptrCast(try helpers.ensure_nonnull(log, GL.MapBufferRange(
                        buffer.gl_buffer_type,
                        0,
                        buffer.size,
                        .{
                            .MAP_WRITE_BIT = true,
                            .MAP_FLUSH_EXPLICIT_BIT = true,
                        },
                    ), error.FailedMapping, "could not map buffer", .{}));
                    buffer.mapped_buffer = ptr[0..buffer.size];
                }
                GL.BindBuffer(buffer.gl_buffer_type, 0);
            }
            buffer.pending_flush = true;

            @memcpy(buffer.mapped_buffer.?[msg.offset..][0..msg.data.len], msg.data);
            @memcpy(buffer.data.?[msg.offset..][0..msg.data.len], msg.data);
        }
    }
};

pub const submsg_buffer_control_buffer_deallocate_t = struct {
    buffer_idx: u16,

    pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
        _ = io;

        if (try context.buffer_map.mutable_ptr(msg.buffer_idx)) |buffer| {
            buffer.deallocate_and_reset(allocator);
            context.buffer_map.deallocate_idx(msg.buffer_idx);
        }
    }
};
