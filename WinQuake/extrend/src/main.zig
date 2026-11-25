const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.main);

const extrend = @import("extrend");
const C = @import("C");

const helpers = @import("helpers.zig");
const GL = @import("GL.zig");
const sdl_host = @import("sdl_host.zig");

const xtr_context_t = @import("xtr_context_t.zig");

pub fn main(init: std.process.Init) !void {
    // This is appropriate for anything that lives as long as the process.
    //const arena: std.mem.Allocator = init.arena.allocator();

    const io = init.io;
    const allocator = init.gpa;

    // Init SDL
    try sdl_host.init();
    defer sdl_host.deinit();

    // Load function pointers
    try GL.init();

    // Set up debug hook
    GL.DebugMessageCallback(on_gl_debug, null);
    log.info("Debug hook prepared", .{});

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
        \\uniform sampler2D tex_ramptable;
        \\uniform highp float realtime;
        \\void main() {
        \\  float dt = (realtime - i_starttime);
        \\  if (realtime < i_starttime || realtime > i_deadtime) {
        \\    gl_Position = vec4(0.0, 2.0, 2.0, 1.0);
        \\  } else {
        \\    vec3 pos = i_org0 + exp(dt*i_explode)*dt*(i_vel0 + vec3(0.0, 0.0, i_grav)*dt/2.0);
        \\    vec4 spos = mat_view * vec4(pos, 1.0);
        \\    spos.xy += vec2(i_tc.x, -i_tc.y) * 3.0 * 2.0;
        \\    gl_Position = mat_proj * spos;
        \\  }
        \\  v_color = (i_rampspeed == 0.0 ? i_color : texture(tex_ramptable, vec2(floor(i_rampoffs + i_rampspeed*dt)/float(8+1+8+1+6+1))).rgb);
        \\  v_tc = i_tc;
        \\}
        ,
        .fragment =
        \\out mediump vec4 o_color;
        \\uniform sampler2D tex_main;
        \\void main() {
        \\  mediump vec4 c = texture(tex_main, v_tc) * vec4(v_color, 1.0);
        \\  //mediump vec4 c = vec4(v_color, 1.0);
        \\  //mediump vec4 c = vec4(vec3(1.0), 1.0);
        \\  if (c.a <= 0.666) { discard; return; }
        \\  o_color = c;
        \\}
        ,
    });
    defer sprog_part.delete();

    // Create shader for world mesh while I don't have that functionality properly implemented yet
    const glpolyvert_t = extern struct {
        i_vertex: GL.vec3,
        i_tc_main: GL.vec2,
        i_tc_lightmap: GL.vec2,
        i_light_style: GL.uvec4,
        i_tc_main_bounds: GL.vec4,
    };
    const modelspec_t = extern struct {
        geom_offs: GL.GLuint,
        geom_len: GL.GLuint,
        _pad008: [2]GL.GLuint,
        mat_model: GL.mat4,
    };
    var sprog_dlight_depthonly = try shader_program_t(glpolyvert_t).create(.{
        .ubos = &.{"u_model"},
        .vertex =
        \\uniform highp mat4 mat_proj;
        \\uniform highp mat4 mat_view;
        \\struct model_t {
        \\  highp int geom_offs, geom_len, _pad008, _pad00C;
        \\  highp mat4 mat_model;
        \\};
        \\uniform highp uint model_idx;
        \\uniform u_model {
        \\  model_t per_model[256];
        \\};
        \\void main() {
        \\  highp vec4 v = vec4(i_vertex, 1.0);
        \\  // v.xy += vec2(
        \\  //   distortion_strength*sin(v.y*0.05+realtime)*sin(v.z*0.05+realtime),
        \\  //   distortion_strength*sin(v.x*0.05+realtime)*sin(v.z*0.05+realtime));
        \\  gl_Position = mat_proj * mat_view * per_model[model_idx].mat_model * v;
        \\}
        ,
        .fragment =
        \\void main() {
        \\}
        ,
    });
    defer sprog_dlight_depthonly.delete();

    var sprog_dlight = try shader_program_t(glpolyvert_t).create(.{
        .ubos = &.{ "u_common", "u_model" },
        .common =
        \\varying mediump vec2 v_tc_main;
        \\varying mediump vec2 v_tc_lightmap;
        \\varying mediump vec4 v_light_scale;
        \\varying mediump vec4 v_tc_main_bounds;
        \\varying mediump vec3 v_wpos;
        \\struct dlight_t {
        \\  highp vec4 pos_and_radius;
        \\};
        \\uniform u_common {
        \\  highp float light_style_table[256];
        \\  highp dlight_t dlights[32];
        \\};
        ,
        .vertex =
        \\uniform highp mat4 mat_proj;
        \\uniform highp mat4 mat_view;
        \\struct model_t {
        \\  highp int geom_offs, geom_len, _pad008, _pad00C;
        \\  highp mat4 mat_model;
        \\};
        \\uniform highp uint model_idx;
        \\uniform u_model {
        \\  model_t per_model[256];
        \\};
        \\// uniform float realtime;
        \\// uniform float distortion_strength;
        \\void main() {
        \\  highp vec4 v = vec4(i_vertex, 1.0);
        \\  // v.xy += vec2(
        \\  //   distortion_strength*sin(v.y*0.05+realtime)*sin(v.z*0.05+realtime),
        \\  //   distortion_strength*sin(v.x*0.05+realtime)*sin(v.z*0.05+realtime));
        \\  gl_Position = mat_proj * mat_view * per_model[model_idx].mat_model * v;
        \\  v_wpos = (per_model[model_idx].mat_model * v).xyz;
        \\  v_light_scale = vec4(
        \\    light_style_table[i_light_style[0]],
        \\    light_style_table[i_light_style[1]],
        \\    light_style_table[i_light_style[2]],
        \\    light_style_table[i_light_style[3]]);
        \\  v_tc_main = i_tc_main;
        \\  v_tc_lightmap = i_tc_lightmap;
        \\  v_tc_main_bounds = i_tc_main_bounds;
        \\}
        ,
        .fragment =
        \\out mediump vec4 o_color;
        \\uniform sampler2D tex_main;
        \\uniform sampler2D tex_lightmap;
        \\void main() {
        \\  mediump vec4 t_main = texture(tex_main, mod(v_tc_main, 1.0) * v_tc_main_bounds.zw + v_tc_main_bounds.xy);
        \\  mediump float t_light = min(1.0, dot(texture(tex_lightmap, v_tc_lightmap), v_light_scale));
        \\  t_light = pow(t_light, 0.5);
        \\  mediump vec2 fc = gl_FragCoord.xy*3.141593*2.0/32.0;
        \\  t_light += sin(fc.x)*sin(fc.y)*0.35/5.0;
        \\  t_light = floor(t_light*5.0+0.5)/6.0;
        \\  // o_color = t_main * vec4(vec3(t_light), 1.0);
        \\  mediump vec3 c = t_main.rgb * vec3(t_light);
        \\  for (mediump int i = 0; i < 32; i++) {
        \\    mediump float rad = dlights[i].pos_and_radius.w;
        \\    if (rad <= 0.0) { break; }
        \\    mediump float dist = distance(v_wpos, dlights[i].pos_and_radius.xyz);
        \\    if (dist < rad) { c += vec3(0.2, 0.1, 0.0)*pow((rad-dist)/rad, 2.0)*2.0; }
        \\  }
        \\  o_color = vec4(c, t_main.a);
        \\}
        ,
    });
    defer sprog_dlight.delete();

    var sprog_postproc_test_novbo = try shader_program_t(struct {}).create(.{
        .common =
        \\varying highp vec2 v_spos;
        ,
        .vertex =
        \\void main() {
        \\  highp vec2 v = vec2(gl_VertexID == 1 ? 2.0 : 0.0, gl_VertexID == 2 ? 2.0 : 0.0);
        \\  gl_Position = vec4(v*2.0-1.0, 0.0, 1.0);
        \\  v_spos = v;
        \\}
        ,
        .fragment =
        \\out mediump vec4 o_color;
        \\uniform mediump sampler2D tex_color;
        \\uniform highp sampler2D tex_depth;
        \\uniform highp mat4 mat_proj;
        \\uniform highp mat4 mat_view;
        \\//uniform highp mat4 imat_view;
        \\void main() {
        \\  //highp mat4 imat_proj = inverse(mat_proj);
        \\  highp mat4 imat_view = inverse(mat_view);
        \\  highp float d = texture(tex_depth, v_spos).r;
        \\  // r_proj_3d_matrix[(2*4)+2] = -((zFar+zNear)/(zFar-zNear));
        \\  // r_proj_3d_matrix[(3*4)+2] = -((2.0f*zFar*zNear)/(zFar-zNear));
        \\  // r_proj_3d_matrix[(2*4)+3] = -1.0f; <-- [2][3]
        \\  // r_proj_3d_matrix[(3*4)+3] = 0.0f;
        \\  highp float pA = mat_proj[2][2];
        \\  highp float pB = mat_proj[3][2];
        \\  highp float zdist = -pB/(d+pA);
        \\  highp vec4 eff_pos = vec4(vec2(v_spos*2.0 - 1.0)*vec2(1.0/mat_proj[0][0], 1.0/mat_proj[1][1])*-zdist, zdist, 1.0);
        \\  //highp vec4 eff_pos = vec4(vec2(v_spos*2.0 - 1.0)*-zdist, (pA*zdist + pB), -zdist);
        \\  //eff_pos = imat_proj * eff_pos;
        \\  eff_pos.w = 0.0;
        \\  eff_pos = imat_view * eff_pos;
        \\  eff_pos += mod(imat_view * vec4(0.0, 0.0, 0.0, 1.0), 64.0);
        \\  //eff_pos += imat_view * vec4(0.0, 0.0, 0.0, 1.0);
        \\  eff_pos.xyz = mod(eff_pos.xyz, 64.0);
        \\  eff_pos.xyz /= 64.0;
        \\  mediump vec3 c = texture(tex_color, v_spos).rgb;
        \\  //highp vec3 c = mod(eff_pos.xyz, vec3(1.0));
        \\  mediump float dnx = textureOffset(tex_depth, v_spos, ivec2(-2, 0)).r-d;
        \\  mediump float dny = textureOffset(tex_depth, v_spos, ivec2( 0,-2)).r-d;
        \\  mediump float dpx = d-textureOffset(tex_depth, v_spos, ivec2( 2, 0)).r;
        \\  mediump float dpy = d-textureOffset(tex_depth, v_spos, ivec2( 0, 2)).r;
        \\  mediump float ddx = (dpx-dnx)*d;
        \\  mediump float ddy = (dpy-dny)*d;
        \\  mediump float ddlarge = max(abs(ddx), abs(ddy));
        \\  //if (ddlarge >= 0.000002) { c = vec3(1.0, 0.5, 0.0); }
        \\  if (ddlarge >= 0.000002) { c = vec3(0.0, 0.0, 0.0); }
        \\  o_color = vec4(c, 1.0);
        \\}
        ,
    });
    defer sprog_postproc_test_novbo.delete();

    // Create postproc FBO and textures
    var fbo_postproc: GL.GLuint = 0;
    GL.GenFramebuffers(1, @ptrCast(&fbo_postproc));
    defer GL.DeleteFramebuffers(1, @ptrCast(&fbo_postproc));
    const tex_postproc_color = GL.GenTexture();
    defer GL.DeleteTexture(tex_postproc_color);
    const tex_postproc_depth = GL.GenTexture();
    defer GL.DeleteTexture(tex_postproc_depth);
    {
        GL.BindTexture(.TEXTURE_2D, tex_postproc_color);
        defer GL.BindTexture(.TEXTURE_2D, 0);
        GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MAG_FILTER, .LINEAR);
        GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MIN_FILTER, .LINEAR);
        GL.TexStorage2D(.TEXTURE_2D, 1, .RGBA8, sdl_host.screen_w, sdl_host.screen_h);
    }
    {
        GL.BindTexture(.TEXTURE_2D, tex_postproc_depth);
        defer GL.BindTexture(.TEXTURE_2D, 0);
        GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MAG_FILTER, .LINEAR);
        GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MIN_FILTER, .LINEAR);
        GL.TexStorage2D(.TEXTURE_2D, 1, .DEPTH24_STENCIL8, sdl_host.screen_w, sdl_host.screen_h);
    }
    {
        GL.BindFramebuffer(.FRAMEBUFFER, fbo_postproc);
        defer GL.BindFramebuffer(.FRAMEBUFFER, 0);
        GL.FramebufferTexture2D(.FRAMEBUFFER, C.GL_COLOR_ATTACHMENT0 + 0, .TEXTURE_2D, tex_postproc_color, 0);
        GL.FramebufferTexture2D(.FRAMEBUFFER, C.GL_DEPTH_STENCIL_ATTACHMENT, .TEXTURE_2D, tex_postproc_depth, 0);
    }

    const input_file = Io.File.stdin();
    defer input_file.close(io);
    const output_file = Io.File.stdout();
    defer output_file.close(io);

    // Set up input reader and output writer
    // Force the streaming syscall API as the input is normally a stream.
    var proto_reader_buffer: [0x10000 + 4]u8 = undefined;
    var proto_reader_file = input_file.readerStreaming(io, &proto_reader_buffer);
    const proto_reader = &proto_reader_file.interface;
    var proto_writer_buffer: [0x10000 + 4]u8 = undefined;
    var proto_writer_file = input_file.writerStreaming(io, &proto_writer_buffer);
    const proto_writer = &proto_writer_file.interface;

    // Build context
    var context = xtr_context_t{};
    defer context.deallocate_and_reset(allocator);

    // Start!
    log.info("Ready!", .{});

    each_frame: while (true) {
        // Initialise scene
        GL.ClearColor(0.1, 0.0, 0.2, 0.0);
        GL.ClearDepthf(1.0); // range is 0 <= depth <= 1; default is 1
        GL.BlendFunc(.SRC_ALPHA, .ONE_MINUS_SRC_ALPHA);
        GL.Enable(.DEPTH_TEST);
        GL.Enable(.CULL_FACE);
        GL.Clear(.{ .COLOR_BUFFER_BIT = true, .DEPTH_BUFFER_BIT = true });

        // Apply transformations
        var mat_model = GL.mat4.identity();
        _ = &mat_model;

        // Update scene
        context.process_frame_input(allocator, io, proto_reader, proto_writer) catch |e| switch (e) {
            error.ShutdownRequest => break :each_frame,
            else => |ct_e| return ct_e,
        };

        const realtime: f32 = @floatCast(context.realtime_base + @as(f64, @floatFromInt(context.frame_ref_now_usec -% context.realtime_ref_usec)) * context.realtime_delta1 / 1_000_000.0);
        //log.debug("realtime {d:9.4}", .{realtime});

        // Render
        main_scene: {
            const cam = (try context.camera_map.mutable_ptr(1)) orelse break :main_scene;

            // GLES 2.0 doesn't have VAOs, so we need to do this every time. - TODO: Not do the binds every time, because we're using GLES 3.0 now and that does have VAOs
            main_pass: {
                // Face windings are reversed from usual in Quake
                const buf = (try context.buffer_map.const_ptr(2)) orelse break :main_pass;
                const ibuf = (try context.buffer_map.const_ptr(3)) orelse break :main_pass;
                const u_model = (try context.buffer_map.const_ptr(4)) orelse break :main_pass;
                const u_common = (try context.buffer_map.const_ptr(5)) orelse break :main_pass;
                // log.debug("lights {any}", .{@as(*align(1) [5]f32, @ptrCast(u_common.data.?[0 .. 5 * 4])).*});

                // Clear FBO textures
                {
                    GL.BindFramebuffer(.FRAMEBUFFER, fbo_postproc);
                    defer GL.BindFramebuffer(.FRAMEBUFFER, 0);
                    GL.Clear(.{ .COLOR_BUFFER_BIT = true, .DEPTH_BUFFER_BIT = true });
                }

                // Depth-only pass, nearest point (less)
                {
                    GL.FrontFace(.CW);
                    defer GL.FrontFace(.CCW);

                    sprog_dlight_depthonly.begin(buf.gl_object);
                    defer sprog_dlight_depthonly.end();
                    GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_dlight_depthonly.program), "mat_proj"), 1, .FALSE, &cam.mat_proj);
                    GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_dlight_depthonly.program), "mat_view"), 1, .FALSE, &cam.mat_view);

                    GL.BindFramebuffer(.FRAMEBUFFER, fbo_postproc);
                    defer GL.BindFramebuffer(.FRAMEBUFFER, 0);

                    GL.BindBufferBase(.UNIFORM_BUFFER, GL.GetUniformBlockIndex(@intCast(sprog_dlight_depthonly.program), "u_model"), u_model.gl_object);
                    defer GL.BindBufferBase(.UNIFORM_BUFFER, GL.GetUniformBlockIndex(@intCast(sprog_dlight_depthonly.program), "u_model"), 0);
                    GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, ibuf.gl_object);
                    defer GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, 0);
                    for (@as([*]const modelspec_t, @ptrCast(@alignCast(u_model.data.?.ptr)))[0..@divExact(u_model.size, @sizeOf(modelspec_t))], 0..) |*mu, i| {
                        if (mu.geom_len == 0) break;
                        GL.Uniform1ui(GL.GetUniformLocation(@intCast(sprog_dlight_depthonly.program), "model_idx"), @intCast(i));
                        GL.DrawElements(.TRIANGLES, @intCast(mu.geom_len), .UNSIGNED_SHORT, @ptrFromInt(@as(usize, @intCast(mu.geom_offs))));
                    }
                }

                // Main pass
                {
                    GL.FrontFace(.CW);
                    defer GL.FrontFace(.CCW);
                    GL.DepthMask(.FALSE);
                    defer GL.DepthMask(.TRUE);
                    GL.DepthFunc(.EQUAL);
                    defer GL.DepthFunc(.LESS);

                    sprog_dlight.begin(buf.gl_object);
                    defer sprog_dlight.end();
                    GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_dlight.program), "mat_proj"), 1, .FALSE, &cam.mat_proj);
                    GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_dlight.program), "mat_view"), 1, .FALSE, &cam.mat_view);
                    GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_dlight.program), "tex_main"), 0);
                    GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_dlight.program), "tex_lightmap"), 1);
                    GL.BindBufferBase(.UNIFORM_BUFFER, GL.GetUniformBlockIndex(@intCast(sprog_dlight.program), "u_common"), u_common.gl_object);
                    defer GL.BindBufferBase(.UNIFORM_BUFFER, GL.GetUniformBlockIndex(@intCast(sprog_dlight.program), "u_common"), 0);
                    GL.BindBufferBase(.UNIFORM_BUFFER, GL.GetUniformBlockIndex(@intCast(sprog_dlight.program), "u_model"), u_model.gl_object);
                    defer GL.BindBufferBase(.UNIFORM_BUFFER, GL.GetUniformBlockIndex(@intCast(sprog_dlight.program), "u_model"), 0);
                    if (try context.texture_map.const_ptr(2)) |texture| {
                        GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                        GL.BindTexture(.TEXTURE_2D, texture.gl_object);
                    }
                    if (try context.texture_map.const_ptr(1)) |texture| {
                        GL.ActiveTexture(C.GL_TEXTURE0 + 1);
                        GL.BindTexture(.TEXTURE_2D, texture.gl_object);
                    }
                    GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                    defer ({
                        GL.ActiveTexture(C.GL_TEXTURE0 + 1);
                        GL.BindTexture(.TEXTURE_2D, 0);
                        GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                        GL.BindTexture(.TEXTURE_2D, 0);
                    });

                    GL.BindFramebuffer(.FRAMEBUFFER, fbo_postproc);
                    defer GL.BindFramebuffer(.FRAMEBUFFER, 0);

                    GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, ibuf.gl_object);
                    defer GL.BindBuffer(.ELEMENT_ARRAY_BUFFER, 0);
                    for (@as([*]const modelspec_t, @ptrCast(@alignCast(u_model.data.?.ptr)))[0..@divExact(u_model.size, @sizeOf(modelspec_t))], 0..) |*mu, i| {
                        if (mu.geom_len == 0) break;
                        GL.Uniform1ui(GL.GetUniformLocation(@intCast(sprog_dlight.program), "model_idx"), @intCast(i));
                        GL.DrawElements(.TRIANGLES, @intCast(mu.geom_len), .UNSIGNED_SHORT, @ptrFromInt(@as(usize, @intCast(mu.geom_offs))));
                    }
                }
            }

            particle_pass: {
                const buf = (try context.buffer_map.const_ptr(1)) orelse break :particle_pass;
                const tex_main = (try context.texture_map.const_ptr(3)) orelse break :particle_pass;
                const tex_ramptable = (try context.texture_map.const_ptr(4)) orelse break :particle_pass;
                // Face windings are reversed from usual in Quake
                GL.FrontFace(.CW);
                defer GL.FrontFace(.CCW);
                GL.Enable(.BLEND);
                defer GL.Disable(.BLEND);
                sprog_part.begin(buf.gl_object);
                defer sprog_part.end();
                GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_part.program), "mat_proj"), 1, .FALSE, &cam.mat_proj);
                GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_part.program), "mat_view"), 1, .FALSE, &cam.mat_view);
                GL.Uniform1f(GL.GetUniformLocation(@intCast(sprog_part.program), "realtime"), realtime);
                GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_part.program), "tex_main"), 0);
                GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_part.program), "tex_ramptable"), 1);
                GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                GL.BindTexture(.TEXTURE_2D, tex_main.gl_object);
                GL.ActiveTexture(C.GL_TEXTURE0 + 1);
                GL.BindTexture(.TEXTURE_2D, tex_ramptable.gl_object);
                GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                defer ({
                    GL.ActiveTexture(C.GL_TEXTURE0 + 1);
                    GL.BindTexture(.TEXTURE_2D, 0);
                    GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                    GL.BindTexture(.TEXTURE_2D, 0);
                });

                GL.BindFramebuffer(.FRAMEBUFFER, fbo_postproc);
                defer GL.BindFramebuffer(.FRAMEBUFFER, 0);

                const points_to_render: c_int = @intCast(@divExact(@as(usize, buf.size), @sizeOf(glparticlevert_t)));
                //log.debug("render {d} points", .{points_to_render});
                GL.DrawArrays(.TRIANGLES, 0, points_to_render);
            }

            // Final postproc pass
            GL.Finish();
            {
                GL.Disable(.DEPTH_TEST);
                defer GL.Enable(.DEPTH_TEST);
                sprog_postproc_test_novbo.begin(0);
                defer sprog_postproc_test_novbo.end();
                GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_postproc_test_novbo.program), "mat_proj"), 1, .FALSE, &cam.mat_proj);
                // Invert here
                var imat_view = cam.mat_view.transpose();
                for (0..3) |i| {
                    // TODO!
                    for (0..3) |j| {
                        imat_view.a[i][3] -= imat_view.a[3][j] * imat_view.a[i][j];
                    }
                    imat_view.a[3][i] = 0.0;
                }
                GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_postproc_test_novbo.program), "imat_view"), 1, .FALSE, &imat_view);
                GL.UniformMatrix4fv(GL.GetUniformLocation(@intCast(sprog_postproc_test_novbo.program), "mat_view"), 1, .FALSE, &cam.mat_view);
                GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_postproc_test_novbo.program), "tex_color"), 0);
                GL.Uniform1i(GL.GetUniformLocation(@intCast(sprog_postproc_test_novbo.program), "tex_depth"), 1);
                GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                GL.BindTexture(.TEXTURE_2D, tex_postproc_color);
                GL.ActiveTexture(C.GL_TEXTURE0 + 1);
                GL.BindTexture(.TEXTURE_2D, tex_postproc_depth);
                GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                defer ({
                    GL.ActiveTexture(C.GL_TEXTURE0 + 1);
                    GL.BindTexture(.TEXTURE_2D, 0);
                    GL.ActiveTexture(C.GL_TEXTURE0 + 0);
                    GL.BindTexture(.TEXTURE_2D, 0);
                });
                GL.DrawArrays(.TRIANGLES, 0, 3);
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

    {
        const out_file_name = "lastsupper.binlog";
        log.info("Dumping state to \"{s}\"", .{out_file_name});
        const out_file = try std.Io.Dir.cwd().createFile(io, out_file_name, .{});
        defer out_file.close(io);
        var dump_proto_writer_buffer: [0x10000 + 4]u8 = undefined;
        var dump_proto_writer = out_file.writer(io, &dump_proto_writer_buffer);
        {
            try context.dump_state(&dump_proto_writer.interface);
        }
        try dump_proto_writer.flush();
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
            ubos: []const [*:0]const u8 = &.{},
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
                        i32 => "int",
                        u32 => "uint",
                        GL.vec2 => "vec2",
                        GL.vec3 => "vec3",
                        GL.vec4 => "vec4",
                        GL.ivec2 => "ivec2",
                        GL.ivec3 => "ivec3",
                        GL.ivec4 => "ivec4",
                        GL.uvec2 => "uvec2",
                        GL.uvec3 => "uvec3",
                        GL.uvec4 => "uvec4",
                        else => |ct_type| @compileError("unhandled output type " ++ @typeName(ct_type)),
                    };
                    header_v_build = header_v_build ++ "in highp " ++ gl_type_str ++ " " ++ fi_name ++ ";\n";
                    header_f_build = header_f_build ++ "";
                }
                break :result .{ header_v_build, header_f_build };
            };
            GL.ShaderSource(shader_v, 3, &[_][*:0]const u8{
                ("#version 300 es\n#define varying out\nlayout(std140) uniform;\n" ++ header_v ++ "#line 1\n"),
                options.common,
                options.vertex,
            }, null);
            GL.ShaderSource(shader_f, 3, &[_][*:0]const u8{
                ("#version 300 es\n#define varying in\nlayout(std140) uniform;\n" ++ header_f ++ "#line 1\n"),
                options.common,
                options.fragment,
            }, null);
            // If you get more errors than what can fit, just focus on what's there.

            GL.CompileShader(shader_v);
            {
                var link_status: GL.GLint = C.GL_FALSE;
                GL.GetShaderiv(shader_v, C.GL_COMPILE_STATUS, @ptrCast(&link_status));
                var log_buf: [4096]u8 = undefined;
                var log_len: GL.GLsizei = 0;
                GL.GetShaderInfoLog(shader_v, @intCast(log_buf.len), &log_len, @ptrCast(&log_buf));
                if (log_len != 0) {
                    log.debug("Shader V log:\n{s}", .{log_buf[0..@intCast(log_len)]});
                }
                if (link_status != C.GL_TRUE) {
                    log.err("shader program failed to link", .{});
                    return error.ShaderCompileFailed;
                }
            }
            GL.CompileShader(shader_f);
            {
                var link_status: GL.GLint = C.GL_FALSE;
                GL.GetShaderiv(shader_f, C.GL_COMPILE_STATUS, @ptrCast(&link_status));
                var log_buf: [4096]u8 = undefined;
                var log_len: GL.GLsizei = 0;
                GL.GetShaderInfoLog(shader_f, @intCast(log_buf.len), &log_len, @ptrCast(&log_buf));
                if (log_len != 0) {
                    log.debug("Shader F log:\n{s}", .{log_buf[0..@intCast(log_len)]});
                }
                if (link_status != C.GL_TRUE) {
                    log.err("shader program failed to link", .{});
                    return error.ShaderCompileFailed;
                }
            }

            GL.AttachShader(program, shader_v);
            GL.AttachShader(program, shader_f);
            GL.LinkProgram(program);
            {
                var link_status: GL.GLint = C.GL_FALSE;
                GL.GetProgramiv(program, C.GL_LINK_STATUS, @ptrCast(&link_status));
                var log_buf: [4096]u8 = undefined;
                var log_len: GL.GLsizei = 0;
                GL.GetProgramInfoLog(program, @intCast(log_buf.len), &log_len, @ptrCast(&log_buf));
                if (log_len != 0) {
                    log.debug("Link log:\n{s}", .{log_buf[0..@intCast(log_len)]});
                }
                if (link_status != C.GL_TRUE) {
                    log.err("shader program failed to link", .{});
                    return error.ShaderCompileFailed;
                }
            }

            // There is an extra layer of indirection for UBOs, so identity-map it here.
            for (options.ubos) |name| {
                const bind = GL.GetUniformBlockIndex(@intCast(program), name);
                GL.UniformBlockBinding(program, bind, bind);
            }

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
                            GL.ivec2 => .{ 2, i32 },
                            GL.ivec3 => .{ 3, i32 },
                            GL.ivec4 => .{ 4, i32 },
                            GL.uvec2 => .{ 2, u32 },
                            GL.uvec3 => .{ 3, u32 },
                            GL.uvec4 => .{ 4, u32 },
                            else => .{ 1, fi_type },
                        },
                    };
                    const loc = GL.GetAttribLocation(@intCast(self.program), fi_name);
                    if (loc >= 0) {
                        if (T_base == f32) {
                            GL.VertexAttribPointer(
                                @intCast(loc),
                                T_len,
                                .from_zig_type(T_base),
                                .FALSE,
                                @sizeOf(T_va),
                                helpers.named_field_offset_ptr(T_va, fi_name),
                            );
                        } else {
                            GL.VertexAttribIPointer(
                                @intCast(loc),
                                T_len,
                                .from_zig_type(T_base),
                                @sizeOf(T_va),
                                helpers.named_field_offset_ptr(T_va, fi_name),
                            );
                        }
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
