const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.main);

const extrend = @import("extrend");
const C = @import("C");

const helpers = @import("helpers.zig");
const GL = @import("GL.zig");
const sdl_host = @import("sdl_host.zig");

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

pub fn main(init: std.process.Init) !void {
    // This is appropriate for anything that lives as long as the process.
    //const arena: std.mem.Allocator = init.arena.allocator();

    const io = init.io;

    // Init SDL
    try sdl_host.init();
    defer sdl_host.deinit();

    // Load function pointers
    try GL.init();

    // Set up debug hook
    GL.DebugMessageCallback(on_gl_debug, null);
    log.info("Debug hook prepared", .{});

    // Create shader
    const va_model_t = extern struct {
        i_vertex: GL.vec3,
        i_color: GL.vec3,
        i_tc: GL.vec2,
    };

    var sprog_example = try shader_program_t(va_model_t).create(.{
        .common =
        \\varying mediump vec4 v_color;
        \\varying mediump vec2 v_tc;
        ,
        .vertex =
        \\uniform highp mat4 mat_proj;
        \\uniform highp mat4 mat_model;
        \\uniform highp mat4 mat_view;
        \\void main() {
        \\  gl_Position = mat_proj * mat_view * mat_model * vec4(i_vertex, 1.0);
        \\  v_color = vec4(i_color, 1.0);
        \\  v_tc = i_tc;
        \\}
        ,
        .fragment =
        \\uniform sampler2D tex_main;
        \\void main() {
        \\  gl_FragColor = v_color * texture2D(tex_main, v_tc);
        \\}
        ,
    });
    defer sprog_example.delete();

    // Create shader for particles while I don't have that functionality implemented yet
    const glparticlevert_t = extern struct {
        i_starttime: f32,
        i_rampoffs: f32,
        i_rampspeed: f32,
        i_org0: GL.vec3,
        i_vel0: GL.vec3,
        i_grav: f32,
        i_explode: GL.vec3,
        i_color: GL.vec3,
        i_tc: GL.vec2,
        i_deadtime: f32,
    };

    var sprog_part = try shader_program_t(glparticlevert_t).create(.{
        .common =
        \\varying mediump vec3 v_color;
        \\varying mediump vec2 v_tc;
        ,
        .vertex =
        \\uniform highp mat4 mat_proj;
        \\uniform highp mat4 mat_view;
        \\// uniform highp vec3 ramptable[8+1+8+1+6+1];
        \\uniform highp float realtime;
        \\void main() {
        \\  float dt = (realtime - i_starttime);
        \\  if (realtime < i_starttime || realtime > i_deadtime) {
        \\    gl_Position = vec4(0.0, 2.0, 2.0, 1.0);
        \\  } else {
        \\    vec3 pos = i_org0 + exp(dt*i_explode)*dt*(i_vel0 + vec3(0.0, 0.0, i_grav)*dt/2.0);
        \\    vec4 spos = mat_view * vec4(pos, 1.0);
        \\    spos.xy += vec2(i_tc.x, -i_tc.y) * 3.0;
        \\    gl_Position = mat_proj * spos;
        \\  }
        \\  // v_color = (i_rampspeed == 0.0 ? i_color : ramptable[int(floor(i_rampoffs + i_rampspeed*dt))]);
        \\  v_color = i_color;
        \\  v_tc = i_tc;
        \\}
        ,
        .fragment =
        \\uniform sampler2D tex_main;
        \\void main() {
        \\  // vec4 c = texture(tex_main, v_tc) * vec4(v_color, 1.0);
        \\  mediump vec4 c = vec4(v_color, 1.0);
        \\  //mediump vec4 c = vec4(vec3(1.0), 1.0);
        \\  // if (c.a <= 0.666) { discard; return; }
        \\  gl_FragColor = c;
        \\}
        ,
    });
    defer sprog_part.delete();

    // Create shader for world mesh while I don't have that functionality properly implemented yet
    const glpolyvert_t = extern struct {
        i_vertex: GL.vec3,
        i_tc_main: GL.vec2,
        i_tc_lightmap: GL.vec2,
        i_light_style: GL.vec4,
    };
    var sprog_dlight = try shader_program_t(glpolyvert_t).create(.{
        .common =
        \\varying mediump vec2 v_tc_main;
        \\varying mediump vec2 v_tc_lightmap;
        \\varying mediump vec4 v_light_scale;
        ,
        .vertex =
        \\uniform highp mat4 mat_proj;
        \\uniform highp mat4 mat_view;
        \\uniform highp mat4 mat_model;
        \\// uniform float realtime;
        \\// uniform float distortion_strength;
        \\// uniform float light_style_table[256];
        \\void main() {
        \\  highp vec4 v = vec4(i_vertex, 1.0);
        \\  // v.xy += vec2(
        \\  //   distortion_strength*sin(v.y*0.05+realtime)*sin(v.z*0.05+realtime),
        \\  //   distortion_strength*sin(v.x*0.05+realtime)*sin(v.z*0.05+realtime));
        \\  gl_Position = mat_proj * mat_view * mat_model * v;
        \\  // v_light_scale = vec4(
        \\  //   light_style_table[int(floor(i_light_style[0]))],
        \\  //   light_style_table[int(floor(i_light_style[1]))],
        \\  //   light_style_table[int(floor(i_light_style[2]))],
        \\  //   light_style_table[int(floor(i_light_style[3]))]);
        \\  v_light_scale = vec4(1.0, 0.0, 0.0, 0.0);
        \\  v_tc_main = i_tc_main;
        \\  v_tc_lightmap = i_tc_lightmap;
        \\}
        ,
        .fragment =
        \\// uniform sampler2D tex_main;
        \\// uniform sampler2D tex_lightmap;
        \\void main() {
        \\  // mediump vec4 t_main = texture2D(tex_main, v_tc_main);
        \\  // mediump float t_light = min(1.0, dot(texture2D(tex_lightmap, v_tc_lightmap), v_light_scale));
        \\  // gl_FragColor = t_main * vec4(vec3(t_light), 1.0);
        \\  gl_FragColor = vec4(v_tc_lightmap, 0.5, 1.0);
        \\}
        ,
    });
    defer sprog_dlight.delete();

    // Prepare matrices
    const scale_x: f32 = @as(f32, sdl_host.screen_w) / @as(f32, sdl_host.screen_h);
    const scale_y: f32 = 1.0;
    const z_near: f32 = 0.1;
    const z_far: f32 = 1000.0;
    var mat_proj = GL.mat4.make_frustum_3d(
        -scale_x * z_near,
        scale_x * z_near,
        -scale_y * z_near,
        scale_y * z_near,
        z_near,
        z_far,
    ); // l,r,b,t,n,f
    //var mat_proj = GL.mat4.identity();
    //mat_proj = GL.mat4.identity();
    var mat_view = GL.mat4.identity().matmul(&GL.mat4.make_translate_3d(0.0, 0.0, -3.0));
    // and honestly, I don't care if these get modified or not.
    _ = &mat_proj;
    _ = &mat_view;

    // Bind texture uniforms
    {
        GL.UseProgram(sprog_example.program);
        defer GL.UseProgram(0);
        GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_example.program), "tex_main"), 0);
    }

    // Build texture
    const tex_example = GL.GenTexture();
    defer GL.DeleteTexture(tex_example);
    {
        GL.BindTexture(.TEXTURE_2D, tex_example);
        defer GL.BindTexture(.TEXTURE_2D, 0);
        GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MIN_FILTER, .LINEAR_MIPMAP_LINEAR);
        GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MAG_FILTER, .LINEAR);
        var buf: [64][64][1]u8 = undefined;
        for (&buf, 0..) |*row, ysz| {
            for (row, 0..) |*d, xsz| {
                const x: i32 = @intCast(xsz);
                const y: i32 = @intCast(ysz);
                const v: u8 = @intCast(((x ^ y) << 2) | ((x ^ y) >> (6 - 2)));
                d[0] = v;
            }
        }
        GL.TexImage2D(.TEXTURE_2D, 0, .LUMINANCE, 64, 64, 0, .LUMINANCE, .UNSIGNED_BYTE, &buf);
        GL.GenerateMipmap(.TEXTURE_2D);
    }

    // Create VBO+VA
    const va_model = [_]va_model_t{
        // +Z
        .{ .i_vertex = .A(.{ -1.0, -1.0, 1.0 }), .i_color = .A(.{ 1.0, 0.0, 0.0 }), .i_tc = .A(.{ 0.0, 1.0 }) },
        .{ .i_vertex = .A(.{ 1.0, -1.0, 1.0 }), .i_color = .A(.{ 0.0, 1.0, 0.0 }), .i_tc = .A(.{ 1.0, 1.0 }) },
        .{ .i_vertex = .A(.{ -1.0, 1.0, 1.0 }), .i_color = .A(.{ 0.0, 0.0, 1.0 }), .i_tc = .A(.{ 0.0, 0.0 }) },
        .{ .i_vertex = .A(.{ 1.0, 1.0, 1.0 }), .i_color = .A(.{ 0.7, 0.7, 0.0 }), .i_tc = .A(.{ 1.0, 0.0 }) },

        // +X
        .{ .i_vertex = .A(.{ 1.0, -1.0, 1.0 }), .i_color = .A(.{ 1.0, 0.0, 0.0 }), .i_tc = .A(.{ 0.0, 1.0 }) },
        .{ .i_vertex = .A(.{ 1.0, -1.0, -1.0 }), .i_color = .A(.{ 0.0, 1.0, 0.0 }), .i_tc = .A(.{ 1.0, 1.0 }) },
        .{ .i_vertex = .A(.{ 1.0, 1.0, 1.0 }), .i_color = .A(.{ 0.0, 0.0, 1.0 }), .i_tc = .A(.{ 0.0, 0.0 }) },
        .{ .i_vertex = .A(.{ 1.0, 1.0, -1.0 }), .i_color = .A(.{ 0.7, 0.7, 0.0 }), .i_tc = .A(.{ 1.0, 0.0 }) },

        // -Z
        .{ .i_vertex = .A(.{ 1.0, -1.0, -1.0 }), .i_color = .A(.{ 1.0, 0.0, 0.0 }), .i_tc = .A(.{ 0.0, 1.0 }) },
        .{ .i_vertex = .A(.{ -1.0, -1.0, -1.0 }), .i_color = .A(.{ 0.0, 1.0, 0.0 }), .i_tc = .A(.{ 1.0, 1.0 }) },
        .{ .i_vertex = .A(.{ 1.0, 1.0, -1.0 }), .i_color = .A(.{ 0.0, 0.0, 1.0 }), .i_tc = .A(.{ 0.0, 0.0 }) },
        .{ .i_vertex = .A(.{ -1.0, 1.0, -1.0 }), .i_color = .A(.{ 0.7, 0.7, 0.0 }), .i_tc = .A(.{ 1.0, 0.0 }) },

        // -X
        .{ .i_vertex = .A(.{ -1.0, -1.0, -1.0 }), .i_color = .A(.{ 1.0, 0.0, 0.0 }), .i_tc = .A(.{ 0.0, 1.0 }) },
        .{ .i_vertex = .A(.{ -1.0, -1.0, 1.0 }), .i_color = .A(.{ 0.0, 1.0, 0.0 }), .i_tc = .A(.{ 1.0, 1.0 }) },
        .{ .i_vertex = .A(.{ -1.0, 1.0, -1.0 }), .i_color = .A(.{ 0.0, 0.0, 1.0 }), .i_tc = .A(.{ 0.0, 0.0 }) },
        .{ .i_vertex = .A(.{ -1.0, 1.0, 1.0 }), .i_color = .A(.{ 0.7, 0.7, 0.0 }), .i_tc = .A(.{ 1.0, 0.0 }) },

        // +Y
        .{ .i_vertex = .A(.{ -1.0, 1.0, 1.0 }), .i_color = .A(.{ 1.0, 0.0, 0.0 }), .i_tc = .A(.{ 0.0, 1.0 }) },
        .{ .i_vertex = .A(.{ 1.0, 1.0, 1.0 }), .i_color = .A(.{ 0.0, 1.0, 0.0 }), .i_tc = .A(.{ 1.0, 1.0 }) },
        .{ .i_vertex = .A(.{ -1.0, 1.0, -1.0 }), .i_color = .A(.{ 0.0, 0.0, 1.0 }), .i_tc = .A(.{ 0.0, 0.0 }) },
        .{ .i_vertex = .A(.{ 1.0, 1.0, -1.0 }), .i_color = .A(.{ 0.7, 0.7, 0.0 }), .i_tc = .A(.{ 1.0, 0.0 }) },

        // -Y
        .{ .i_vertex = .A(.{ -1.0, -1.0, -1.0 }), .i_color = .A(.{ 1.0, 0.0, 0.0 }), .i_tc = .A(.{ 0.0, 1.0 }) },
        .{ .i_vertex = .A(.{ 1.0, -1.0, -1.0 }), .i_color = .A(.{ 0.0, 1.0, 0.0 }), .i_tc = .A(.{ 1.0, 1.0 }) },
        .{ .i_vertex = .A(.{ -1.0, -1.0, 1.0 }), .i_color = .A(.{ 0.0, 0.0, 1.0 }), .i_tc = .A(.{ 0.0, 0.0 }) },
        .{ .i_vertex = .A(.{ 1.0, -1.0, 1.0 }), .i_color = .A(.{ 0.7, 0.7, 0.0 }), .i_tc = .A(.{ 1.0, 0.0 }) },
    };
    const va_model_idx = [_][3]u16{
        .{ 0, 1, 2 },
        .{ 3, 2, 1 },
        .{ 4, 5, 6 },
        .{ 7, 6, 5 },
        .{ 8, 9, 10 },
        .{ 11, 10, 9 },
        .{ 12, 13, 14 },
        .{ 15, 14, 13 },
        .{ 16, 17, 18 },
        .{ 19, 18, 17 },
        .{ 20, 21, 22 },
        .{ 23, 22, 21 },
    };
    var vbo_model: GL.GLuint = GL.GenBuffer();
    defer ({
        GL.DeleteBuffer(vbo_model);
        vbo_model = 0;
    });
    {
        GL.BindBuffer(.ARRAY_BUFFER, vbo_model);
        defer GL.BindBuffer(.ARRAY_BUFFER, 0);
        GL.BufferData(.ARRAY_BUFFER, @sizeOf(@TypeOf(va_model)), &va_model, .STATIC_DRAW);
    }
    var vbo_model_idx: GL.GLuint = GL.GenBuffer();
    defer ({
        GL.DeleteBuffer(vbo_model_idx);
        vbo_model_idx = 0;
    });
    {
        GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, vbo_model_idx);
        defer GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, 0);
        GL.BufferData(.ELEMENT_ARRAY_BUFFER, @sizeOf(@TypeOf(va_model_idx)), &va_model_idx, .STATIC_DRAW);
    }

    // Load input data filename
    const input_data_fname = "../protodump.binlog";
    //log.info("cwd \"{s}\"", .{try Io.Dir.cwd().realPathFileAlloc(io, ".", init.arena.allocator())});
    log.info("Loading \"{s}\"", .{input_data_fname});
    const input_file = try Io.Dir.cwd().openFile(io, input_data_fname, .{
        .mode = .read_only,
        .allow_directory = false,
    });
    defer input_file.close(io);

    // Set up input reader
    // Force the streaming syscall API as the input is normally a stream.
    var proto_reader_buffer: [0x10000 + 4]u8 = undefined;
    var proto_reader_file = input_file.readerStreaming(io, &proto_reader_buffer);
    var proto_reader = &proto_reader_file.interface;
    var proto_reader_alive: bool = true;

    // Start!
    log.info("Ready!", .{});

    var buf_map: [3]xtr_buffer_t = @splat(.{});
    _ = &buf_map;

    var realtime_ref_usec: i64 = 0;
    var realtime_base: f64 = 0.0;
    var realtime_delta1: f64 = 0.0;
    var frame_ref_now_usec: i64 = 0;
    each_frame: while (true) {
        // Initialise scene
        GL.ClearColor(0.1, 0.0, 0.2, 0.0);
        //GL.ClearDepthf(1.0); // range is 0 <= depth <= 1; default is 1
        GL.Enable(.DEPTH_TEST);
        GL.Enable(.CULL_FACE);
        GL.Clear(.{ .COLOR_BUFFER_BIT = true, .DEPTH_BUFFER_BIT = true });

        // Apply transformations
        var mat_model = GL.mat4.identity();
        _ = &mat_model;

        // Update scene
        each_msg: while (proto_reader_alive) {
            const msglen = proto_reader.takeInt(u32, .little) catch |e| switch (e) {
                error.EndOfStream => {
                    log.warn("Input stream ended", .{});
                    proto_reader_alive = false;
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
                        frame_ref_now_usec = try reader.takeInt(i64, .little);
                        log.debug("@{d:0>9}.{d:0>6} frame end", .{ @divFloor(frame_ref_now_usec, 1000 * 1000), @as(u32, @intCast(@mod(frame_ref_now_usec, 1000 * 1000))) });
                        // Present it!
                        try proto_reader.discardAll(msglen);
                        break :each_msg;
                    },

                    .frame_control_engine_time => {
                        realtime_ref_usec = try reader.takeInt(i64, .little);
                        realtime_base = @bitCast(try reader.takeInt(u64, .little));
                        realtime_delta1 = @bitCast(try reader.takeInt(u64, .little));
                        log.debug("@{d:0>9}.{d:0>6} engine time {d:9.4} + {d:9.4}x", .{ @divFloor(realtime_ref_usec, 1000 * 1000), @as(u32, @intCast(@mod(realtime_ref_usec, 1000 * 1000))), realtime_base, realtime_delta1 });
                    },

                    .camera_control_camera_set => {
                        const camera_idx = try reader.takeInt(u16, .little);
                        if (camera_idx == 1) {
                            for (&mat_view.a) |*col| {
                                for (col) |*d| {
                                    d.* = @bitCast(try reader.takeInt(u32, .little));
                                }
                            }
                            for (&mat_proj.a) |*col| {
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

                        if ((buffer_idx - 1) < buf_map.len) {
                            const buf = &buf_map[buffer_idx - 1];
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

                        if ((buffer_idx - 1) < buf_map.len) {
                            const buf = &buf_map[buffer_idx - 1];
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

                        if ((buffer_idx - 1) < buf_map.len) {
                            const buf = &buf_map[buffer_idx - 1];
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

        const realtime: f32 = @floatCast(realtime_base + @as(f64, @floatFromInt(frame_ref_now_usec -% realtime_ref_usec)) * realtime_delta1 / 1_000_000.0);
        log.debug("realtime {d:9.4}", .{realtime});

        // Render
        // GLES 2.0 doesn't have VAOs, so we need to do this every time.
        {
            sprog_example.begin(vbo_model);
            defer sprog_example.end();
            GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_example.program), "mat_proj"), 1, .FALSE, &mat_proj);
            GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_example.program), "mat_view"), 1, .FALSE, &mat_view);
            GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_example.program), "mat_model"), 1, .FALSE, &mat_model);
            GL.ActiveTexture(C.GL_TEXTURE0 + 0);
            GL.BindTexture(.TEXTURE_2D, tex_example);
            defer ({
                GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                GL.BindTexture(.TEXTURE_2D, 0);
            });
            {
                GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, vbo_model_idx);
                defer GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, 0);
                GL.DrawElements(.TRIANGLES, va_model_idx.len * 3, .UNSIGNED_SHORT, @ptrFromInt(0));
            }
        }

        if (buf_map[1 - 1].gl_object != 0) {
            // Face windings are reversed from usual in Quake
            GL.FrontFace(.CW);
            defer GL.FrontFace(.CCW);
            const buf = &buf_map[1 - 1];
            sprog_part.begin(buf.gl_object);
            defer sprog_part.end();
            GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_part.program), "mat_proj"), 1, .FALSE, &mat_proj);
            GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_part.program), "mat_view"), 1, .FALSE, &mat_view);
            GL.Uniform1f(GL.GetUniformLocation(@intCast(sprog_part.program), "realtime"), realtime);
            //GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_part.program), "tex_main"), 0);
            //GL.ActiveTexture(C.GL_TEXTURE0 + 0);
            //GL.BindTexture(.TEXTURE_2D, tex_example);
            //defer ({
            //    GL.ActiveTexture(C.GL_TEXTURE0 + 0);
            //    GL.BindTexture(.TEXTURE_2D, 0);
            //});
            const points_to_render: c_int = @intCast(@divExact(@as(usize, buf.size), @sizeOf(glparticlevert_t)));
            //log.debug("render {d} points", .{points_to_render});
            GL.DrawArrays(.TRIANGLES, 0, points_to_render);
        }

        if (buf_map[2 - 1].gl_object != 0 and buf_map[3 - 1].gl_object != 0) {
            // Face windings are reversed from usual in Quake
            GL.FrontFace(.CW);
            defer GL.FrontFace(.CCW);
            const buf = &buf_map[2 - 1];
            const ibuf = &buf_map[3 - 1];
            sprog_dlight.begin(buf.gl_object);
            defer sprog_dlight.end();
            GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_dlight.program), "mat_proj"), 1, .FALSE, &mat_proj);
            GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_dlight.program), "mat_view"), 1, .FALSE, &mat_view);
            GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_dlight.program), "mat_model"), 1, .FALSE, &GL.mat4.identity());
            //GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_dlight.program), "tex_main"), 0);
            //GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_dlight.program), "tex_lightmap"), 1);
            //GL.ActiveTexture(C.GL_TEXTURE0 + 0);
            //GL.BindTexture(.TEXTURE_2D, tex_example);
            //GL.ActiveTexture(C.GL_TEXTURE0 + 1);
            //GL.BindTexture(.TEXTURE_2D, tex_example);
            //defer ({
            //    GL.ActiveTexture(C.GL_TEXTURE0 + 1);
            //    GL.BindTexture(.TEXTURE_2D, 0);
            //    GL.ActiveTexture(C.GL_TEXTURE0 + 0);
            //    GL.BindTexture(.TEXTURE_2D, 0);
            //});
            const tris_to_render: c_int = @intCast(@divExact(@as(usize, ibuf.size), 3 * @sizeOf(u16)));
            {
                GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, ibuf.gl_object);
                defer GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, 0);
                //log.debug("render {d} tris", .{tris_to_render});
                GL.DrawElements(.TRIANGLES, tris_to_render * 3, .UNSIGNED_SHORT, @ptrFromInt(0));
            }
        }

        // Flip
        GL.Finish();
        try sdl_host.present_frame();

        if (!try sdl_host.update()) {
            break :each_frame;
        }

        // Next frame!
    }

    log.info("Final GL error status: {d}", .{GL.GetError()});
}

fn on_gl_debug(source: GL.GLenum, mtype: GL.GLenum, id: GL.GLuint, severity: GL.GLenum, length: GL.GLsizei, message: [*c]const GL.GLchar, ud: ?*const anyopaque) callconv(.c) void {
    _ = ud;

    _ = source;
    _ = id;
    _ = severity;

    log.info("GLDBG: {s}", .{if (message) |msg| msg[0..@intCast(length)] else "(null)"});
    if (mtype == C.GL_DEBUG_TYPE_ERROR) {
        @panic("received GL error");
    }
}

pub fn shader_program_t(comptime T_va: type) type {
    return struct {
        const Self = @This();
        pub const CreateOptions = struct {
            common: [*:0]const u8 = "",
            vertex: [*:0]const u8,
            fragment: [*:0]const u8,
        };

        program: GL.GLuint,
        shader_v: GL.GLuint,
        shader_f: GL.GLuint,

        pub fn create(options: CreateOptions) !Self {
            const program: GL.GLuint = @truncate(try helpers.ensure_nonzero(log, GL.CreateProgram(), error.Failed, "could not create shader program", .{}));
            errdefer GL.DeleteProgram(program);
            const shader_v = try helpers.ensure_nonzero(log, GL.CreateShader(.VERTEX_SHADER), error.Failed, "could not create vertex shader", .{});
            errdefer GL.DeleteShader(shader_v);
            const shader_f = try helpers.ensure_nonzero(log, GL.CreateShader(.FRAGMENT_SHADER), error.Failed, "could not create fragment shader", .{});
            errdefer GL.DeleteShader(shader_f);

            const header_v, const header_f = result: {
                comptime var header_v_build: []const u8 = "";
                comptime var header_f_build: []const u8 = "";
                inline for (
                    @typeInfo(T_va).@"struct".field_names,
                    @typeInfo(T_va).@"struct".field_types,
                ) |fi_name, fi_type| {
                    const gl_type_str = switch (fi_type) {
                        f32 => "float",
                        GL.vec2 => "vec2",
                        GL.vec3 => "vec3",
                        GL.vec4 => "vec4",
                        else => |ct_type| @compileError("unhandled output type " ++ @typeName(ct_type)),
                    };
                    header_v_build = header_v_build ++ "attribute highp " ++ gl_type_str ++ " " ++ fi_name ++ ";\n";
                    header_f_build = header_f_build ++ "";
                }
                break :result .{ header_v_build, header_f_build };
            };
            GL.ShaderSource(shader_v, 3, &[_][*:0]const u8{
                ("#version 100\n" ++ header_v ++ "#line 1\n"),
                options.common,
                options.vertex,
            }, null);
            GL.ShaderSource(shader_f, 3, &[_][*:0]const u8{
                ("#version 100\n" ++ header_f ++ "#line 1\n"),
                options.common,
                options.fragment,
            }, null);
            GL.CompileShader(shader_v);
            GL.CompileShader(shader_f);
            GL.AttachShader(program, shader_v);
            GL.AttachShader(program, shader_f);
            GL.LinkProgram(program);
            // TODO: Program logs!
            return .{
                .program = program,
                .shader_v = shader_v,
                .shader_f = shader_f,
            };
        }

        pub fn delete(self: *Self) void {
            GL.DeleteShader(self.shader_f);
            GL.DeleteShader(self.shader_v);
            GL.DeleteProgram(self.program);
        }

        pub fn begin(self: *const Self, vbo: GL.GLuint) void {
            GL.UseProgram(self.program);
            {
                GL.BindBuffer(.ARRAY_BUFFER, vbo);
                defer GL.BindBuffer(.ARRAY_BUFFER, 0);
                inline for (
                    @typeInfo(T_va).@"struct".field_names,
                    @typeInfo(T_va).@"struct".field_types,
                ) |fi_name, fi_type| {
                    const T_len, const T_base = switch (@typeInfo(fi_type)) {
                        .array => |a| .{ a.len, a.child },
                        else => switch (fi_type) {
                            GL.vec2 => .{ 2, f32 },
                            GL.vec3 => .{ 3, f32 },
                            GL.vec4 => .{ 4, f32 },
                            else => .{ 1, fi_type },
                        },
                    };
                    const loc = GL.GetAttribLocation(@intCast(self.program), fi_name);
                    if (loc >= 0) {
                        GL.VertexAttribPointer(
                            @intCast(loc),
                            T_len,
                            .from_zig_type(T_base),
                            .FALSE,
                            @sizeOf(T_va),
                            helpers.named_field_offset_ptr(T_va, fi_name),
                        );
                        GL.EnableVertexAttribArray(@intCast(loc));
                    }
                }
            }
        }

        pub fn end(self: *const Self) void {
            inline for (@typeInfo(T_va).@"struct".field_names) |fi_name| {
                const loc = GL.GetAttribLocation(@intCast(self.program), fi_name);
                if (loc >= 0) {
                    GL.DisableVertexAttribArray(@intCast(loc));
                }
            }
            GL.UseProgram(0);
        }
    };
}

pub const xtr_buffer_t = struct {
    gl_object: GL.GLuint = 0,
    gl_buffer_type: GL.buffer_type_t = .ARRAY_BUFFER,
    gl_access_hint: GL.buffer_usage_t = .DYNAMIC_DRAW,
    size: u32 = 0,
};
