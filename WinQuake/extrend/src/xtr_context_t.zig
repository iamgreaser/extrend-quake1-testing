const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.xtr_context_t);

const helpers = @import("helpers.zig");
const GL = @import("GL.zig");

pub const buffer_t = @import("buffer_t.zig");
pub const texture_t = @import("texture_t.zig");

const xtr_context_t = @This();

// TODO: Dynamically-sized arrays

// camera   1 = main
camera_map: objmap_t(xtr_camera_t, 1) = .{},

// buffer   1 = particle data
// buffer   2 = world triangles
// buffer   3 = world indices
// buffer   4 = separate world geometry + uniform blocks
// buffer   5 = common world uniform block
buffer_map: objmap_t(buffer_t, 5) = .{},

// texture   1 = world lightmap
// texture   2 = world main texture
// texture   3 = particle image
// texture   4 = particle ramp lookup table
texture_map: objmap_t(texture_t, 4) = .{},

proto_reader_alive: bool = true,

active_frame_request: bool = false,
pending_shutdown_request: bool = false,
pending_state_dump_request: bool = false,

last_synced_realtime_usec: i64 = 0,
last_synced_realtime_local: Io.Timestamp = .zero,

realtime_ref_usec: i64 = 0,
realtime_base: f64 = 0.0,
realtime_delta1: f64 = 0.0,
frame_ref_now_usec: i64 = 0,

// Diagnostic
frame_drops: u32 = 0,

pub fn objmap_t(comptime T: type, comptime N: usize) type {
    return struct {
        pub const len = N;
        a: [N]?T = @splat(null),

        fn find_opt_ptr_reference(om: *@This(), idx1: u16) !?*?T {
            if (idx1 < 1) {
                log.err("invalid {s} index {d}", .{ @typeName(T), idx1 });
                return error.ProtocolViolation;
            } else {
                const idx0 = idx1 - 1;
                if (idx0 < om.a.len) {
                    return &om.a[idx0];
                } else {
                    return null;
                }
            }
        }

        pub fn ensure_mutable_ptr(om: *@This(), idx1: u16) error{ProtocolViolation}!?*T {
            const opt_ptr = ((try om.find_opt_ptr_reference(idx1)) orelse return null);
            opt_ptr.* = opt_ptr.* orelse .{};
            return &opt_ptr.*.?;
        }

        pub fn existing_mutable_ptr(om: *@This(), idx1: u16) error{ProtocolViolation}!?*T {
            const opt_ptr = ((try om.find_opt_ptr_reference(idx1)) orelse return null);
            return &(opt_ptr.* orelse {
                log.err("attempted to use unallocated {s} index {d}", .{ @typeName(T), idx1 });
                return error.ProtocolViolation;
            });
        }

        pub fn deallocate_idx(om: *@This(), idx1: u16) void {
            if (om.find_opt_ptr_reference(idx1) catch |e| {
                log.err("invalid {s} index {d} ({})", .{ @typeName(T), idx1, e });
                // can't do an error here, shouldn't happen here, panic instead
                @panic("invalid index to deallocate");
                //return error.ProtocolViolation;
            }) |opt_ptr| {
                opt_ptr.* = null;
            }
        }

        pub fn mutable_ptr(om: *@This(), idx1: u16) !?*T {
            const opt_ptr = ((try om.find_opt_ptr_reference(idx1)) orelse return null);
            return if (opt_ptr.*) |*ptr| ptr else null;
        }

        pub fn const_ptr(om: *@This(), idx1: u16) !?*const T {
            return om.mutable_ptr(idx1);
        }

        pub fn deallocate_and_reset(om: *@This(), allocator: std.mem.Allocator) void {
            for (&om.a) |*opt_obj| {
                if (opt_obj.*) |*obj| {
                    obj.deallocate_and_reset(allocator);
                    opt_obj.* = null;
                }
            }
        }

        pub fn dump_state(om: *@This(), proto_writer: *std.Io.Writer) !void {
            for (&om.a, 1..) |*opt_ptr, idx| {
                if (opt_ptr.*) |*ptr| {
                    try ptr.dump_state(@intCast(idx), proto_writer);
                }
            }
        }
    };
}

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

    state_control_shutdown_request = 0x0501,
    state_control_state_dump_request = 0x0502,

    // Messages from renderer
    state_status_expected_shutdown = 0x8501,
    state_status_state_dump_start = 0x8502,
    state_status_state_dump_end = 0x8503,

    // Make this nonexhaustive
    _,
};

pub const xtr_camera_t = struct {
    mat_proj: GL.mat4 = GL.mat4.identity(),
    mat_view: GL.mat4 = GL.mat4.identity(),

    pub fn deallocate_and_reset(cam: *xtr_camera_t, allocator: std.mem.Allocator) void {
        _ = allocator;
        cam.* = .{};
    }

    pub fn dump_state(cam: *xtr_camera_t, camera_idx: u16, proto_writer: *std.Io.Writer) !void {
        try write_msg(proto_writer, .{ .camera_control_camera_set = .{
            .camera_idx = camera_idx,
            .view_matrix = cam.mat_view.a,
            .projection_matrix = cam.mat_proj.a,
        } });
    }
};

pub const msg_t = union(msgtype_t) {
    frame_control_current_time: struct {
        time_usec: i64,

        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = allocator;
            context.last_synced_realtime_usec = msg.time_usec;
            context.last_synced_realtime_local = .now(io, .awake);
            // ...9 digits of seconds will be enough for now
            log.debug("@{d:0>9}.{d:0>6} current time", .{ @divFloor(context.last_synced_realtime_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.last_synced_realtime_usec, 1000 * 1000))) });
        }
    },

    frame_control_frame_start: struct {
        used_time_usec: i64,

        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = .{ allocator, io };
            // Don't sync this way, otherwise you get frame hitching
            //context.last_synced_realtime_usec = msg.used_time_usec;
            //context.last_synced_realtime_local = .now(io, .awake);
            _ = .{msg};
            //log.debug("@{d:0>9}.{d:0>6} frame start", .{ @divFloor(proto_now, 1000 * 1000), @as(u32, @intCast(@mod(proto_now, 1000 * 1000))) });
            if (context.active_frame_request) {
                log.err("attempted to start a frame while a frame is already active", .{});
                return error.ProtocolViolation;
            }
            context.active_frame_request = true;
        }
    },

    frame_control_frame_end: struct {
        present_time_usec: i64,

        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = allocator;

            if (!context.active_frame_request) {
                log.err("attempted to end a frame that wasn't started", .{});
                return error.ProtocolViolation;
            }
            context.active_frame_request = false;

            context.frame_ref_now_usec = msg.present_time_usec;
            //log.debug("@{d:0>9}.{d:0>6} frame end", .{ @divFloor(context.frame_ref_now_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.frame_ref_now_usec, 1000 * 1000))) });
            if (context.last_synced_realtime_local.compare(.eq, .zero)) {
                log.err("attempted to present a frame without syncing time first", .{});
                return error.ProtocolViolation;
            }
            // Present it if we can!
            const delta_usec = context.frame_ref_now_usec - context.last_synced_realtime_usec;
            const delta_local = context.last_synced_realtime_local.durationTo(.now(io, .awake)).toMicroseconds();
            //log.debug("delta {d} vs {d}", .{ delta_local, delta_usec });
            if (delta_local <= delta_usec) {
                return error.EndOfFrame;
            } else {
                context.frame_drops += 1;
            }
        }
    },

    frame_control_engine_time: struct {
        base_time_usec: i64,
        base_time_engine: f64,
        delta1_sec: f64,

        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = .{ allocator, io };
            context.realtime_ref_usec = msg.base_time_usec;
            context.realtime_base = msg.base_time_engine;
            context.realtime_delta1 = msg.delta1_sec;
            //log.debug("@{d:0>9}.{d:0>6} engine time {d:9.4} + {d:9.4}x", .{ @divFloor(context.realtime_ref_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.realtime_ref_usec, 1000 * 1000))), context.realtime_base, context.realtime_delta1 });
        }
    },

    camera_control_camera_set: struct {
        camera_idx: u16,
        view_matrix: [4][4]f32,
        projection_matrix: [4][4]f32,

        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = .{ allocator, io };

            if (try context.camera_map.ensure_mutable_ptr(msg.camera_idx)) |cam| {
                cam.mat_view = .A(msg.view_matrix);
                cam.mat_proj = .A(msg.projection_matrix);
            }
        }
    },

    buffer_control_buffer_deallocate: buffer_t.submsg_buffer_control_buffer_deallocate_t,
    buffer_control_buffer_allocate: buffer_t.submsg_buffer_control_buffer_allocate_t,
    buffer_control_buffer_load: buffer_t.submsg_buffer_control_buffer_load_t,

    texture_control_texture_deallocate: texture_t.submsg_texture_control_texture_deallocate_t,
    texture_control_texture_allocate_2d: texture_t.submsg_texture_control_texture_allocate_2d_t,
    texture_control_texture_load_2d: texture_t.submsg_texture_control_texture_load_2d_t,

    state_control_shutdown_request: struct {
        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = .{ msg, allocator, io };
            log.info("Shutdown requested", .{});
            context.pending_shutdown_request = true;
        }
    },

    state_control_state_dump_request: struct {
        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = .{ msg, allocator, io };
            log.info("State dump requested", .{});
            context.pending_state_dump_request = true;
        }
    },

    //
    // Messages from renderer
    //

    state_status_expected_shutdown: struct {
        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = .{ msg, context, allocator, io };
        }
    },
    state_status_state_dump_start: struct {
        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = .{ msg, context, allocator, io };
        }
    },
    state_status_state_dump_end: struct {
        pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
            _ = .{ msg, context, allocator, io };
        }
    },
};

pub fn deallocate_and_reset(context: *xtr_context_t, allocator: std.mem.Allocator) void {
    context.camera_map.deallocate_and_reset(allocator);
    context.buffer_map.deallocate_and_reset(allocator);
    context.texture_map.deallocate_and_reset(allocator);
}

pub fn write_msg(proto_writer: *std.Io.Writer, msg: msg_t) !void {
    var writer_buffer: [0x10000]u8 = undefined;
    var writer = std.Io.Writer.fixed(&writer_buffer);
    try helpers.write_any(msg_t, log, &writer, msg);
    const data = writer.buffered();
    try proto_writer.writeInt(u32, @intCast(data.len), .little);
    try proto_writer.writeAll(data);
}

pub fn dump_state(context: *xtr_context_t, proto_writer: *std.Io.Writer) !void {
    // Start of dump
    try write_msg(proto_writer, .state_status_state_dump_start);

    // Time state
    try write_msg(proto_writer, .{ .frame_control_current_time = .{
        .time_usec = context.realtime_ref_usec,
    } });

    // Object maps
    try context.camera_map.dump_state(proto_writer);
    try context.texture_map.dump_state(proto_writer);
    try context.buffer_map.dump_state(proto_writer);

    // Emit this frame
    try write_msg(proto_writer, .{ .frame_control_frame_start = .{
        .used_time_usec = context.last_synced_realtime_usec,
    } });
    // add 0.001000 sec
    try write_msg(proto_writer, .{ .frame_control_engine_time = .{
        .base_time_usec = context.realtime_ref_usec,
        .base_time_engine = context.realtime_base,
        .delta1_sec = context.realtime_delta1,
    } });
    try write_msg(proto_writer, .{ .frame_control_frame_end = .{
        .present_time_usec = context.realtime_ref_usec,
    } });

    // End of dump
    try write_msg(proto_writer, .state_status_state_dump_end);
}

pub fn process_frame_input(context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io, proto_reader: *std.Io.Reader, proto_writer: *std.Io.Writer) !void {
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
            var msg: msg_t = undefined;
            try helpers.read_any(msg_t, log, &reader, &msg);
            switch (msg) {
                inline else => |submsg, ct_tag| {
                    if (false) {
                        log.debug("msg {s}", .{@tagName(ct_tag)});
                    }
                    submsg.apply(context, allocator, io) catch |e| switch (@as(@TypeOf(e) || error{EndOfFrame}, e)) {
                        error.EndOfFrame => {
                            try proto_reader.discardAll(msglen);
                            break :each_msg;
                        },
                        else => |ct_e| return ct_e,
                    };
                },
            }
        }
        try proto_reader.discardAll(msglen);

        if (!context.active_frame_request) {
            if (context.pending_state_dump_request) {
                break :each_msg;
            }
            if (context.pending_shutdown_request) {
                break :each_msg;
            }
        }
    }

    if (!context.active_frame_request) {
        //
        if (context.pending_state_dump_request) {
            log.info("Acting on state dump request", .{});
            context.pending_state_dump_request = false;
            try context.dump_state(proto_writer);
            try proto_writer.flush();
        }

        if (context.pending_shutdown_request) {
            log.info("Shutting down", .{});
            try write_msg(proto_writer, .state_status_expected_shutdown);
            try proto_writer.flush();
            context.proto_reader_alive = false;
            return error.ShutdownRequest;
        }
    }

    // Deal to frame drops
    if (context.frame_drops >= 1) {
        log.warn("@{d:0>9}.{d:0>6} Frame drops: {d}", .{ @divFloor(context.frame_ref_now_usec, 1000 * 1000), @as(u32, @intCast(@mod(context.frame_ref_now_usec, 1000 * 1000))), context.frame_drops });
        context.frame_drops = 0;
    }

    // Update mipmap levels
    for (&context.texture_map.a) |*opt_texture| {
        if (opt_texture.*) |*texture| {
            try texture.update_mipmap_levels();
        }
    }
}
