const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.xtr_context_t);

const helpers = @import("helpers.zig");
const GL = @import("GL.zig");

const xtr_context_t = @This();

// TODO: Dynamically-sized arrays

// camera   1 = main
camera_map: [1]xtr_camera_t = @splat(.{}),

// buffer   1 = particle data
// buffer   2 = world triangles
// buffer   3 = world indices
// buffer   4 = separate world geometry + uniform blocks
// buffer   5 = common world uniform block
buffer_map: [5]xtr_buffer_t = @splat(.{}),

// texture   1 = world lightmap
// texture   2 = world main texture
// texture   3 = particle image
// texture   4 = particle ramp lookup table
texture_map: [4]xtr_texture_t = @splat(.{}),

proto_reader_alive: bool = true,

last_synced_realtime_usec: i64 = 0,
last_synced_realtime_local: Io.Timestamp = .zero,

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

    texture_control_texture_deallocate = 0x0401,
    texture_control_texture_allocate_2d = 0x0402,
    texture_control_texture_load_2d = 0x0403,

    // Make this nonexhaustive
    _,
};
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

pub const xtr_camera_t = struct {
    mat_proj: GL.mat4 = GL.mat4.identity(),
    mat_view: GL.mat4 = GL.mat4.identity(),
};

pub const xtr_buffer_t = struct {
    gl_object: GL.GLuint = 0,
    gl_buffer_type: GL.buffer_type_t = .ARRAY_BUFFER,
    gl_access_hint: GL.buffer_usage_t = .DYNAMIC_DRAW,
    size: u32 = 0,
    data: ?[]u8 = null,

    pub fn deallocate(buffer: *xtr_buffer_t, allocator: std.mem.Allocator) void {
        if (buffer.gl_object != 0) {
            GL.DeleteBuffer(buffer.gl_object);
        }
        if (buffer.data) |data| {
            allocator.free(data);
        }
        buffer.* = .{};
    }
};

pub const xtr_texture_t = struct {
    gl_object: GL.GLuint = 0,
    data_type: texture_data_type_t = .RGBA8,
    interpolation: texture_interpolation_t = .nearest,
    x_len: u16 = 0,
    y_len: u16 = 0,

    gl_data_type: GL.sized_internal_format_t = .R8,
    gl_unsized_format: GL.base_internal_format_t = .RED,
    gl_unsized_type: GL.texture_type_t = .UNSIGNED_BYTE,
    gl_mag_filter: GL.texparameter_mag_filter_t = .NEAREST,

    mip_levels: u16 = 1,
    pending_mip_recalc: bool = false,
};

pub const texture_data_type_t = enum(u16) {
    R8 = 0x0008,
    R8_SNORM = 0x5301,
    RG8 = 0x0088,
    RG8_SNORM = 0x5302,
    RGB8 = 0x0888,
    RGB8_SNORM = 0x5303,
    RGB565 = 0x0565,
    RGBA4 = 0x4444,
    RGB5_A1 = 0x1555,
    RGBA8 = 0x8888,
    RGBA8_SNORM = 0x5304,
    RGB10_A2 = 0x1AAA,
    RGB10_A2UI = 0x2AAA,
    SRGB8 = 0x4303,
    SRGB8_ALPHA8 = 0x4304,
    R16F = 0x1401,
    RG16F = 0x1402,
    RGB16F = 0x1403,
    RGBA16F = 0x1404,
    R32F = 0x1501,
    RG32F = 0x1502,
    RGB32F = 0x1503,
    RGBA32F = 0x1504,
    R11F_G11F_B10F = 0x0BBA,
    RGB9_E5 = 0x5999,
    L8 = 0x0080,
    A8 = 0x8000,
    L8_A8 = 0x8080,
    R8I = 0x2301,
    R8UI = 0x3301,
    R16I = 0x2401,
    R16UI = 0x3401,
    R32I = 0x2501,
    R32UI = 0x3501,
    RG8I = 0x2302,
    RG8UI = 0x3302,
    RG16I = 0x2402,
    RG16UI = 0x3402,
    RG32I = 0x2502,
    RG32UI = 0x3502,
    RGB8I = 0x2303,
    RGB8UI = 0x3303,
    RGB16I = 0x2403,
    RGB16UI = 0x3403,
    RGB32I = 0x2503,
    RGB32UI = 0x3503,
    RGBA8I = 0x2304,
    RGBA8UI = 0x3304,
    RGBA16I = 0x2404,
    RGBA16UI = 0x3404,
    RGBA32I = 0x2504,
    RGBA32UI = 0x3504,
    DEPTH_COMPONENT16 = 0x0200,
    DEPTH_COMPONENT24 = 0x0300,
    DEPTH_COMPONENT32F = 0x0400,
    DEPTH24_STENCIL8 = 0x0310,
    DEPTH32F_STENCIL8 = 0x0410,
    _,
};
pub const texture_interpolation_t = enum(u8) {
    nearest = 0x01,
    linear = 0x02,
    _,
};

pub fn deallocate_and_reset(context: *xtr_context_t, allocator: std.mem.Allocator) void {
    for (&context.camera_map) |*camera| {
        camera.* = .{};
    }

    for (&context.buffer_map) |*buffer| {
        buffer.deallocate(allocator);
    }

    for (&context.texture_map) |*texture| {
        texture.* = .{};
    }
}

pub fn process_frame_input(context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io, proto_reader: *std.Io.Reader) !void {
    var frame_drops: u32 = 0;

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
            const msgtype: msgtype_t = @fromBackingInt(@intCast(try reader.takeInt(u16, .little)));
            //log.debug("msgtype {d} {}", .{ msglen, msgtype });
            switch (msgtype) {
                .frame_control_current_time => {
                    context.last_synced_realtime_usec = try reader.takeInt(i64, .little);
                    context.last_synced_realtime_local = .now(io, .awake);
                    // ...9 digits of seconds will be enough for now
                    log.debug("@{d:0>9}.{d:0>6} current time", .{ @divFloor(context.last_synced_realtime_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.last_synced_realtime_usec, 1000 * 1000))) });
                },

                .frame_control_frame_start => {
                    const proto_now = try reader.takeInt(i64, .little);
                    _ = &proto_now;
                    //log.debug("@{d:0>9}.{d:0>6} frame start", .{ @divFloor(proto_now, 1000 * 1000), @as(u32, @intCast(@mod(proto_now, 1000 * 1000))) });
                },

                .frame_control_frame_end => {
                    context.frame_ref_now_usec = try reader.takeInt(i64, .little);
                    //log.debug("@{d:0>9}.{d:0>6} frame end", .{ @divFloor(context.frame_ref_now_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.frame_ref_now_usec, 1000 * 1000))) });
                    if (context.last_synced_realtime_local.compare(.eq, .zero)) {
                        log.err("attempted to present a frame without syncing time first", .{});
                        return error.ProtocolViolation;
                    }
                    // Present it if we can!
                    const delta_usec = context.frame_ref_now_usec - context.last_synced_realtime_usec;
                    const delta_local = context.last_synced_realtime_local.durationTo(.now(io, .awake)).toMicroseconds();
                    if (delta_local <= delta_usec) {
                        try proto_reader.discardAll(msglen);
                        break :each_msg;
                    } else {
                        frame_drops += 1;
                    }
                },

                .frame_control_engine_time => {
                    context.realtime_ref_usec = try reader.takeInt(i64, .little);
                    context.realtime_base = @bitCast(try reader.takeInt(u64, .little));
                    context.realtime_delta1 = @bitCast(try reader.takeInt(u64, .little));
                    //log.debug("@{d:0>9}.{d:0>6} engine time {d:9.4} + {d:9.4}x", .{ @divFloor(context.realtime_ref_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.realtime_ref_usec, 1000 * 1000))), context.realtime_base, context.realtime_delta1 });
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
                        const buffer = &context.buffer_map[buffer_idx - 1];
                        buffer.deallocate(allocator);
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
                        const buffer = &context.buffer_map[buffer_idx - 1];
                        if (buffer.gl_object == 0) {
                            buffer.gl_object = (try helpers.ensure_nonzero(log, GL.GenBuffer(), error.Failed, "could not create buffer object", .{}));
                        }
                        buffer.gl_buffer_type = switch (buffer_type) {
                            .vertex_attributes => .ARRAY_BUFFER,
                            .vertex_indices => .ELEMENT_ARRAY_BUFFER,
                            .uniform_block_inputs => .UNIFORM_BUFFER,
                            else => |v| {
                                log.err("unhandled buffer type {X:0>2} ({})", .{ @backingInt(v), v });
                                return error.ProtocolViolation;
                            },
                        };
                        buffer.gl_access_hint = switch (access_hint) {
                            .draw_streaming => .STREAM_DRAW,
                            .draw_static => .STATIC_DRAW,
                            .no_hint, .draw_dynamic => .DYNAMIC_DRAW,
                            else => |v| {
                                log.err("unhandled access hint {X:0>2} ({})", .{ @backingInt(v), v });
                                return error.ProtocolViolation;
                            },
                        };
                        errdefer buffer.deallocate(allocator);
                        buffer.data = if (buffer.data) |data|
                            try allocator.realloc(data, size)
                        else
                            try allocator.alloc(u8, size);
                        buffer.size = size;
                        GL.BindBuffer(buffer.gl_buffer_type, buffer.gl_object);
                        GL.BufferData(buffer.gl_buffer_type, size, null, buffer.gl_access_hint);
                        GL.BindBuffer(buffer.gl_buffer_type, 0);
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
                        const buffer = &context.buffer_map[buffer_idx - 1];
                        if (offset +| size > buffer.size) {
                            log.err("buffer chunk upload {d} + {d} overflows buffer size {d}", .{ offset, size, buffer.size });
                            return error.ProtocolViolation;
                        }

                        //log.debug("loading chunk {d} offs {d} size {d}", .{ buffer_idx, offset, size });
                        GL.BindBuffer(buffer.gl_buffer_type, buffer.gl_object);
                        GL.BufferSubData(buffer.gl_buffer_type, offset, size, reader.buffered().ptr);
                        @memcpy(buffer.data.?[offset..][0..size], reader.buffered()[0..size]);
                        GL.BindBuffer(buffer.gl_buffer_type, 0);
                    }
                },

                .texture_control_texture_deallocate => {
                    const texture_idx = try reader.takeInt(u16, .little);

                    if (texture_idx < 1) {
                        log.err("invalid texture index {d}", .{texture_idx});
                        return error.ProtocolViolation;
                    }

                    if ((texture_idx - 1) < context.texture_map.len) {
                        const texture = &context.texture_map[texture_idx - 1];
                        if (texture.gl_object != 0) {
                            GL.DeleteTexture(texture.gl_object);
                            texture.* = .{};
                        }
                    }
                },

                .texture_control_texture_allocate_2d => {
                    const texture_idx = try reader.takeInt(u16, .little);
                    const data_type: texture_data_type_t = @fromBackingInt(try reader.takeInt(u16, .little));
                    const interpolation: texture_interpolation_t = @fromBackingInt(try reader.takeInt(u8, .little));
                    const x_len = try reader.takeInt(u16, .little);
                    const y_len = try reader.takeInt(u16, .little);

                    if (texture_idx < 1) {
                        log.err("invalid texture index {d}", .{texture_idx});
                        return error.ProtocolViolation;
                    }

                    if ((texture_idx - 1) < context.texture_map.len) {
                        const texture = &context.texture_map[texture_idx - 1];
                        if (texture.gl_object != 0) {
                            // Delete it first, glTexStorage*() has already made the image specs immutable
                            GL.DeleteTexture(texture.gl_object);
                            texture.* = .{};
                        }
                        if (texture.gl_object == 0) {
                            texture.gl_object = (try helpers.ensure_nonzero(log, GL.GenTexture(), error.Failed, "could not create texture object", .{}));
                        }
                        texture.data_type = data_type;
                        texture.interpolation = interpolation;
                        texture.gl_data_type, texture.gl_unsized_format, texture.gl_unsized_type = switch (data_type) {
                            .RGBA8 => .{ .RGBA8, .RGBA, .UNSIGNED_BYTE },
                            .RGB32F => .{ .RGB32F, .RGB, .FLOAT },
                            .RGBA32F => .{ .RGBA32F, .RGBA, .FLOAT },
                            else => |v| {
                                log.err("unhandled texture type {X:0>2} ({})", .{ @backingInt(v), v });
                                return error.ProtocolViolation;
                            },
                        };
                        texture.gl_mag_filter = switch (interpolation) {
                            .nearest => .NEAREST,
                            .linear => .LINEAR,
                            else => |v| {
                                log.err("unhandled interpolation type {X:0>2} ({})", .{ @backingInt(v), v });
                                return error.ProtocolViolation;
                            },
                        };
                        texture.x_len = x_len;
                        texture.y_len = y_len;
                        texture.mip_levels = 1;
                        // Ensure valid before attempting to mipmap
                        // Must be color-renderable and texture-filterable
                        if (texture.gl_data_type.can_be_mipmapped()) {
                            // Ensure power-of-2 before attempting to mipmap
                            if ((x_len & (x_len - 1)) == 0 and (y_len & (y_len - 1)) == 0) {
                                var xl = x_len;
                                var yl = y_len;
                                while (xl > 1 or yl > 1) {
                                    xl = (xl + 1) >> 1;
                                    yl = (yl + 1) >> 1;
                                    texture.mip_levels += 1;
                                }
                            }
                        }
                        GL.BindTexture(.TEXTURE_2D, texture.gl_object);
                        GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MAG_FILTER, texture.gl_mag_filter);
                        GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MIN_FILTER, if (texture.mip_levels == 1) .LINEAR else .LINEAR_MIPMAP_LINEAR);
                        GL.TexStorage2D(.TEXTURE_2D, texture.mip_levels, texture.gl_data_type, texture.x_len, texture.y_len);
                        GL.BindTexture(.TEXTURE_2D, 0);
                    }
                },

                .texture_control_texture_load_2d => {
                    const texture_idx = try reader.takeInt(u16, .little);
                    const x_offset = try reader.takeInt(u16, .little);
                    const y_offset = try reader.takeInt(u16, .little);
                    const x_len = try reader.takeInt(u16, .little);
                    const y_len = try reader.takeInt(u16, .little);
                    const size: u32 = @intCast(reader.bufferedLen());

                    if (texture_idx < 1) {
                        log.err("invalid texture index {d}", .{texture_idx});
                        return error.ProtocolViolation;
                    }

                    if ((texture_idx - 1) < context.texture_map.len) {
                        const texture = &context.texture_map[texture_idx - 1];
                        if (x_offset +| x_len > texture.x_len) {
                            log.err("texture chunk upload x {d} + {d} overflows texture len {d}", .{ x_offset, x_len, texture.x_len });
                            return error.ProtocolViolation;
                        }
                        if (y_offset +| y_len > texture.y_len) {
                            log.err("texture chunk upload y {d} + {d} overflows texture len {d}", .{ y_offset, y_len, texture.y_len });
                            return error.ProtocolViolation;
                        }

                        const pixel_size: u32 = texture.gl_data_type.external_size_per_pixel();
                        const needed_size: u64 = (@as(u64, pixel_size) * x_len) * y_len;
                        if (size != needed_size) {
                            log.err("texture chunk upload buffer of {d} bytes is != {d} bytes needed ({d} bytes per pixel)", .{ size, needed_size, pixel_size });
                            return error.ProtocolViolation;
                        }
                        // if (texture_idx == 3) { log.debug("data {d} {d} {d} {d} {X}", .{ x_offset, y_offset, x_len, y_len, reader.buffered() }); }
                        GL.BindTexture(.TEXTURE_2D, texture.gl_object);
                        GL.TexSubImage2D(.TEXTURE_2D, 0, x_offset, y_offset, x_len, y_len, texture.gl_unsized_format, texture.gl_unsized_type, reader.buffered().ptr);
                        GL.BindTexture(.TEXTURE_2D, 0);

                        texture.pending_mip_recalc = true;
                    }
                },

                else => |else_msgtype| {
                    log.err("unhandled input message type {X:0>4} ({})", .{ @backingInt(else_msgtype), else_msgtype });
                    return error.UnhandledInputMessage;
                },
            }
        }
        try proto_reader.discardAll(msglen);
    }

    // Deal to frame drops
    if (frame_drops >= 1) {
        log.warn("@{d:0>9}.{d:0>6} Frame drops: {d}", .{ @divFloor(context.frame_ref_now_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.frame_ref_now_usec, 1000 * 1000))), frame_drops });
    }

    // Update mipmap levels
    for (&context.texture_map) |*texture| {
        if (texture.pending_mip_recalc) {
            if (texture.mip_levels > 1) {
                GL.BindTexture(.TEXTURE_2D, texture.gl_object);
                GL.GenerateMipmap(.TEXTURE_2D);
                GL.BindTexture(.TEXTURE_2D, 0);
            }
            texture.pending_mip_recalc = false;
        }
    }
}
