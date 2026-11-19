// GLES 2.0 extension loader and wrapper.

const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.GL);

const C = @import("C");

const helpers = @import("helpers.zig");

//
// Loader for everything
//

pub fn init() !void {
    // Auto-fill function pointers
    inline for (
        @typeInfo(@This()).@"struct".decl_names,
    ) |decl_name| {
        switch (@typeInfo(@TypeOf(@field(@This(), decl_name)))) {
            .pointer => |ti| {
                if (ti.size == .one) {
                    switch (@typeInfo(ti.child)) {
                        .@"fn" => {
                            const used_decl_name = if (decl_name[0] == '_') decl_name[1..] else decl_name;
                            // NOTE: SDL_GL_GetProcAddress() seems to load a dummy pointer on failure, so this cannot fail?
                            const ptr = try helpers.ensure_nonnull(
                                log,
                                @as(?*const ti.child, @ptrCast(C.SDL_GL_GetProcAddress("gl" ++ used_decl_name))),
                                error.Failed,
                                "could not load function \"{s}\"",
                                .{decl_name},
                            );
                            //log.debug("name {s} ptr {*}", .{ decl_name, ptr });
                            @field(@This(), decl_name) = @ptrCast(ptr);
                        },
                        else => {}, // Don't care
                    }
                }
            },
            else => {}, // Don't care
        }
    }
}

//
// Types
//

pub const GLboolean = enum(C.GLboolean) { FALSE = @intCast(C.GL_FALSE), TRUE = @intCast(C.GL_TRUE) };
pub const GLboolean_alwaysfalse = enum(C.GLboolean) { FALSE = @intCast(C.GL_FALSE) };
pub const GLbyte = C.GLbyte;
pub const GLubyte = C.GLubyte;
pub const GLchar = C.GLchar;
pub const GLshort = C.GLshort;
pub const GLushort = C.GLushort;
pub const GLint = C.GLint;
pub const GLuint = C.GLuint;
pub const GLsizei = C.GLsizei;

pub const GLintptr = C.GLintptr;
pub const GLsizeiptr = C.GLsizeiptr;

pub const GLfixed = C.GLfixed;

pub const GLenum = C.GLenum;
pub const GLbitfield = C.GLbitfield;

pub const GLfloat = C.GLfloat;
pub const GLclampf = C.GLclampf;

//
// GLSL-compatible types
//
fn vec(comptime T: type, comptime N: u8) type {
    return extern union {
        // Array
        a: [N]T,
        // Vertex
        v: switch (N) {
            2 => extern struct { x: T, y: T },
            3 => extern struct { x: T, y: T, z: T },
            4 => extern struct { x: T, y: T, z: T, w: T },
            else => @compileError("unhandled vector width"),
        },
        // Color
        c: switch (N) {
            2 => extern struct { r: T, g: T },
            3 => extern struct { r: T, g: T, b: T },
            4 => extern struct { r: T, g: T, b: T, a: T },
            else => @compileError("unhandled vector width"),
        },
        // Texture Coordinate
        tc: switch (N) {
            2 => extern struct { s: T, t: T },
            3 => extern struct { s: T, t: T, p: T },
            4 => extern struct { s: T, t: T, p: T, q: T },
            else => @compileError("unhandled vector width"),
        },

        // Constructor
        pub fn A(a: [N]T) @This() {
            return .{ .a = a };
        }

        pub fn zero() @This() {
            return .{ .a = @splat(0) };
        }
    };
}
pub const vec2 = vec(f32, 2);
pub const vec3 = vec(f32, 3);
pub const vec4 = vec(f32, 4);

fn mat(comptime T: type, comptime N: u8) type {
    // In this case, T *MUST* be a floating-point type.
    const vec_type = switch (N) {
        2 => vec2,
        3 => vec3,
        4 => vec4,
        else => @compileError("unhandled matrix dimension"),
    };
    return extern union {
        // Array: [column][row]
        a: [N][N]T,

        // Constructors
        pub fn A(a: [N][N]T) @This() {
            return .{ .a = a };
        }

        pub fn zero() @This() {
            return .{ .a = @splat(@splat(0)) };
        }

        pub fn identity() @This() {
            return comptime m: {
                var m = @This().zero();
                for (0..N) |i| {
                    m.a[i][i] = 1;
                }
                break :m m;
            };
        }

        // Classic OpenGL 1.0 constructors
        pub fn make_rotate_rad(angle: T, x: T, y: T, z: T) @This() {
            if (N != 4) {
                @compileError("cannot use this function for a non-4x4 matrix");
            }
            const vl = @max(0.0001, @sqrt(x * x + y * y + z * z));
            const xn = x / vl;
            const yn = y / vl;
            const zn = z / vl;
            const s: T = @sin(angle);
            const c: T = @cos(angle);
            //
            // u = normalized (x,y,z) T
            //
            //     (  0 -zn  yn )
            // S = ( zn   0 -xn )
            //     (-yn  xn   0 )
            //
            // top-left 3x3 = u.uT + cos(ang)*(Identity - u.uT) + sin(ang)*S
            return (@This(){ .a = .{
                .{ (xn * xn) * (1 - c) + c, -zn * s + (xn * yn) * (1 - c), yn * s + (xn * zn) * (1 - c), 0 },
                .{ zn * s + (yn * xn) * (1 - c), (yn * yn) * (1 - c) + c, -xn * s + (yn * zn) * (1 - c), 0 },
                .{ -yn * s + (zn * xn) * (1 - c), xn * s + (zn * yn) * (1 - c), (zn * xn) * (1 - c) + c, 0 },
                .{ 0, 0, 0, 1 },
            } }).transpose();
        }

        pub fn make_scale_3d(x: T, y: T, z: T) @This() {
            if (N != 4) {
                @compileError("cannot use this function for a non-4x4 matrix");
            }
            return (@This(){ .a = .{
                .{ x, 0, 0, 0 },
                .{ 0, y, 0, 0 },
                .{ 0, 0, z, 0 },
                .{ 0, 0, 0, 1 },
            } }).transpose();
        }

        pub fn make_translate_3d(x: T, y: T, z: T) @This() {
            if (N != 4) {
                @compileError("cannot use this function for a non-4x4 matrix");
            }
            return (@This(){ .a = .{
                .{ 1, 0, 0, x },
                .{ 0, 1, 0, y },
                .{ 0, 0, 1, z },
                .{ 0, 0, 0, 1 },
            } }).transpose();
        }

        pub fn make_frustum_3d(l: T, r: T, b: T, t: T, n: T, f: T) @This() {
            if (N != 4) {
                @compileError("cannot use this function for a non-4x4 matrix");
            }
            return (@This(){ .a = .{
                .{ 2 * n / (r - l), 0, (r + l) / (r - l), 0 },
                .{ 0, 2 * n / (t - b), (t + b) / (t - b), 0 },
                .{ 0, 0, -(f + n) / (f - n), -2 * f * n / (f - n) },
                .{ 0, 0, -1, 0 },
            } }).transpose();
        }

        pub fn make_ortho_3d(l: T, r: T, b: T, t: T, n: T, f: T) @This() {
            if (N != 4) {
                @compileError("cannot use this function for a non-4x4 matrix");
            }
            return (@This(){ .a = .{
                .{ 2 / (r - l), 0, 0, -(r + l) / (r - l) },
                .{ 0, 2 / (t - b), 0, -(t + b) / (t - b) },
                .{ 0, 0, -2 / (f - n), -(f + n) / (f - n) },
                .{ 0, 0, 0, 1 },
            } }).transpose();
        }

        // Basic operations
        pub fn transpose(self: *const @This()) @This() {
            var m = @This().zero();
            for (0..N) |i| {
                for (0..N) |j| {
                    m.a[i][j] = self.a[j][i];
                }
            }
            return m;
        }

        pub fn matmul(self: *const @This(), other: *const @This()) @This() {
            var m = @This().zero();
            for (0..N) |i| {
                for (0..N) |j| {
                    // i = column, j = row
                    var accum: T = 0;
                    for (0..N) |k| {
                        // row of self, column of other
                        accum += self.a[k][j] * other.a[i][k];
                    }
                    m.a[i][j] = accum;
                }
            }
            return m;
        }

        pub fn mul(self: *const @This(), other: *const vec_type) vec_type {
            var v = vec_type.zero();
            for (0..N) |i| {
                // i = row
                var accum: T = 0;
                for (0..N) |j| {
                    // row of self, column of other
                    accum += self.a[j][i] * other.a[j];
                }
                v[i] = accum;
            }
            return v;
        }
    };
}
pub const mat2 = mat(f32, 2);
pub const mat3 = mat(f32, 3);
pub const mat4 = mat(f32, 4);

//
// GLES20: Not actually defined anywhere, but can be worked out
//

// Sort these using Unix `sort`!
pub const enable_type_t = enum(GLenum) {
    BLEND = C.GL_BLEND,
    CULL_FACE = C.GL_CULL_FACE,
    DEPTH_TEST = C.GL_DEPTH_TEST,
    DITHER = C.GL_DITHER,
    POLYGON_OFFSET_FILL = C.GL_POLYGON_OFFSET_FILL,
    SAMPLE_ALPHA_TO_COVERAGE = C.GL_SAMPLE_ALPHA_TO_COVERAGE,
    SAMPLE_COVERAGE = C.GL_SAMPLE_COVERAGE,
    SCISSOR_TEST = C.GL_SCISSOR_TEST,
    STENCIL_TEST = C.GL_STENCIL_TEST,
};
pub var Enable: *const fn (enable_type_t) callconv(.c) void = undefined;
pub var Disable: *const fn (enable_type_t) callconv(.c) void = undefined;

//
// GLES20: 2.5 GL Errors
//

pub var GetError: *const fn () callconv(.c) GLenum = undefined;

//
// GLES20: 2.7 Current Vertex State
//

pub var VertexAttrib1f: *const fn (GLuint, GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib2f: *const fn (GLuint, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib3f: *const fn (GLuint, GLfloat, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib4f: *const fn (GLuint, GLfloat, GLfloat, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib1fv: *const fn (GLuint, [*]const GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib2fv: *const fn (GLuint, [*]const GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib3fv: *const fn (GLuint, [*]const GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib4fv: *const fn (GLuint, [*]const GLfloat) callconv(.c) void = undefined;

//
// GLES20: 2.8 Vertex Arrays
//

pub const attribute_type_t = enum(GLenum) {
    BYTE = C.GL_BYTE,
    UNSIGNED_BYTE = C.GL_UNSIGNED_BYTE,
    SHORT = C.GL_SHORT,
    UNSIGNED_SHORT = C.GL_UNSIGNED_SHORT,
    FIXED = C.GL_FIXED,
    FLOAT = C.GL_FLOAT,

    pub fn from_zig_type(comptime T: type) @This() {
        return switch (T) {
            i8 => .BYTE,
            u8 => .UNSIGNED_BYTE,
            i16 => .SHORT,
            u16 => .UNSIGNED_SHORT,
            // Not sure how to handle FIXED, and also not really interested in supporting it properly, I think this is mostly for partial compatibility with GLES1?
            f32 => .FLOAT,
            else => |ct_type| @compileError("unhandled attribute type " ++ @typeName(ct_type)),
        };
    }
};
pub var VertexAttribPointer: *const fn (GLuint, GLint, attribute_type_t, GLboolean, GLsizei, *allowzero const anyopaque) callconv(.c) void = undefined;

pub var EnableVertexAttribArray: *const fn (GLuint) callconv(.c) void = undefined;
pub var DisableVertexAttribArray: *const fn (GLuint) callconv(.c) void = undefined;

pub const primitive_type_t = enum(GLenum) {
    POINTS = C.GL_POINTS,
    LINE_STRIP = C.GL_LINE_STRIP,
    LINE_LOOP = C.GL_LINE_LOOP,
    LINES = C.GL_LINES,
    TRIANGLE_STRIP = C.GL_TRIANGLE_STRIP,
    TRIANGLE_FAN = C.GL_TRIANGLE_FAN,
    TRIANGLES = C.GL_TRIANGLES,
};
pub var DrawArrays: *const fn (primitive_type_t, GLint, GLsizei) callconv(.c) void = undefined;
pub const element_index_type_t = enum(GLenum) {
    UNSIGNED_BYTE = C.GL_UNSIGNED_BYTE,
    UNSIGNED_SHORT = C.GL_UNSIGNED_SHORT,

    pub fn from_zig_type(comptime T: type) @This() {
        return switch (T) {
            u8 => .UNSIGNED_BYTE,
            u16 => .UNSIGNED_SHORT,
            else => |ct_type| @compileError("unhandled element type " ++ @typeName(ct_type)),
        };
    }
};
pub var DrawElements: *const fn (primitive_type_t, GLsizei, element_index_type_t, *allowzero const anyopaque) callconv(.c) void = undefined;

//
// GLES20: 2.9 Buffer Objects
//

pub const buffer_type_t = enum(GLenum) {
    ARRAY_BUFFER = C.GL_ARRAY_BUFFER,
    ELEMENT_ARRAY_BUFFER = C.GL_ELEMENT_ARRAY_BUFFER,
};
pub var BindBuffer: *const fn (buffer_type_t, GLuint) callconv(.c) void = undefined;

pub var DeleteBuffers: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub fn DeleteBuffer(buffer: GLuint) void {
    DeleteBuffers(1, &.{buffer});
}
pub var GenBuffers: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub fn GenBuffer() GLuint {
    var result = [1]GLuint{0};
    GenBuffers(1, &result);
    return result[0];
}

pub const buffer_usage_t = enum(GLenum) {
    STATIC_DRAW = C.GL_STATIC_DRAW,
    DYNAMIC_DRAW = C.GL_DYNAMIC_DRAW,
    STREAM_DRAW = C.GL_STREAM_DRAW,
};
pub var BufferData: *const fn (buffer_type_t, GLsizeiptr, ?*const anyopaque, buffer_usage_t) callconv(.c) void = undefined;
pub var BufferSubData: *const fn (buffer_type_t, GLintptr, GLsizeiptr, *const anyopaque) callconv(.c) void = undefined;

//
// GLES20: 2.10 Vertex Shaders
//

pub const shader_type_t = enum(GLenum) {
    VERTEX_SHADER = C.GL_VERTEX_SHADER,
    FRAGMENT_SHADER = C.GL_FRAGMENT_SHADER,
};
pub var CreateShader: *const fn (shader_type_t) callconv(.c) GLuint = undefined;
pub var ShaderSource: *const fn (GLuint, GLsizei, [*]const [*:0]const GLchar, ?*const GLint) callconv(.c) void = undefined;
pub var CompileShader: *const fn (GLuint) callconv(.c) void = undefined;
pub var ReleaseShaderCompiler: *const fn () callconv(.c) void = undefined;
pub var DeleteShader: *const fn (GLuint) callconv(.c) void = undefined;
// not bothering with ShaderBinary for now

pub var CreateProgram: *const fn () callconv(.c) GLuint = undefined;
pub var AttachShader: *const fn (GLuint, GLuint) callconv(.c) void = undefined;
pub var DetachShader: *const fn (GLuint, GLuint) callconv(.c) void = undefined;
pub var LinkProgram: *const fn (GLuint) callconv(.c) void = undefined;
pub var UseProgram: *const fn (GLuint) callconv(.c) void = undefined;
pub var DeleteProgram: *const fn (GLuint) callconv(.c) void = undefined;

pub var GetActiveAttrib: *const fn (GLuint, GLuint, GLsizei, ?*GLsizei, *GLint, *GLenum, [*:0]GLchar) callconv(.c) GLint = undefined;
pub var GetAttribLocation: *const fn (GLint, [*:0]const GLchar) callconv(.c) GLint = undefined;
pub var BindAttribLocation: *const fn (GLint, GLuint, [*:0]const GLchar) callconv(.c) void = undefined;

pub var GetUniformLocation: *const fn (GLint, [*:0]const GLchar) callconv(.c) GLint = undefined;
pub var GetActiveUniform: *const fn (GLuint, GLuint, GLsizei, ?*GLsizei, *GLint, *GLenum, [*:0]GLchar) callconv(.c) GLint = undefined;

pub var Uniform1f: *const fn (GLint, GLfloat) callconv(.c) void = undefined;
pub var Uniform2f: *const fn (GLint, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var Uniform3f: *const fn (GLint, GLfloat, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var Uniform4f: *const fn (GLint, GLfloat, GLfloat, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var Uniform1i: *const fn (GLint, GLint) callconv(.c) void = undefined;
pub var Uniform2i: *const fn (GLint, GLint, GLint) callconv(.c) void = undefined;
pub var Uniform3i: *const fn (GLint, GLint, GLint, GLint) callconv(.c) void = undefined;
pub var Uniform4i: *const fn (GLint, GLint, GLint, GLint, GLint) callconv(.c) void = undefined;
pub var Uniform1fv: *const fn (GLint, GLsizei, [*]const GLfloat) callconv(.c) void = undefined;
pub var Uniform2fv: *const fn (GLint, GLsizei, [*]const GLfloat) callconv(.c) void = undefined;
pub var Uniform3fv: *const fn (GLint, GLsizei, [*]const GLfloat) callconv(.c) void = undefined;
pub var Uniform4fv: *const fn (GLint, GLsizei, [*]const GLfloat) callconv(.c) void = undefined;
pub var Uniform1iv: *const fn (GLint, GLsizei, [*]const GLint) callconv(.c) void = undefined;
pub var Uniform2iv: *const fn (GLint, GLsizei, [*]const GLint) callconv(.c) void = undefined;
pub var Uniform3iv: *const fn (GLint, GLsizei, [*]const GLint) callconv(.c) void = undefined;
pub var Uniform4iv: *const fn (GLint, GLsizei, [*]const GLint) callconv(.c) void = undefined;
pub var UniformMatrix2fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const mat2) callconv(.c) void = undefined;
pub var UniformMatrix3fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const mat3) callconv(.c) void = undefined;
pub var UniformMatrix4fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const mat4) callconv(.c) void = undefined;

pub var ValidateProgram: *const fn (GLuint) callconv(.c) void = undefined;

//
// GLES20: 3.4 Line Segments
//

pub var LineWidth: *const fn (GLfloat) callconv(.c) void = undefined;

//
// GLES20: 3.5 Polygons
//

pub const front_face_dir_t = enum(GLenum) {
    CW = C.GL_CW,
    CCW = C.GL_CCW,
};
pub var FrontFace: *const fn (front_face_dir_t) callconv(.c) void = undefined;
pub const face_select_t = enum(GLenum) {
    FRONT = C.GL_FRONT,
    BACK = C.GL_BACK,
    FRONT_AND_BACK = C.GL_FRONT_AND_BACK,
};
pub var CullFace: *const fn (face_select_t) callconv(.c) void = undefined;
pub var PolygonOffset: *const fn (GLfloat, GLfloat) callconv(.c) void = undefined;

//
// GLES20: 3.6 Pixel Rectangles
//

pub var PixelStorei: *const fn (GLenum, GLint) callconv(.c) void = undefined;

//
// GLES20: 3.7 Texturing
//

pub const texture_full_type_t = enum(GLenum) {
    TEXTURE_2D = C.GL_TEXTURE_2D,
    TEXTURE_CUBE_MAP = C.GL_TEXTURE_CUBE_MAP,
};
pub const texture_partial_type_t = enum(GLenum) {
    TEXTURE_2D = C.GL_TEXTURE_2D,
    TEXTURE_CUBE_MAP_POSITIVE_X = C.GL_TEXTURE_CUBE_MAP_POSITIVE_X,
    TEXTURE_CUBE_MAP_NEGATIVE_X = C.GL_TEXTURE_CUBE_MAP_NEGATIVE_X,
    TEXTURE_CUBE_MAP_POSITIVE_Y = C.GL_TEXTURE_CUBE_MAP_POSITIVE_Y,
    TEXTURE_CUBE_MAP_NEGATIVE_Y = C.GL_TEXTURE_CUBE_MAP_NEGATIVE_Y,
    TEXTURE_CUBE_MAP_POSITIVE_Z = C.GL_TEXTURE_CUBE_MAP_POSITIVE_Z,
    TEXTURE_CUBE_MAP_NEGATIVE_Z = C.GL_TEXTURE_CUBE_MAP_NEGATIVE_Z,
};

pub const texture_format_t = enum(GLenum) {
    ALPHA = C.GL_ALPHA,
    RGB = C.GL_RGB,
    RGBA = C.GL_RGBA,
    LUMINANCE = C.GL_LUMINANCE,
    LUMINANCE_ALPHA = C.GL_LUMINANCE_ALPHA,
};
pub const texture_type_t = enum(GLenum) {
    UNSIGNED_BYTE = C.GL_UNSIGNED_BYTE,
    UNSIGNED_SHORT_5_6_5 = C.GL_UNSIGNED_SHORT_5_6_5,
    UNSIGNED_SHORT_4_4_4_4 = C.GL_UNSIGNED_SHORT_4_4_4_4,
    UNSIGNED_SHORT_5_5_5_1 = C.GL_UNSIGNED_SHORT_5_5_5_1,
};

pub var ActiveTexture: *const fn (GLenum) callconv(.c) void = undefined;

// actually GLint for internalformat but that's for compatibility with using literal numbers 1,2,3,4 which isn't a thing in GLES2 as far as I can tell
pub var _TexImage2D: *const fn (texture_partial_type_t, GLint, texture_format_t, GLsizei, GLsizei, GLint, texture_format_t, texture_type_t, ?*const anyopaque) callconv(.c) void = undefined;
pub inline fn TexImage2D(target: texture_partial_type_t, level: GLint, comptime internalformat: texture_format_t, width: GLsizei, height: GLsizei, comptime border: GLint, comptime format: texture_format_t, comptime type_: texture_type_t, data: ?*const anyopaque) void {
    // Compile-time checks
    if (internalformat != format) {
        @compileError("internalformat " ++ @tagName(internalformat) ++ " must match format " ++ @tagName(format));
    }
    if (!switch (format) {
        .ALPHA, .LUMINANCE, .LUMINANCE_ALPHA => type_ == .UNSIGNED_BYTE,
        .RGB => type_ == .UNSIGNED_BYTE or type_ == .UNSIGNED_SHORT_5_6_5,
        .RGBA => type_ == .UNSIGNED_BYTE or type_ == .UNSIGNED_SHORT_4_4_4_4 or type_ == .UNSIGNED_SHORT_5_5_5_1,
    }) {
        @compileError("format " ++ @tagName(format) ++ " not compatible with type " ++ @tagName(type_));
    }
    if (border != 0) {
        @compileError("border must be 0");
    }
    _TexImage2D(target, level, internalformat, width, height, border, format, type_, data);
}
pub var CopyTexImage2D: *const fn (texture_partial_type_t, GLint, GLenum, GLint, GLint, GLsizei, GLsizei, GLint) callconv(.c) void = undefined;
pub var TexSubImage2D: *const fn (texture_partial_type_t, GLint, GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, ?*const anyopaque) callconv(.c) void = undefined;
pub var CopyTexSubImage2D: *const fn (texture_partial_type_t, GLint, GLint, GLint, GLint, GLint, GLsizei, GLsizei) callconv(.c) void = undefined;

pub var CompressedTexImage2D: *const fn (texture_partial_type_t, GLint, GLenum, GLsizei, GLsizei, GLint, GLsizei, ?*const anyopaque) callconv(.c) void = undefined;
pub var CompressedTexSubImage2D: *const fn (texture_partial_type_t, GLint, GLint, GLint, GLsizei, GLsizei, GLenum, GLsizei, ?*const anyopaque) callconv(.c) void = undefined;

pub const texparameter_type_int_t = enum(GLenum) {
    TEXTURE_WRAP_S = C.GL_TEXTURE_WRAP_S,
    TEXTURE_WRAP_T = C.GL_TEXTURE_WRAP_T,
    TEXTURE_MIN_FILTER = C.GL_TEXTURE_MIN_FILTER,
    TEXTURE_MAG_FILTER = C.GL_TEXTURE_MAG_FILTER,
};
pub const texparameter_wrap_t = enum(GLint) {
    CLAMP_TO_EDGE = C.GL_CLAMP_TO_EDGE,
    REPEAT = C.GL_REPEAT,
    MIRRORED_REPEAT = C.GL_MIRRORED_REPEAT,
};
pub const texparameter_min_filter_t = enum(GLint) {
    NEAREST = C.GL_NEAREST,
    LINEAR = C.GL_LINEAR,
    NEAREST_MIPMAP_NEAREST = C.GL_NEAREST_MIPMAP_NEAREST,
    NEAREST_MIPMAP_LINEAR = C.GL_NEAREST_MIPMAP_LINEAR,
    LINEAR_MIPMAP_NEAREST = C.GL_LINEAR_MIPMAP_NEAREST,
    LINEAR_MIPMAP_LINEAR = C.GL_LINEAR_MIPMAP_LINEAR,
};
pub const texparameter_mag_filter_t = enum(GLint) {
    NEAREST = C.GL_NEAREST,
    LINEAR = C.GL_LINEAR,
};
pub fn texparameter_val_int_t(comptime t: texparameter_type_int_t) type {
    return switch (t) {
        .TEXTURE_WRAP_S, .TEXTURE_WRAP_T => texparameter_wrap_t,
        .TEXTURE_MIN_FILTER => texparameter_min_filter_t,
        .TEXTURE_MAG_FILTER => texparameter_mag_filter_t,
    };
}
// There are no float parameters in GLES2 apparently?
pub var _TexParameteri: *const fn (texture_full_type_t, texparameter_type_int_t, GLint) callconv(.c) void = undefined;
pub inline fn TexParameteri(target: texture_full_type_t, comptime pname: texparameter_type_int_t, param: texparameter_val_int_t(pname)) void {
    _TexParameteri(target, pname, @backingInt(param));
}
//pub var TexParameterf: *const fn (texture_full_type_t, GLenum, GLfloat) callconv(.c) void = undefined;
//pub var TexParameteriv: *const fn (texture_full_type_t, GLenum, [*]const GLint) callconv(.c) void = undefined;
//pub var TexParameterfv: *const fn (texture_full_type_t, GLenum, [*]const GLfloat) callconv(.c) void = undefined;

pub var GenerateMipmap: *const fn (texture_full_type_t) callconv(.c) void = undefined;

pub var BindTexture: *const fn (texture_full_type_t, GLuint) callconv(.c) void = undefined;
pub var GenTextures: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub fn GenTexture() GLuint {
    var result = [1]GLuint{0};
    GenTextures(1, &result);
    return result[0];
}
pub var DeleteTextures: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined; // TODO: Confirm that this is actually treated as const, despite not being declared as such
pub fn DeleteTexture(tex: GLuint) void {
    DeleteTextures(1, &.{tex});
}

//
// GLES20: 4.1 Per-Fragment Operations
//

pub var Scissor: *const fn (GLint, GLint, GLsizei, GLsizei) callconv(.c) void = undefined;

pub var SampleCoverage: *const fn (GLclampf, GLboolean) callconv(.c) void = undefined;

pub var StencilFunc: *const fn (GLenum, GLint, GLuint) callconv(.c) void = undefined;
pub var StencilFuncSeparate: *const fn (GLenum, GLenum, GLint, GLuint) callconv(.c) void = undefined;
pub var StencilOp: *const fn (GLenum, GLenum, GLenum) callconv(.c) void = undefined;
pub var StencilOpSeparate: *const fn (GLenum, GLenum, GLenum, GLenum) callconv(.c) void = undefined;

pub var DepthFunc: *const fn (GLenum) callconv(.c) void = undefined;

pub var BlendEquation: *const fn (GLenum) callconv(.c) void = undefined;
pub var BlendEquationSeparate: *const fn (GLenum, GLenum) callconv(.c) void = undefined;
pub var BlendFunc: *const fn (GLenum, GLenum) callconv(.c) void = undefined;
pub var BlendFuncSeparate: *const fn (GLenum, GLenum, GLenum, GLenum) callconv(.c) void = undefined;
pub var BlendColor: *const fn (GLclampf, GLclampf, GLclampf, GLclampf) callconv(.c) void = undefined;

//
// GLES20: 4.2 Whole Framebuffer Operations
//

pub var ColorMask: *const fn (GLboolean, GLboolean, GLboolean, GLboolean) callconv(.c) void = undefined;
pub var DepthMask: *const fn (GLboolean) callconv(.c) void = undefined;
pub var StencilMask: *const fn (GLuint) callconv(.c) void = undefined;
pub var StencilMaskSeparate: *const fn (GLenum, GLuint) callconv(.c) void = undefined;

// We actually need the values here...
pub const clear_mask_t = packed struct(GLbitfield) {
    _pad0: u8 = 0,
    DEPTH_BUFFER_BIT: bool = false, // 2^8
    _pad9: u1 = 0,
    STENCIL_BUFFER_BIT: bool = false, // 2^10
    _pad13: u3 = 0,
    COLOR_BUFFER_BIT: bool = false, // 2^14
    _pad15: u17 = 0,
};
pub var Clear: *const fn (clear_mask_t) callconv(.c) void = undefined;
pub var ClearColor: *const fn (GLclampf, GLclampf, GLclampf, GLclampf) callconv(.c) void = undefined;
pub var ClearDepthf: *const fn (GLclampf) callconv(.c) void = undefined;
pub var ClearStencil: *const fn (GLint) callconv(.c) void = undefined;

//
// GLES20: 4.3 Reading Pixels
//

pub var ReadPixels: *const fn (GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, ?*anyopaque) callconv(.c) void = undefined;

//
// GLES20: 4.4 Framebuffer Objects
//

pub var BindFramebuffer: *const fn (GLenum, GLuint) callconv(.c) void = undefined;
pub var GenFramebuffers: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub var DeleteFramebuffers: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined; // TODO: Confirm that this is actually treated as const, despite not being declared as such

pub var BindRenderbuffer: *const fn (GLenum, GLuint) callconv(.c) void = undefined;
pub var GenRenderbuffers: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub var DeleteRenderbuffers: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined; // TODO: Confirm that this is actually treated as const, despite not being declared as such
pub var RenderbufferStorage: *const fn (GLenum, GLenum, GLsizei, GLsizei) callconv(.c) void = undefined;
pub var FramebufferRenderbuffer: *const fn (GLenum, GLenum, GLenum, GLuint) callconv(.c) void = undefined;

pub var FramebufferTexture2D: *const fn (GLenum, GLenum, GLenum, GLuint, GLint) callconv(.c) void = undefined;

pub var CheckFramebufferStatus: *const fn (GLenum) callconv(.c) GLenum = undefined;

//
// GLES20: 5.1 Flush and Finish
//

pub var Flush: *const fn () callconv(.c) void = undefined;
pub var Finish: *const fn () callconv(.c) void = undefined;

//
// GLES20: 5.2 Hints
//

pub var Hint: *const fn (GLenum, GLenum) callconv(.c) void = undefined;

//
// GLES20: 6.1 Querying GL State
//

pub var GetBooleanv: *const fn (GLenum, [*]GLboolean) callconv(.c) void = undefined;
pub var GetIntegerv: *const fn (GLenum, [*]GLint) callconv(.c) void = undefined;
pub var GetFloatv: *const fn (GLenum, [*]GLfloat) callconv(.c) void = undefined;

pub var IsEnabled: *const fn (enable_type_t) callconv(.c) GLboolean = undefined;

pub var GetTexParameteriv: *const fn (GLenum, GLenum, [*]GLint) callconv(.c) void = undefined;
pub var GetTexParameterfv: *const fn (GLenum, GLenum, [*]GLfloat) callconv(.c) void = undefined;

pub var GetBufferParameteriv: *const fn (GLenum, GLenum, [*]GLint) callconv(.c) void = undefined;

pub var GetFramebufferAttachmentParameteriv: *const fn (GLenum, GLenum, GLenum, [*]GLint) callconv(.c) void = undefined;
pub var GetRenderbufferParameteriv: *const fn (GLenum, GLenum, [*]GLint) callconv(.c) void = undefined;

pub var IsTexture: *const fn (GLuint) callconv(.c) GLboolean = undefined;

pub var GetString: *const fn (GLenum) callconv(.c) ?[*:0]GLubyte = undefined;

pub var IsBuffer: *const fn (GLuint) callconv(.c) GLboolean = undefined;
pub var IsFramebuffer: *const fn (GLuint) callconv(.c) GLboolean = undefined;
pub var IsRenderbuffer: *const fn (GLuint) callconv(.c) GLboolean = undefined;

pub var IsShader: *const fn (GLuint) callconv(.c) GLboolean = undefined;
pub var GetShaderiv: *const fn (GLuint, GLenum, [*]GLint) callconv(.c) void = undefined;
pub var IsProgram: *const fn (GLuint) callconv(.c) GLboolean = undefined;
pub var GetProgramiv: *const fn (GLuint, GLenum, [*]GLint) callconv(.c) void = undefined;

pub var GetAttachedShaders: *const fn (GLuint, GLsizei, ?*GLsizei, [*]GLint) callconv(.c) void = undefined;
pub var GetShaderInfoLog: *const fn (GLuint, GLsizei, ?*GLsizei, [*:0]GLchar) callconv(.c) void = undefined;
pub var GetProgramInfoLog: *const fn (GLuint, GLsizei, ?*GLsizei, [*:0]GLchar) callconv(.c) void = undefined;
pub var GetShaderSource: *const fn (GLuint, GLsizei, ?*GLsizei, [*:0]GLchar) callconv(.c) void = undefined;
pub var GetShaderPrecisionFormat: *const fn (GLenum, GLenum, GLint, *GLint) callconv(.c) void = undefined;

pub var GetVertexAttribfv: *const fn (GLuint, GLenum, [*]GLfloat) callconv(.c) void = undefined;
pub var GetVertexAttribiv: *const fn (GLuint, GLenum, [*]GLint) callconv(.c) void = undefined;
pub var GetVertexAttribPointerv: *const fn (GLuint, GLenum, [*]*allowzero anyopaque) callconv(.c) void = undefined;
pub var GetUniformfv: *const fn (GLuint, GLint, [*]GLfloat) callconv(.c) void = undefined;
pub var GetUniformiv: *const fn (GLuint, GLint, [*]GLint) callconv(.c) void = undefined;

//
// KHR_debug
//

pub const GLDEBUGPROC = *const fn (GLenum, GLenum, GLuint, GLenum, GLsizei, [*c]const GLchar, ?*const anyopaque) callconv(.c) void;
pub var DebugMessageCallback: *const fn (GLDEBUGPROC, ?*const anyopaque) callconv(.c) void = undefined;
