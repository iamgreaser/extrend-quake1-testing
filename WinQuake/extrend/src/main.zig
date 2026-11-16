const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.main);

const extrend = @import("extrend");
const C = @import("C");

var sdlwnd: ?*C.SDL_Window = null;
var glctx: C.SDL_GLContext = null;
const screen_w = 1024;
const screen_h = 768;

pub fn main(init: std.process.Init) !void {
    // This is appropriate for anything that lives as long as the process.
    //const arena: std.mem.Allocator = init.arena.allocator();

    const io = init.io;

    _ = try ensure_nonzero(C.SDL_Init(C.SDL_INIT_VIDEO | C.SDL_INIT_EVENTS), error.Failed, "could not initialise SDL");
    defer _ = C.SDL_Quit();

    sdlwnd = try ensure_nonnull(C.SDL_CreateWindow(
        "external renderer",
        screen_w,
        screen_h,
        C.SDL_WINDOW_OPENGL,
    ), error.Failed, "could not create a window");
    defer ({
        C.SDL_DestroyWindow(sdlwnd);
        sdlwnd = null;
    });

    {
        C.SDL_GL_ResetAttributes();
        const ctx_attrs = .{
            .RED_SIZE = 8,
            .GREEN_SIZE = 8,
            .BLUE_SIZE = 8,
            .ALPHA_SIZE = 8,
            .DEPTH_SIZE = 24,
            .STENCIL_SIZE = 8,
            .DOUBLEBUFFER = 1,
            .CONTEXT_PROFILE_MASK = C.SDL_GL_CONTEXT_PROFILE_ES,
            .CONTEXT_FLAGS = C.SDL_GL_CONTEXT_DEBUG_FLAG,
            .CONTEXT_MAJOR_VERSION = 2,
            .CONTEXT_MINOR_VERSION = 0,
        };
        inline for (@typeInfo(@TypeOf(ctx_attrs)).@"struct".field_names) |fi_name| {
            _ = try ensure_nonzero(
                C.SDL_GL_SetAttribute(@field(C, "SDL_GL_" ++ fi_name), @field(ctx_attrs, fi_name)),
                error.Failed,
                "could not set OpenGL attribute \"" ++ fi_name ++ "\"",
            );
        }
    }
    glctx = try ensure_nonnull(C.SDL_GL_CreateContext(sdlwnd), error.Failed, "could not create an OpenGL context");
    defer ({
        _ = C.SDL_GL_DestroyContext(glctx);
        glctx = null;
    });

    _ = try ensure_nonzero(C.SDL_GL_MakeCurrent(sdlwnd, glctx), error.Failed, "could not use OpenGL context");
    defer ({
        _ = C.SDL_GL_MakeCurrent(sdlwnd, null);
    });

    const glad_version = try ensure_nonzero(C.gladLoadGL(C.SDL_GL_GetProcAddress), error.Failed, "could not prepare the GLAD OpenGL extension loader");
    log.info("GLAD reported version {d}", .{glad_version});
    // Fix up some breakage with GLAD not detecting stuff for GLES
    inline for (&.{
        "glClearDepthf",
        "glDepthRangef",
        "glGetShaderPrecisionFormat",
        "glReleaseShaderCompiler",
        "glShaderBinary",
    }) |name| {
        if (@field(C, "glad_" ++ name) == null) {
            @field(C, "glad_" ++ name) = @ptrCast(try ensure_nonnull(C.SDL_GL_GetProcAddress(name), error.Failed, "could not load the required GLES2 extension functions that GLAD forgot about (specifically \"" ++ name ++ "\")"));
        }
    }

    // Set up debug hook
    _ = C.glDebugMessageCallback(on_gl_debug, null);
    log.info("Debug hook prepared", .{});

    // Create shader
    const sprog_example: C.GLuint = @truncate(try ensure_nonzero(C.glCreateProgram(), error.Failed, "could not create shader program"));
    defer C.glDeleteProgram(sprog_example);
    const sprog_example_prog_v = try ensure_nonzero(C.glCreateShader(C.GL_VERTEX_SHADER), error.Failed, "could not create vertex shader");
    defer C.glDeleteShader(sprog_example_prog_v);
    const sprog_example_prog_f = try ensure_nonzero(C.glCreateShader(C.GL_FRAGMENT_SHADER), error.Failed, "could not create fragment shader");
    defer C.glDeleteShader(sprog_example_prog_f);
    const va_tri_t = struct { i_vertex: [3]f32, i_color: [3]f32 };

    const header_v, const header_f = result: {
        comptime var header_v_build: []const u8 = "";
        comptime var header_f_build: []const u8 = "";
        inline for (
            @typeInfo(va_tri_t).@"struct".field_names,
            @typeInfo(va_tri_t).@"struct".field_types,
        ) |fi_name, fi_type| {
            const gl_type_str = switch (fi_type) {
                f32 => "float",
                [2]f32 => "vec2",
                [3]f32 => "vec3",
                [4]f32 => "vec4",
                else => |ct_type| @compileError("unhandled output type " ++ @typeName(ct_type)),
            };
            header_v_build = header_v_build ++ "attribute highp " ++ gl_type_str ++ " " ++ fi_name ++ ";\n";
            header_f_build = header_f_build ++ "";
        }
        break :result .{ header_v_build, header_f_build };
    };
    C.glShaderSource(sprog_example_prog_v, 2, &[_][*c]const u8{
        ("#version 100\n" ++ header_v ++ "#line 1\n"),
        \\varying mediump vec4 v_color;
        \\void main() {
        \\  gl_Position = vec4(i_vertex, 1.0);
        \\  v_color = vec4(i_color, 1.0);
        \\}
    }, null);
    C.glShaderSource(sprog_example_prog_f, 2, &[_][*c]const u8{
        ("#version 100\n" ++ header_f ++ "#line 1\n"),
        \\varying mediump vec4 v_color;
        \\void main() {
        \\  gl_FragColor = v_color;
        \\}
    }, null);
    C.glCompileShader(sprog_example_prog_v);
    C.glCompileShader(sprog_example_prog_f);
    C.glAttachShader(sprog_example, sprog_example_prog_v);
    C.glAttachShader(sprog_example, sprog_example_prog_f);
    C.glLinkProgram(sprog_example);

    // Create VBO+VA
    const va_tri = [_]va_tri_t{
        .{ .i_vertex = .{ 0.0, 0.9, 0.5 }, .i_color = .{ 1.0, 0.0, 0.0 } },
        .{ .i_vertex = .{ 0.7, -0.5, 0.5 }, .i_color = .{ 0.0, 1.0, 0.0 } },
        .{ .i_vertex = .{ -0.7, -0.5, 0.5 }, .i_color = .{ 0.0, 0.0, 1.0 } },
    };
    var vbo_tri: C.GLuint = 0;
    C.glGenBuffers(1, &vbo_tri);
    defer ({
        C.glDeleteBuffers(1, &vbo_tri);
        vbo_tri = 0;
    });
    C.glBindBuffer(C.GL_ARRAY_BUFFER, vbo_tri);
    C.glBufferData(C.GL_ARRAY_BUFFER, @sizeOf(@TypeOf(va_tri)), &va_tri, C.GL_STATIC_DRAW);
    C.glBindBuffer(C.GL_ARRAY_BUFFER, 0);

    // Load input data filename
    const input_data_fname = "../protodump.binlog";
    //log.info("cwd \"{s}\"", .{try Io.Dir.cwd().realPathFileAlloc(io, ".", init.arena.allocator())});
    log.info("Loading \"{s}\"", .{input_data_fname});
    const input_file = try Io.Dir.cwd().openFile(io, input_data_fname, .{
        .mode = .read_only,
        .allow_directory = false,
    });
    defer input_file.close(io);

    // Start!
    log.info("Ready!", .{});

    for (0..30) |_| {
        // Initialise scene
        C.glClearColor(0.1, 0.0, 0.2, 0.0);
        C.glClearDepthf(0.0);
        C.glDisable(C.GL_DEPTH_TEST);
        C.glClear(C.GL_COLOR_BUFFER_BIT | C.GL_DEPTH_BUFFER_BIT);

        // Render
        // GLES 2.0 doesn't have VAOs, so we need to do this every time.
        {
            C.glUseProgram(sprog_example);
            defer C.glUseProgram(0);
            defer ({
                inline for (@typeInfo(@TypeOf(va_tri[0])).@"struct".field_names) |fi_name| {
                    C.glDisableVertexAttribArray(@intCast(C.glGetAttribLocation(@intCast(sprog_example), fi_name)));
                }
            });
            {
                C.glBindBuffer(C.GL_ARRAY_BUFFER, vbo_tri);
                defer C.glBindBuffer(C.GL_ARRAY_BUFFER, 0);
                inline for (
                    @typeInfo(@TypeOf(va_tri[0])).@"struct".field_names,
                    @typeInfo(@TypeOf(va_tri[0])).@"struct".field_types,
                ) |fi_name, fi_type| {
                    const T_len, const T_base = switch (@typeInfo(fi_type)) {
                        .array => |a| .{ a.len, a.child },
                        else => |ct_tag| @compileError("unhandled typeinfo " ++ @tagName(ct_tag)),
                    };
                    const gl_type = switch (T_base) {
                        f32 => C.GL_FLOAT,
                        else => |ct_type| @compileError("unhandled element type " ++ @typeName(ct_type)),
                    };
                    C.glVertexAttribPointer(
                        @intCast(C.glGetAttribLocation(@intCast(sprog_example), fi_name)),
                        T_len,
                        gl_type,
                        C.GL_FALSE,
                        @sizeOf(@TypeOf(va_tri[0])),
                        @ptrCast(@as([*c]const u8, @ptrFromInt(@intFromPtr(&@field(va_tri[0], fi_name)) - @intFromPtr(&va_tri[0])))),
                    );
                    C.glEnableVertexAttribArray(@intCast(C.glGetAttribLocation(@intCast(sprog_example), fi_name)));
                }
            }
            C.glDrawArrays(C.GL_TRIANGLES, 0, va_tri.len);
        }

        // Flip
        //C.glFinish();
        _ = C.SDL_GL_SwapWindow(sdlwnd);
    }

    log.info("Final GL error status: {d}", .{C.glGetError()});
}

fn on_gl_debug(source: C.GLenum, mtype: C.GLenum, id: C.GLuint, severity: C.GLenum, length: C.GLsizei, message: [*c]const C.GLchar, ud: ?*const anyopaque) callconv(.c) void {
    _ = ud;

    _ = source;
    _ = mtype;
    _ = id;
    _ = severity;

    log.info("GLDBG: {s}", .{if (message) |msg| msg[0..@intCast(length)] else "(null)"});
}

pub fn ensure_nonzero(v: anytype, fail_type: anyerror, msg_err: []const u8) !@TypeOf(v) {
    if (if (@TypeOf(v) == bool) (!v) else (v == @as(@TypeOf(v), 0))) {
        log.err("ERROR: {s}", .{msg_err});
        return fail_type;
    } else {
        return v;
    }
}

pub fn ensure_nonnull(v: anytype, fail_type: anyerror, msg_err: []const u8) !@typeInfo(@TypeOf(v)).optional.child {
    if (v) |result| {
        return result;
    } else {
        log.err("ERROR: {s}", .{msg_err});
        return fail_type;
    }
}
