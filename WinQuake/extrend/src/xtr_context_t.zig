const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.xtr_context_t);

const helpers = @import("helpers.zig");
const GL = @import("GL.zig");

const xtr_context_t = @This();

// TODO: Dynamically-sized arrays
camera_map: [1]xtr_camera_t = @splat(.{}),
buffer_map: [3]xtr_buffer_t = @splat(.{}),

proto_reader_alive: bool = true,

realtime_ref_usec: i64 = 0,
realtime_base: f64 = 0.0,
realtime_delta1: f64 = 0.0,
frame_ref_now_usec: i64 = 0,

pub const msgtype_t = enum(u16) {
    frame_control_current_time = 0x0101,
    frame_control_frame_start = 0x0102,
    frame_control_frame_end = 0x0103,
    frame_control_engine_time = 0x0104,

    camera_control_camera_set = 0x0201,

    buffer_control_buffer_deallocate = 0x0301,
    buffer_control_buffer_allocate = 0x0302,
    buffer_control_buffer_load = 0x0303,

    texture_control_buffer_deallocate = 0x0401,
    texture_control_buffer_allocate_2d = 0x0402,
    texture_control_buffer_load_2d = 0x0403,

    // Make this nonexhaustive
    _,
};
pub const buffer_type_t = enum(u8) {
    vertex_attributes = 0x01,
    vertex_indices = 0x02,
    _,
};
pub const access_hint_t = enum(u8) {
    no_hint = 0x00,
    draw_streaming = 0x01,
    draw_static = 0x02,
    draw_dynamic = 0x03,
    _,
};

pub const xtr_camera_t = struct {
    mat_proj: GL.mat4 = GL.mat4.identity(),
    mat_view: GL.mat4 = GL.mat4.identity(),
};

pub const xtr_buffer_t = struct {
    gl_object: GL.GLuint = 0,
    gl_buffer_type: GL.buffer_type_t = .ARRAY_BUFFER,
    gl_access_hint: GL.buffer_usage_t = .DYNAMIC_DRAW,
    size: u32 = 0,
};

pub fn process_frame_input(context: *xtr_context_t, proto_reader: *std.Io.Reader) !void {
    each_msg: while (context.proto_reader_alive) {
        const msglen = proto_reader.takeInt(u32, .little) catch |e| switch (e) {
            error.EndOfStream => {
                log.warn("Input stream ended", .{});
                context.proto_reader_alive = false;
                break :each_msg;
            },
            else => |specific_e| return specific_e,
        };
        const msgbuf = try proto_reader.peek(msglen);
        var reader = std.Io.Reader.fixed(msgbuf);
        {
            // DO NOT TOUCH proto_reader WHILE WE LOOK AT THE BUFFER, IT WILL BREAK THINGS
            switch (@as(msgtype_t, @fromBackingInt(@intCast(try reader.takeInt(u16, .little))))) {
                .frame_control_current_time => {
                    const proto_now = try reader.takeInt(i64, .little);
                    _ = &proto_now;
                    // TODO!
                    // ...9 digits of seconds will be enough for now
                    log.debug("@{d:0>9}.{d:0>6} current time", .{ @divFloor(proto_now, 1000 * 1000), @as(u32, @intCast(@mod(proto_now, 1000 * 1000))) });
                },

                .frame_control_frame_start => {
                    const proto_now = try reader.takeInt(i64, .little);
                    _ = &proto_now;
                    log.debug("@{d:0>9}.{d:0>6} frame start", .{ @divFloor(proto_now, 1000 * 1000), @as(u32, @intCast(@mod(proto_now, 1000 * 1000))) });
                },

                .frame_control_frame_end => {
                    context.frame_ref_now_usec = try reader.takeInt(i64, .little);
                    log.debug("@{d:0>9}.{d:0>6} frame end", .{ @divFloor(context.frame_ref_now_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.frame_ref_now_usec, 1000 * 1000))) });
                    // Present it!
                    try proto_reader.discardAll(msglen);
                    break :each_msg;
                },

                .frame_control_engine_time => {
                    context.realtime_ref_usec = try reader.takeInt(i64, .little);
                    context.realtime_base = @bitCast(try reader.takeInt(u64, .little));
                    context.realtime_delta1 = @bitCast(try reader.takeInt(u64, .little));
                    log.debug("@{d:0>9}.{d:0>6} engine time {d:9.4} + {d:9.4}x", .{ @divFloor(context.realtime_ref_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.realtime_ref_usec, 1000 * 1000))), context.realtime_base, context.realtime_delta1 });
                },

                .camera_control_camera_set => {
                    const camera_idx = try reader.takeInt(u16, .little);

                    if (camera_idx < 1) {
                        log.err("invalid camera index {d}", .{camera_idx});
                        return error.ProtocolViolation;
                    }
                    if (camera_idx - 1 < context.camera_map.len) {
                        const cam = &context.camera_map[camera_idx - 1];
                        for (&cam.mat_view.a) |*col| {
                            for (col) |*d| {
                                d.* = @bitCast(try reader.takeInt(u32, .little));
                            }
                        }
                        for (&cam.mat_proj.a) |*col| {
                            for (col) |*d| {
                                d.* = @bitCast(try reader.takeInt(u32, .little));
                            }
                        }
                    }
                },

                .buffer_control_buffer_deallocate => {
                    const buffer_idx = try reader.takeInt(u16, .little);

                    if (buffer_idx < 1) {
                        log.err("invalid buffer index {d}", .{buffer_idx});
                        return error.ProtocolViolation;
                    }

                    if ((buffer_idx - 1) < context.buffer_map.len) {
                        const buf = &context.buffer_map[buffer_idx - 1];
                        if (buf.gl_object != 0) {
                            GL.DeleteBuffer(buf.gl_object);
                            buf.* = .{};
                        }
                    }
                },

                .buffer_control_buffer_allocate => {
                    const buffer_idx = try reader.takeInt(u16, .little);
                    const size = try reader.takeInt(u32, .little);
                    const buffer_type: buffer_type_t = @fromBackingInt(try reader.takeInt(u8, .little));
                    const access_hint: access_hint_t = @fromBackingInt(try reader.takeInt(u8, .little));

                    if (buffer_idx < 1) {
                        log.err("invalid buffer index {d}", .{buffer_idx});
                        return error.ProtocolViolation;
                    }

                    if ((buffer_idx - 1) < context.buffer_map.len) {
                        const buf = &context.buffer_map[buffer_idx - 1];
                        if (buf.gl_object == 0) {
                            buf.gl_object = (try helpers.ensure_nonzero(log, GL.GenBuffer(), error.Failed, "could not create buffer object", .{}));
                        }
                        buf.gl_buffer_type = switch (buffer_type) {
                            .vertex_attributes => .ARRAY_BUFFER,
                            .vertex_indices => .ELEMENT_ARRAY_BUFFER,
                            else => |v| {
                                log.err("unhandled buffer type {X:0>2} ({})", .{ @backingInt(v), v });
                                return error.ProtocolViolation;
                            },
                        };
                        buf.gl_access_hint = switch (access_hint) {
                            .draw_streaming => .STREAM_DRAW,
                            .draw_static => .STATIC_DRAW,
                            .no_hint, .draw_dynamic => .DYNAMIC_DRAW,
                            else => |v| {
                                log.err("unhandled access hint {X:0>2} ({})", .{ @backingInt(v), v });
                                return error.ProtocolViolation;
                            },
                        };
                        buf.size = size;
                        GL.BindBuffer(buf.gl_buffer_type, buf.gl_object);
                        GL.BufferData(buf.gl_buffer_type, size, null, buf.gl_access_hint);
                        GL.BindBuffer(buf.gl_buffer_type, 0);
                    }
                },

                .buffer_control_buffer_load => {
                    const buffer_idx = try reader.takeInt(u16, .little);
                    const offset = try reader.takeInt(u32, .little);
                    const size: u32 = @intCast(reader.bufferedLen());

                    if (buffer_idx < 1) {
                        log.err("invalid buffer index {d}", .{buffer_idx});
                        return error.ProtocolViolation;
                    }

                    if ((buffer_idx - 1) < context.buffer_map.len) {
                        const buf = &context.buffer_map[buffer_idx - 1];
                        if (offset +| size > buf.size) {
                            log.err("buffer chunk upload {d} + {d} overflows buffer size {d}", .{ offset, size, buf.size });
                            return error.ProtocolViolation;
                        }

                        //log.debug("loading chunk {d} offs {d} size {d}", .{ buffer_idx, offset, size });
                        GL.BindBuffer(buf.gl_buffer_type, buf.gl_object);
                        GL.BufferSubData(buf.gl_buffer_type, offset, size, reader.buffered().ptr);
                        GL.BindBuffer(buf.gl_buffer_type, 0);
                    }
                },

                else => |msgtype| {
                    log.err("unhandled input message type {X:0>4} ({})", .{ @backingInt(msgtype), msgtype });
                    return error.UnhandledInputMessage;
                },
            }
        }
        try proto_reader.discardAll(msglen);
    }
}
