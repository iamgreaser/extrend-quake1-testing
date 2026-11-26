// GLES 3.0 extension loader and wrapper.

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
pub const GLint64 = C.GLint64;
pub const GLuint64 = C.GLuint64;
pub const GLsizei = C.GLsizei;

pub const GLintptr = C.GLintptr;
pub const GLsizeiptr = C.GLsizeiptr;
pub const GLsync = C.GLsync;

pub const GLfixed = C.GLfixed;

pub const GLenum = C.GLenum;
pub const GLbitfield = C.GLbitfield;

pub const GLhalf = C.GLhalf;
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
pub const ivec2 = vec(i32, 2);
pub const ivec3 = vec(i32, 3);
pub const ivec4 = vec(i32, 4);
pub const uvec2 = vec(u32, 2);
pub const uvec3 = vec(u32, 3);
pub const uvec4 = vec(u32, 4);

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
// GLES30: Somehow mentioned in 2.9 Vertex Arrays.
//

// Sort these using Unix `sort`!
pub const enable_type_t = enum(GLenum) {
    BLEND = C.GL_BLEND,
    CULL_FACE = C.GL_CULL_FACE,
    DEPTH_TEST = C.GL_DEPTH_TEST,
    DITHER = C.GL_DITHER,
    POLYGON_OFFSET_FILL = C.GL_POLYGON_OFFSET_FILL,
    PRIMITIVE_RESTART_FIXED_INDEX = C.GL_PRIMITIVE_RESTART_FIXED_INDEX,
    RASTERIZER_DISCARD = C.GL_RASTERIZER_DISCARD,
    SAMPLE_ALPHA_TO_COVERAGE = C.GL_SAMPLE_ALPHA_TO_COVERAGE,
    SAMPLE_COVERAGE = C.GL_SAMPLE_COVERAGE,
    SCISSOR_TEST = C.GL_SCISSOR_TEST,
    STENCIL_TEST = C.GL_STENCIL_TEST,
};
pub var Enable: *const fn (enable_type_t) callconv(.c) void = undefined;
pub var Disable: *const fn (enable_type_t) callconv(.c) void = undefined;

//
// GLES30: 2.5 GL Errors
//

pub var GetError: *const fn () callconv(.c) GLenum = undefined;

//
// GLES30: 2.8 Vertex Specification
//

pub var VertexAttrib1f: *const fn (GLuint, GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib2f: *const fn (GLuint, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib3f: *const fn (GLuint, GLfloat, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib4f: *const fn (GLuint, GLfloat, GLfloat, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib1fv: *const fn (GLuint, [*]const GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib2fv: *const fn (GLuint, [*]const GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib3fv: *const fn (GLuint, [*]const GLfloat) callconv(.c) void = undefined;
pub var VertexAttrib4fv: *const fn (GLuint, [*]const GLfloat) callconv(.c) void = undefined;
// GLES 3.0 suggests that only the 4-wide version actually exists. I could be wrong however...
//pub var VertexAttribI1i: *const fn (GLuint, GLint) callconv(.c) void = undefined;
//pub var VertexAttribI2i: *const fn (GLuint, GLint, GLint) callconv(.c) void = undefined;
//pub var VertexAttribI3i: *const fn (GLuint, GLint, GLint, GLint) callconv(.c) void = undefined;
pub var VertexAttribI4i: *const fn (GLuint, GLint, GLint, GLint, GLint) callconv(.c) void = undefined;
//pub var VertexAttribI1iv: *const fn (GLuint, [*]const GLint) callconv(.c) void = undefined;
//pub var VertexAttribI2iv: *const fn (GLuint, [*]const GLint) callconv(.c) void = undefined;
//pub var VertexAttribI3iv: *const fn (GLuint, [*]const GLint) callconv(.c) void = undefined;
pub var VertexAttribI4iv: *const fn (GLuint, [*]const GLint) callconv(.c) void = undefined;
//pub var VertexAttribI1ui: *const fn (GLuint, GLuint) callconv(.c) void = undefined;
//pub var VertexAttribI2ui: *const fn (GLuint, GLuint, GLuint) callconv(.c) void = undefined;
//pub var VertexAttribI3ui: *const fn (GLuint, GLuint, GLuint, GLuint) callconv(.c) void = undefined;
pub var VertexAttribI4ui: *const fn (GLuint, GLuint, GLuint, GLuint, GLuint) callconv(.c) void = undefined;
//pub var VertexAttribI1uiv: *const fn (GLuint, [*]const GLuint) callconv(.c) void = undefined;
//pub var VertexAttribI2uiv: *const fn (GLuint, [*]const GLuint) callconv(.c) void = undefined;
//pub var VertexAttribI3uiv: *const fn (GLuint, [*]const GLuint) callconv(.c) void = undefined;
pub var VertexAttribI4uiv: *const fn (GLuint, [*]const GLuint) callconv(.c) void = undefined;

//
// GLES30: 2.9 Vertex Arrays
//

pub const attribute_type_t = enum(GLenum) {
    BYTE = C.GL_BYTE,
    UNSIGNED_BYTE = C.GL_UNSIGNED_BYTE,
    SHORT = C.GL_SHORT,
    UNSIGNED_SHORT = C.GL_UNSIGNED_SHORT,
    INT = C.GL_INT,
    UNSIGNED_INT = C.GL_UNSIGNED_INT,
    FIXED = C.GL_FIXED,
    FLOAT = C.GL_FLOAT,
    HALF_FLOAT = C.GL_HALF_FLOAT,
    INT_2_10_10_10_REV = C.GL_INT_2_10_10_10_REV,
    UNSIGNED_INT_2_10_10_10_REV = C.GL_UNSIGNED_INT_2_10_10_10_REV,

    pub fn from_zig_type(comptime T: type) @This() {
        return switch (T) {
            i8 => .BYTE,
            u8 => .UNSIGNED_BYTE,
            i16 => .SHORT,
            u16 => .UNSIGNED_SHORT,
            i32 => .INT,
            u32 => .UNSIGNED_INT,
            // Not sure how to handle FIXED, and also not really interested in supporting it properly, I think this is mostly for partial compatibility with GLES1?
            // Not sure how to handle the 2:10:10:10 arrangements either. Those are new in GLES 3.0. They're also only for float inputs.
            f32 => .FLOAT,
            f16 => .HALF_FLOAT,
            else => |ct_type| @compileError("unhandled attribute type " ++ @typeName(ct_type)),
        };
    }
};

pub const attribute_type_int_t = enum(GLenum) {
    BYTE = C.GL_BYTE,
    UNSIGNED_BYTE = C.GL_UNSIGNED_BYTE,
    SHORT = C.GL_SHORT,
    UNSIGNED_SHORT = C.GL_UNSIGNED_SHORT,
    INT = C.GL_INT,
    UNSIGNED_INT = C.GL_UNSIGNED_INT,

    pub fn from_zig_type(comptime T: type) @This() {
        return switch (T) {
            i8 => .BYTE,
            u8 => .UNSIGNED_BYTE,
            i16 => .SHORT,
            u16 => .UNSIGNED_SHORT,
            i32 => .INT,
            u32 => .UNSIGNED_INT,
            else => |ct_type| @compileError("unhandled attribute type " ++ @typeName(ct_type)),
        };
    }
};
pub var VertexAttribPointer: *const fn (GLuint, GLint, attribute_type_t, GLboolean, GLsizei, *allowzero const anyopaque) callconv(.c) void = undefined;
pub var VertexAttribIPointer: *const fn (GLuint, GLint, attribute_type_int_t, GLsizei, *allowzero const anyopaque) callconv(.c) void = undefined;

pub var EnableVertexAttribArray: *const fn (GLuint) callconv(.c) void = undefined;
pub var DisableVertexAttribArray: *const fn (GLuint) callconv(.c) void = undefined;

pub var VertexAttribDivisor: *const fn (GLuint, GLuint) callconv(.c) void = undefined;

pub const primitive_type_t = enum(GLenum) {
    POINTS = C.GL_POINTS,
    LINE_STRIP = C.GL_LINE_STRIP,
    LINE_LOOP = C.GL_LINE_LOOP,
    LINES = C.GL_LINES,
    TRIANGLE_STRIP = C.GL_TRIANGLE_STRIP,
    TRIANGLE_FAN = C.GL_TRIANGLE_FAN,
    TRIANGLES = C.GL_TRIANGLES,
};
pub const simple_primitive_type_t = enum(GLenum) {
    POINTS = C.GL_POINTS,
    LINES = C.GL_LINES,
    TRIANGLES = C.GL_TRIANGLES,
};
pub var DrawArrays: *const fn (primitive_type_t, GLint, GLsizei) callconv(.c) void = undefined;
pub var DrawArraysInstanced: *const fn (primitive_type_t, GLint, GLsizei, GLsizei) callconv(.c) void = undefined;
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
pub var DrawElementsInstanced: *const fn (primitive_type_t, GLsizei, element_index_type_t, *allowzero const anyopaque, GLsizei) callconv(.c) void = undefined;
pub var DrawRangeElements: *const fn (primitive_type_t, GLuint, GLuint, GLsizei, element_index_type_t, *allowzero const anyopaque) callconv(.c) void = undefined;

//
// GLES30: 2.10 Buffer Objects
//

// Sort these using Unix `sort`!
pub const buffer_type_t = enum(GLenum) {
    ARRAY_BUFFER = C.GL_ARRAY_BUFFER,
    COPY_READ_BUFFER = C.GL_COPY_READ_BUFFER,
    COPY_WRITE_BUFFER = C.GL_COPY_WRITE_BUFFER,
    ELEMENT_ARRAY_BUFFER = C.GL_ELEMENT_ARRAY_BUFFER,
    PIXEL_PACK_BUFFER = C.GL_PIXEL_PACK_BUFFER,
    PIXEL_UNPACK_BUFFER = C.GL_PIXEL_UNPACK_BUFFER,
    TRANSFORM_FEEDBACK_BUFFER = C.GL_TRANSFORM_FEEDBACK_BUFFER,
    UNIFORM_BUFFER = C.GL_UNIFORM_BUFFER,
};
pub const buffer_type_based_t = enum(GLenum) {
    TRANSFORM_FEEDBACK_BUFFER = C.GL_TRANSFORM_FEEDBACK_BUFFER,
    UNIFORM_BUFFER = C.GL_UNIFORM_BUFFER,
};

pub var GenBuffers: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub fn GenBuffer() GLuint {
    var result = [1]GLuint{0};
    GenBuffers(1, &result);
    return result[0];
}
pub var DeleteBuffers: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub fn DeleteBuffer(buffer: GLuint) void {
    DeleteBuffers(1, &.{buffer});
}

pub var BindBuffer: *const fn (buffer_type_t, GLuint) callconv(.c) void = undefined;
pub var BindBufferRange: *const fn (buffer_type_based_t, GLuint, GLuint, GLintptr, GLsizeiptr) callconv(.c) void = undefined;
pub var BindBufferBase: *const fn (buffer_type_based_t, GLuint, GLuint) callconv(.c) void = undefined;

pub const buffer_usage_t = enum(GLenum) {
    STREAM_DRAW = C.GL_STREAM_DRAW,
    STREAM_READ = C.GL_STREAM_READ,
    STREAM_COPY = C.GL_STREAM_COPY,
    STATIC_DRAW = C.GL_STATIC_DRAW,
    STATIC_READ = C.GL_STATIC_READ,
    STATIC_COPY = C.GL_STATIC_COPY,
    DYNAMIC_DRAW = C.GL_DYNAMIC_DRAW,
    DYNAMIC_READ = C.GL_DYNAMIC_READ,
    DYNAMIC_COPY = C.GL_DYNAMIC_COPY,
};
pub var BufferData: *const fn (buffer_type_t, GLsizeiptr, ?*const anyopaque, buffer_usage_t) callconv(.c) void = undefined;
pub var BufferSubData: *const fn (buffer_type_t, GLintptr, GLsizeiptr, *const anyopaque) callconv(.c) void = undefined;

// We actually need the values here...
pub const buffer_access_mask_t = packed struct(GLbitfield) {
    MAP_READ_BIT: bool = false, // 2^0
    MAP_WRITE_BIT: bool = false, // 2^1
    MAP_INVALIDATE_RANGE_BIT: bool = false, // 2^2
    MAP_INVALIDATE_BUFFER_BIT: bool = false, // 2^3
    MAP_FLUSH_EXPLICIT_BIT: bool = false, // 2^4
    MAP_UNSYNCHRONIZED_BIT: bool = false, // 2^5
    _pad6: u26 = 0,
};
pub var MapBufferRange: *const fn (buffer_type_t, GLintptr, GLsizeiptr, buffer_access_mask_t) callconv(.c) ?*anyopaque = undefined;
pub var FlushMappedBufferRange: *const fn (buffer_type_t, GLintptr, GLsizeiptr) callconv(.c) void = undefined;
pub var UnmapBuffer: *const fn (buffer_type_t) callconv(.c) GLboolean = undefined;

pub var CopyBufferSubData: *const fn (buffer_type_t, buffer_type_t, GLintptr, GLintptr, GLsizeiptr) callconv(.c) void = undefined;

//
// GLES30: 2.11 Vertex Array Objects
//
pub var GenVertexArrays: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub fn GenVertexArray() GLuint {
    var result = [1]GLuint{0};
    GenVertexArrays(1, &result);
    return result[0];
}
pub var DeleteVertexArrays: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub fn DeleteVertexArray(buffer: GLuint) void {
    DeleteVertexArrays(1, &.{buffer});
}
pub var BindVertexArray: *const fn (GLuint) callconv(.c) void = undefined;

//
// GLES30: 2.12 Vertex Shaders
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
// not bothering with GetProgramBinary for now
// not bothering with ProgramBinary for now

pub var GetActiveAttrib: *const fn (GLuint, GLuint, GLsizei, ?*GLsizei, *GLint, *GLenum, [*:0]GLchar) callconv(.c) GLint = undefined;
pub var GetAttribLocation: *const fn (GLint, [*:0]const GLchar) callconv(.c) GLint = undefined;
pub var BindAttribLocation: *const fn (GLint, GLuint, [*:0]const GLchar) callconv(.c) void = undefined;

pub var GetUniformLocation: *const fn (GLint, [*:0]const GLchar) callconv(.c) GLint = undefined;
pub var GetUniformBlockIndex: *const fn (GLint, [*:0]const GLchar) callconv(.c) GLuint = undefined;
pub var GetActiveUniformBlockName: *const fn (GLuint, GLuint, GLsizei, ?*GLsizei, [*:0]GLchar) callconv(.c) void = undefined;
pub const active_uniform_block_field_t = enum(GLenum) {
    UNIFORM_BLOCK_BINDING = C.GL_UNIFORM_BLOCK_BINDING,
    UNIFORM_BLOCK_DATA_SIZE = C.GL_UNIFORM_BLOCK_DATA_SIZE,
    UNIFORM_BLOCK_NAME_LENGTH = C.GL_UNIFORM_BLOCK_NAME_LENGTH,
    UNIFORM_BLOCK_ACTIVE_UNIFORMS = C.GL_UNIFORM_BLOCK_ACTIVE_UNIFORMS,
    UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES = C.GL_UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES,
    UNIFORM_BLOCK_REFERENCED_BY_VERTEX_SHADER = C.GL_UNIFORM_BLOCK_REFERENCED_BY_VERTEX_SHADER,
    UNIFORM_BLOCK_REFERENCED_BY_FRAGMENT_SHADER = C.GL_UNIFORM_BLOCK_REFERENCED_BY_FRAGMENT_SHADER,
};
pub var GetUniformIndices: *const fn (GLuint, GLsizei, [*]const [*:0]const GLchar, [*]GLuint) callconv(.c) void = undefined;
pub var GetActiveUniformBlockiv: *const fn (GLuint, GLuint, active_uniform_block_field_t, [*]GLint) callconv(.c) void = undefined;
pub var GetActiveUniform: *const fn (GLuint, GLuint, GLsizei, ?*GLsizei, *GLint, *GLenum, [*:0]GLchar) callconv(.c) GLint = undefined;
pub const active_uniforms_field_t = enum(GLenum) {
    UNIFORM_TYPE = C.GL_UNIFORM_TYPE,
    UNIFORM_SIZE = C.GL_UNIFORM_SIZE,
    UNIFORM_NAME_LENGTH = C.GL_UNIFORM_NAME_LENGTH,
    UNIFORM_BLOCK_INDEX = C.GL_UNIFORM_BLOCK_INDEX,
    UNIFORM_OFFSET = C.GL_UNIFORM_OFFSET,
    UNIFORM_ARRAY_STRIDE = C.GL_UNIFORM_ARRAY_STRIDE,
    UNIFORM_MATRIX_STRIDE = C.GL_UNIFORM_MATRIX_STRIDE,
    UNIFORM_IS_ROW_MAJOR = C.GL_UNIFORM_IS_ROW_MAJOR,
};
pub var GetActiveUniformsiv: *const fn (GLuint, GLsizei, [*]const GLuint, GLenum, [*]GLint) callconv(.c) GLint = undefined;

pub var Uniform1f: *const fn (GLint, GLfloat) callconv(.c) void = undefined;
pub var Uniform2f: *const fn (GLint, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var Uniform3f: *const fn (GLint, GLfloat, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var Uniform4f: *const fn (GLint, GLfloat, GLfloat, GLfloat, GLfloat) callconv(.c) void = undefined;
pub var Uniform1i: *const fn (GLint, GLint) callconv(.c) void = undefined;
pub var Uniform2i: *const fn (GLint, GLint, GLint) callconv(.c) void = undefined;
pub var Uniform3i: *const fn (GLint, GLint, GLint, GLint) callconv(.c) void = undefined;
pub var Uniform4i: *const fn (GLint, GLint, GLint, GLint, GLint) callconv(.c) void = undefined;
pub var Uniform1ui: *const fn (GLint, GLuint) callconv(.c) void = undefined;
pub var Uniform2ui: *const fn (GLint, GLuint, GLuint) callconv(.c) void = undefined;
pub var Uniform3ui: *const fn (GLint, GLuint, GLuint, GLuint) callconv(.c) void = undefined;
pub var Uniform4ui: *const fn (GLint, GLuint, GLuint, GLuint, GLuint) callconv(.c) void = undefined;
pub var Uniform1fv: *const fn (GLint, GLsizei, [*]const GLfloat) callconv(.c) void = undefined;
pub var Uniform2fv: *const fn (GLint, GLsizei, [*]const GLfloat) callconv(.c) void = undefined;
pub var Uniform3fv: *const fn (GLint, GLsizei, [*]const GLfloat) callconv(.c) void = undefined;
pub var Uniform4fv: *const fn (GLint, GLsizei, [*]const GLfloat) callconv(.c) void = undefined;
pub var Uniform1iv: *const fn (GLint, GLsizei, [*]const GLint) callconv(.c) void = undefined;
pub var Uniform2iv: *const fn (GLint, GLsizei, [*]const GLint) callconv(.c) void = undefined;
pub var Uniform3iv: *const fn (GLint, GLsizei, [*]const GLint) callconv(.c) void = undefined;
pub var Uniform4iv: *const fn (GLint, GLsizei, [*]const GLint) callconv(.c) void = undefined;
pub var Uniform1uiv: *const fn (GLint, GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub var Uniform2uiv: *const fn (GLint, GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub var Uniform3uiv: *const fn (GLint, GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub var Uniform4uiv: *const fn (GLint, GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub var UniformMatrix2fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const mat2) callconv(.c) void = undefined;
pub var UniformMatrix3fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const mat3) callconv(.c) void = undefined;
pub var UniformMatrix4fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const mat4) callconv(.c) void = undefined;
// TODO: Non-square matrices!
pub var UniformMatrix2x3fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const f32) callconv(.c) void = undefined;
pub var UniformMatrix3x2fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const f32) callconv(.c) void = undefined;
pub var UniformMatrix2x4fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const f32) callconv(.c) void = undefined;
pub var UniformMatrix4x2fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const f32) callconv(.c) void = undefined;
pub var UniformMatrix3x4fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const f32) callconv(.c) void = undefined;
pub var UniformMatrix4x3fv: *const fn (GLint, GLsizei, GLboolean_alwaysfalse, *const f32) callconv(.c) void = undefined;

pub var UniformBlockBinding: *const fn (GLuint, GLuint, GLuint) callconv(.c) void = undefined;

pub const varyings_buffer_mode_t = enum(GLenum) {
    INTERLEAVED_ATTRIBS = C.GL_INTERLEAVED_ATTRIBS,
    SEPARATE_ATTRIBS = C.GL_SEPARATE_ATTRIBS,
};
pub var TransformFeedbackVaryings: *const fn (GLuint, GLsizei, [*]const [*:0]const u8, varyings_buffer_mode_t) callconv(.c) void = undefined;
pub var GetTransformFeedbackVarying: *const fn (GLuint, GLuint, GLsizei, ?*GLsizei, *GLsizei, *GLenum, [*:0]u8) callconv(.c) void = undefined;

pub var ValidateProgram: *const fn (GLuint) callconv(.c) void = undefined;

//
// GLES30: 2.13 Coordinate Transforms
//
pub var DepthRangef: *const fn (GLfloat, GLfloat) callconv(.c) void = undefined;
pub var Viewport: *const fn (GLint, GLint, GLsizei, GLsizei) callconv(.c) void = undefined;

//
// GLES30: 2.14 Asynchronous Queries
//
pub var GenQueries: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub fn GenQuery() GLuint {
    var result = [1]GLuint{0};
    GenQueries(1, &result);
    return result[0];
}
pub var DeleteQueries: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub fn DeleteQuery(qu: GLuint) void {
    DeleteQueries(1, &.{qu});
}

pub const query_type_t = enum(GLenum) {
    TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN = C.GL_TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN,
    ANY_SAMPLES_PASSED = C.GL_ANY_SAMPLES_PASSED,
    ANY_SAMPLES_PASSED_CONSERVATIVE = C.GL_ANY_SAMPLES_PASSED_CONSERVATIVE,
};
pub var BeginQuery: *const fn (query_type_t, GLuint) callconv(.c) void = undefined;
pub var EndQuery: *const fn (query_type_t) callconv(.c) void = undefined;

//
// GLES30: 2.15 Transform Feedback
//

pub var GenTransformFeedbacks: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub fn GenTransformFeedback() GLuint {
    var result = [1]GLuint{0};
    GenTransformFeedbacks(1, &result);
    return result[0];
}
pub var DeleteTransformFeedbacks: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub fn DeleteTransformFeedback(xfb: GLuint) void {
    DeleteTransformFeedbacks(1, &.{xfb});
}

pub const transform_feedback_type_t = enum(GLenum) {
    TRANSFORM_FEEDBACK = C.GL_TRANSFORM_FEEDBACK,
};
pub var BindTransformFeedback: *const fn (transform_feedback_type_t, GLuint) callconv(.c) void = undefined;

pub var BeginTransformFeedback: *const fn (simple_primitive_type_t) callconv(.c) void = undefined;
pub var EndTransformFeedback: *const fn () callconv(.c) void = undefined;
pub var PauseTransformFeedback: *const fn () callconv(.c) void = undefined;
pub var ResumeTransformFeedback: *const fn () callconv(.c) void = undefined;

//
// GLES30: 3.5 Line Segments
//

pub var LineWidth: *const fn (GLfloat) callconv(.c) void = undefined;

//
// GLES30: 3.6 Polygons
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
// GLES30: 3.7 Pixel Rectangles
//

pub var PixelStorei: *const fn (GLenum, GLint) callconv(.c) void = undefined;

// TODO: Update this! Printed page 111, PDF page 124, about 2.5 pages full of table.
// Also this belongs in the section about Pixel Rectangles now, lol
// ... wait, there's also some more stuff in printed page 130, PDF page 143, under 3.8 Texturing.

pub const base_internal_format_t = enum(GLenum) {
    DEPTH_COMPONENT = C.GL_DEPTH_COMPONENT,
    DEPTH_STENCIL = C.GL_DEPTH_STENCIL,
    LUMINANCE = C.GL_LUMINANCE,
    ALPHA = C.GL_ALPHA,
    LUMINANCE_ALPHA = C.GL_LUMINANCE_ALPHA,
    RED = C.GL_RED,
    RG = C.GL_RG,
    RGB = C.GL_RGB,
    RGBA = C.GL_RGBA,
};

pub const sized_internal_format_t = enum(GLenum) {
    R8 = C.GL_R8,
    R8_SNORM = C.GL_R8_SNORM,
    RG8 = C.GL_RG8,
    RG8_SNORM = C.GL_RG8_SNORM,
    RGB8 = C.GL_RGB8,
    RGB8_SNORM = C.GL_RGB8_SNORM,
    RGB565 = C.GL_RGB565,
    RGBA4 = C.GL_RGBA4,
    RGB5_A1 = C.GL_RGB5_A1,
    RGBA8 = C.GL_RGBA8,
    RGBA8_SNORM = C.GL_RGBA8_SNORM,
    RGB10_A2 = C.GL_RGB10_A2,
    RGB10_A2UI = C.GL_RGB10_A2UI,
    SRGB8 = C.GL_SRGB8,
    SRGB8_ALPHA8 = C.GL_SRGB8_ALPHA8,
    R16F = C.GL_R16F,
    RG16F = C.GL_RG16F,
    RGB16F = C.GL_RGB16F,
    RGBA16F = C.GL_RGBA16F,
    R32F = C.GL_R32F,
    RG32F = C.GL_RG32F,
    RGB32F = C.GL_RGB32F,
    RGBA32F = C.GL_RGBA32F,
    R11F_G11F_B10F = C.GL_R11F_G11F_B10F,
    RGB9_E5 = C.GL_RGB9_E5, // All hail this format.
    R8I = C.GL_R8I,
    R8UI = C.GL_R8UI,
    R16I = C.GL_R16I,
    R16UI = C.GL_R16UI,
    R32I = C.GL_R32I,
    R32UI = C.GL_R32UI,
    RG8I = C.GL_RG8I,
    RG8UI = C.GL_RG8UI,
    RG16I = C.GL_RG16I,
    RG16UI = C.GL_RG16UI,
    RG32I = C.GL_RG32I,
    RG32UI = C.GL_RG32UI,
    RGB8I = C.GL_RGB8I,
    RGB8UI = C.GL_RGB8UI,
    RGB16I = C.GL_RGB16I,
    RGB16UI = C.GL_RGB16UI,
    RGB32I = C.GL_RGB32I,
    RGB32UI = C.GL_RGB32UI,
    RGBA8I = C.GL_RGBA8I,
    RGBA8UI = C.GL_RGBA8UI,
    RGBA16I = C.GL_RGBA16I,
    RGBA16UI = C.GL_RGBA16UI,
    RGBA32I = C.GL_RGBA32I,
    RGBA32UI = C.GL_RGBA32UI,

    DEPTH_COMPONENT16 = C.GL_DEPTH_COMPONENT16,
    DEPTH_COMPONENT24 = C.GL_DEPTH_COMPONENT24,
    DEPTH_COMPONENT32F = C.GL_DEPTH_COMPONENT32F,
    DEPTH24_STENCIL8 = C.GL_DEPTH24_STENCIL8,
    DEPTH32F_STENCIL8 = C.GL_DEPTH32F_STENCIL8,

    // Not official names
    L8 = C.GL_LUMINANCE,
    A8 = C.GL_ALPHA,
    LA8 = C.GL_LUMINANCE_ALPHA,

    pub fn external_size_per_pixel(sized: sized_internal_format_t) u8 {
        return switch (sized) {
            .L8, .A8 => 1,
            .LA8 => 2,
            .R8, .R8I, .R8UI, .R8_SNORM => 1,
            .RG8, .RG8I, .RG8UI, .RG8_SNORM => 2,
            .RGB8, .RGB8I, .RGB8UI, .RGB8_SNORM, .SRGB8 => 3,
            .RGBA8, .RGBA8I, .RGBA8UI, .RGBA8_SNORM, .SRGB8_ALPHA8 => 4,
            .RGBA4, .RGB565, .RGB5_A1 => 2,
            .RGB10_A2, .RGB10_A2UI, .R11F_G11F_B10F, .RGB9_E5 => 4,

            .R16I, .R16UI, .R16F => 2,
            .RG16I, .RG16UI, .RG16F => 4,
            .RGB16I, .RGB16UI, .RGB16F => 6,
            .RGBA16I, .RGBA16UI, .RGBA16F => 8,

            .R32I, .R32UI, .R32F => 4,
            .RG32I, .RG32UI, .RG32F => 8,
            .RGB32I, .RGB32UI, .RGB32F => 12,
            .RGBA32I, .RGBA32UI, .RGBA32F => 16,

            .DEPTH_COMPONENT16 => 2,
            .DEPTH_COMPONENT24, .DEPTH_COMPONENT32F => 4,
            .DEPTH24_STENCIL8 => 4,
            .DEPTH32F_STENCIL8 => 8,
        };
    }

    pub fn is_color_renderable(sized: sized_internal_format_t) bool {
        return switch (sized) {
            .R8, .RG8, .RGB8, .RGBA8, .SRGB8_ALPHA8 => true,
            .RGB565, .RGBA4, .RGB5_A1, .RGB10_A2, .RGB10_A2UI => true,

            // For whatever reason, all but the 3-component ones are color-renderable.
            .R8I, .R8UI, .R16I, .R16UI, .R32I, .R32UI => true,
            .RG8I, .RG8UI, .RG16I, .RG16UI, .RG32I, .RG32UI => true,
            .RGBA8I, .RGBA8UI, .RGBA16I, .RGBA16UI, .RGBA32I, .RGBA32UI => true,

            else => false,
        };
    }

    pub fn is_texture_filterable(sized: sized_internal_format_t) bool {
        return switch (sized) {
            .R8, .R8_SNORM, .RG8, .RG8_SNORM, .RGB8, .RGB8_SNORM, .RGBA8, .RGBA8_SNORM => true,
            .RGB565, .RGBA4, .RGB5_A1, .RGB10_A2 => true,
            .SRGB8, .SRGB8_ALPHA8 => true,
            .R16F, .RG16F, .RGB16F, .RGBA16F => true,
            .R11F_G11F_B10F, .RGB9_E5 => true,

            else => false,
        };
    }

    pub fn can_be_mipmapped(sized: sized_internal_format_t) bool {
        return sized.is_color_renderable() and sized.is_texture_filterable();
    }
};

pub const texture_internal_format_t = enum(GLenum) {
    ALPHA = C.GL_ALPHA,
    RGB = C.GL_RGB,
    RGBA = C.GL_RGBA,
    LUMINANCE = C.GL_LUMINANCE,
    LUMINANCE_ALPHA = C.GL_LUMINANCE_ALPHA,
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
    BYTE = C.GL_BYTE,
    UNSIGNED_SHORT = C.GL_UNSIGNED_SHORT,
    SHORT = C.GL_SHORT,
    UNSIGNED_INT = C.GL_UNSIGNED_INT,
    INT = C.GL_INT,
    HALF_FLOAT = C.GL_HALF_FLOAT,
    FLOAT = C.GL_FLOAT,
    UNSIGNED_SHORT_5_6_5 = C.GL_UNSIGNED_SHORT_5_6_5,
    UNSIGNED_SHORT_4_4_4_4 = C.GL_UNSIGNED_SHORT_4_4_4_4,
    UNSIGNED_SHORT_5_5_5_1 = C.GL_UNSIGNED_SHORT_5_5_5_1,
    UNSIGNED_INT_2_10_10_10_REV = C.GL_UNSIGNED_INT_2_10_10_10_REV,
    UNSIGNED_INT_24_8 = C.GL_UNSIGNED_INT_24_8,
    UNSIGNED_INT_10F_11F_11F_REV = C.GL_UNSIGNED_INT_10F_11F_11F_REV,
    UNSIGNED_INT_5_9_9_9_REV = C.GL_UNSIGNED_INT_5_9_9_9_REV,
    FLOAT_32_UNSIGNED_INT_24_8_REV = C.GL_FLOAT_32_UNSIGNED_INT_24_8_REV,
};

//
// GLES30: 3.8 Texturing
//

pub const texture_full_type_t = enum(GLenum) {
    TEXTURE_2D = C.GL_TEXTURE_2D,
    TEXTURE_3D = C.GL_TEXTURE_3D,
    TEXTURE_2D_ARRAY = C.GL_TEXTURE_2D_ARRAY,
    TEXTURE_CUBE_MAP = C.GL_TEXTURE_CUBE_MAP,
};
pub const texture_full_type_2d_t = enum(GLenum) {
    TEXTURE_2D = C.GL_TEXTURE_2D,
    TEXTURE_CUBE_MAP = C.GL_TEXTURE_CUBE_MAP,
};
pub const texture_full_type_3d_t = enum(GLenum) {
    TEXTURE_3D = C.GL_TEXTURE_3D,
    TEXTURE_2D_ARRAY = C.GL_TEXTURE_2D_ARRAY,
};
pub const texture_partial_type_2d_t = enum(GLenum) {
    TEXTURE_2D = C.GL_TEXTURE_2D,
    TEXTURE_CUBE_MAP_POSITIVE_X = C.GL_TEXTURE_CUBE_MAP_POSITIVE_X,
    TEXTURE_CUBE_MAP_NEGATIVE_X = C.GL_TEXTURE_CUBE_MAP_NEGATIVE_X,
    TEXTURE_CUBE_MAP_POSITIVE_Y = C.GL_TEXTURE_CUBE_MAP_POSITIVE_Y,
    TEXTURE_CUBE_MAP_NEGATIVE_Y = C.GL_TEXTURE_CUBE_MAP_NEGATIVE_Y,
    TEXTURE_CUBE_MAP_POSITIVE_Z = C.GL_TEXTURE_CUBE_MAP_POSITIVE_Z,
    TEXTURE_CUBE_MAP_NEGATIVE_Z = C.GL_TEXTURE_CUBE_MAP_NEGATIVE_Z,
};
pub const texture_partial_type_3d_t = enum(GLenum) {
    TEXTURE_3D = C.GL_TEXTURE_3D,
    TEXTURE_2D_ARRAY = C.GL_TEXTURE_2D_ARRAY,
};

pub var ActiveTexture: *const fn (GLenum) callconv(.c) void = undefined;

pub var GenTextures: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub fn GenTexture() GLuint {
    var result = [1]GLuint{0};
    GenTextures(1, &result);
    return result[0];
}
pub var DeleteTextures: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub fn DeleteTexture(tex: GLuint) void {
    DeleteTextures(1, &.{tex});
}
pub var BindTexture: *const fn (texture_full_type_t, GLuint) callconv(.c) void = undefined;

pub var GenSamplers: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub fn GenSampler() GLuint {
    var result = [1]GLuint{0};
    GenSamplers(1, &result);
    return result[0];
}
pub var DeleteSamplers: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub fn DeleteSampler(smp: GLuint) void {
    DeleteSamplers(1, &.{smp});
}
pub var BindSampler: *const fn (GLuint, GLuint) callconv(.c) void = undefined;

pub const samplerparameter_type_int_t = enum(GLenum) {
    TEXTURE_WRAP_S = C.GL_TEXTURE_WRAP_S,
    TEXTURE_WRAP_T = C.GL_TEXTURE_WRAP_T,
    TEXTURE_WRAP_R = C.GL_TEXTURE_WRAP_R,
    TEXTURE_MIN_FILTER = C.GL_TEXTURE_MIN_FILTER,
    TEXTURE_MAG_FILTER = C.GL_TEXTURE_MAG_FILTER,
    TEXTURE_COMPARE_MODE = C.GL_TEXTURE_COMPARE_MODE,
    TEXTURE_COMPARE_FUNC = C.GL_TEXTURE_COMPARE_FUNC,
};
pub const samplerparameter_type_float_t = enum(GLenum) {
    TEXTURE_MIN_LOD = C.GL_TEXTURE_MIN_LOD,
    TEXTURE_MAX_LOD = C.GL_TEXTURE_MAX_LOD,
};
pub var SamplerParameteri: *const fn (GLuint, samplerparameter_type_int_t, GLint) callconv(.c) void = undefined;
pub var SamplerParameterf: *const fn (GLuint, samplerparameter_type_float_t, GLfloat) callconv(.c) void = undefined;
pub var SamplerParameteriv: *const fn (GLuint, GLenum, [*]const GLint) callconv(.c) void = undefined;
pub var SamplerParameterfv: *const fn (GLuint, GLenum, [*]const GLfloat) callconv(.c) void = undefined;

// actually GLint for internalformat but that's for compatibility with using literal numbers 1,2,3,4 which isn't a thing in GLES2 as far as I can tell
// TODO: Rework this so it can be checked at compile-time for the GLES 3.0 rules!
pub var TexImage3D: *const fn (texture_partial_type_3d_t, GLint, texture_internal_format_t, GLsizei, GLsizei, GLsizei, GLint, texture_format_t, texture_type_t, ?*const anyopaque) callconv(.c) void = undefined;
pub var TexImage2D: *const fn (texture_partial_type_2d_t, GLint, texture_internal_format_t, GLsizei, GLsizei, GLint, texture_format_t, texture_type_t, ?*const anyopaque) callconv(.c) void = undefined;

pub var TexStorage3D: *const fn (texture_full_type_3d_t, GLsizei, sized_internal_format_t, GLsizei, GLsizei, GLsizei) callconv(.c) void = undefined;
pub var TexStorage2D: *const fn (texture_full_type_2d_t, GLsizei, sized_internal_format_t, GLsizei, GLsizei) callconv(.c) void = undefined;

pub var CopyTexImage2D: *const fn (texture_partial_type_2d_t, GLint, GLenum, GLint, GLint, GLsizei, GLsizei, GLint) callconv(.c) void = undefined;

pub var TexSubImage3D: *const fn (texture_partial_type_3d_t, GLint, GLint, GLint, GLint, GLsizei, GLsizei, GLsizei, base_internal_format_t, texture_type_t, ?*const anyopaque) callconv(.c) void = undefined;
pub var TexSubImage2D: *const fn (texture_partial_type_2d_t, GLint, GLint, GLint, GLsizei, GLsizei, base_internal_format_t, texture_type_t, ?*const anyopaque) callconv(.c) void = undefined;
pub var CopyTexSubImage3D: *const fn (texture_partial_type_3d_t, GLint, GLint, GLint, GLint, GLint, GLint, GLsizei, GLsizei) callconv(.c) void = undefined;
pub var CopyTexSubImage2D: *const fn (texture_partial_type_2d_t, GLint, GLint, GLint, GLint, GLint, GLsizei, GLsizei) callconv(.c) void = undefined;

pub var CompressedTexImage3D: *const fn (texture_partial_type_3d_t, GLint, GLenum, GLsizei, GLsizei, GLsizei, GLint, GLsizei, ?*const anyopaque) callconv(.c) void = undefined;
pub var CompressedTexImage2D: *const fn (texture_partial_type_2d_t, GLint, GLenum, GLsizei, GLsizei, GLint, GLsizei, ?*const anyopaque) callconv(.c) void = undefined;
pub var CompressedTexSubImage3D: *const fn (texture_partial_type_3d_t, GLint, GLint, GLint, GLint, GLsizei, GLsizei, GLsizei, GLenum, GLsizei, ?*const anyopaque) callconv(.c) void = undefined;
pub var CompressedTexSubImage2D: *const fn (texture_partial_type_2d_t, GLint, GLint, GLint, GLsizei, GLsizei, GLenum, GLsizei, ?*const anyopaque) callconv(.c) void = undefined;

pub const texparameter_type_int_t = enum(GLenum) {
    TEXTURE_BASE_LEVEL = C.GL_TEXTURE_BASE_LEVEL,
    TEXTURE_COMPARE_MODE = C.GL_TEXTURE_COMPARE_MODE,
    TEXTURE_COMPARE_FUNC = C.GL_TEXTURE_COMPARE_FUNC,
    TEXTURE_MAG_FILTER = C.GL_TEXTURE_MAG_FILTER,
    TEXTURE_MAX_LEVEL = C.GL_TEXTURE_MAX_LEVEL,
    TEXTURE_MIN_FILTER = C.GL_TEXTURE_MIN_FILTER,
    TEXTURE_SWIZZLE_R = C.GL_TEXTURE_SWIZZLE_R,
    TEXTURE_SWIZZLE_G = C.GL_TEXTURE_SWIZZLE_G,
    TEXTURE_SWIZZLE_B = C.GL_TEXTURE_SWIZZLE_B,
    TEXTURE_SWIZZLE_A = C.GL_TEXTURE_SWIZZLE_A,
    TEXTURE_WRAP_S = C.GL_TEXTURE_WRAP_S,
    TEXTURE_WRAP_T = C.GL_TEXTURE_WRAP_T,
    TEXTURE_WRAP_R = C.GL_TEXTURE_WRAP_R,
};
pub const texparameter_type_float_t = enum(GLenum) {
    TEXTURE_MAX_LOD = C.GL_TEXTURE_MAX_LOD,
    TEXTURE_MIN_LOD = C.GL_TEXTURE_MIN_LOD,
};
pub const texparameter_compare_mode_t = enum(GLint) {
    NONE = C.GL_NONE,
    COMPARE_REF_TO_TEXTURE = C.GL_COMPARE_REF_TO_TEXTURE,
};
pub const texparameter_compare_func_t = enum(GLint) {
    LEQUAL = C.GL_LEQUAL,
    GEQUAL = C.GL_GEQUAL,
    LESS = C.GL_LESS,
    GREATER = C.GL_GREATER,
    EQUAL = C.GL_EQUAL,
    NOTEQUAL = C.GL_NOTEQUAL,
    ALWAYS = C.GL_ALWAYS,
    NEVER = C.GL_NEVER,
};
pub const texparameter_mag_filter_t = enum(GLint) {
    NEAREST = C.GL_NEAREST,
    LINEAR = C.GL_LINEAR,
};
pub const texparameter_min_filter_t = enum(GLint) {
    NEAREST = C.GL_NEAREST,
    LINEAR = C.GL_LINEAR,
    NEAREST_MIPMAP_NEAREST = C.GL_NEAREST_MIPMAP_NEAREST,
    NEAREST_MIPMAP_LINEAR = C.GL_NEAREST_MIPMAP_LINEAR,
    LINEAR_MIPMAP_NEAREST = C.GL_LINEAR_MIPMAP_NEAREST,
    LINEAR_MIPMAP_LINEAR = C.GL_LINEAR_MIPMAP_LINEAR,
};
pub const texparameter_swizzle_t = enum(GLint) {
    RED = C.GL_RED,
    GREEN = C.GL_GREEN,
    BLUE = C.GL_BLUE,
    ALPHA = C.GL_ALPHA,
    ZERO = C.GL_ZERO,
    ONE = C.GL_ONE,
};
pub const texparameter_wrap_t = enum(GLint) {
    CLAMP_TO_EDGE = C.GL_CLAMP_TO_EDGE,
    REPEAT = C.GL_REPEAT,
    MIRRORED_REPEAT = C.GL_MIRRORED_REPEAT,
};
pub fn texparameter_val_int_t(comptime t: texparameter_type_int_t) type {
    return switch (t) {
        .TEXTURE_BASE_LEVEL => GLint,
        .TEXTURE_COMPARE_MODE => texparameter_compare_mode_t,
        .TEXTURE_COMPARE_FUNC => texparameter_compare_func_t,
        .TEXTURE_MAG_FILTER => texparameter_mag_filter_t,
        .TEXTURE_MAX_LEVEL => GLint,
        .TEXTURE_MIN_FILTER => texparameter_min_filter_t,
        .TEXTURE_SWIZZLE_R, .TEXTURE_SWIZZLE_G, .TEXTURE_SWIZZLE_B, .TEXTURE_SWIZZLE_A => texparameter_swizzle_t,
        .TEXTURE_WRAP_S, .TEXTURE_WRAP_T, .TEXTURE_WRAP_R => texparameter_wrap_t,
    };
}
pub var _TexParameteri: *const fn (texture_full_type_t, texparameter_type_int_t, GLint) callconv(.c) void = undefined;
pub inline fn TexParameteri(target: texture_full_type_t, comptime pname: texparameter_type_int_t, param: texparameter_val_int_t(pname)) void {
    _TexParameteri(target, pname, if (@TypeOf(param) == GLint) param else @backingInt(param));
}
pub var TexParameterf: *const fn (texture_full_type_t, texparameter_type_float_t, GLfloat) callconv(.c) void = undefined;
//pub var TexParameteriv: *const fn (texture_full_type_t, texparameter_type_int_t, [*]const GLint) callconv(.c) void = undefined;
//pub var TexParameterfv: *const fn (texture_full_type_t, texparameter_type_float_t, [*]const GLfloat) callconv(.c) void = undefined;

pub var GenerateMipmap: *const fn (texture_full_type_t) callconv(.c) void = undefined;

//
// GLES30: 3.9 Fragment Shaders
//

pub var GetFragDataLocation: *const fn (GLuint, [*:0]const u8) callconv(.c) void = undefined;

//
// GLES30: 4.1 Per-Fragment Operations
//

pub var Scissor: *const fn (GLint, GLint, GLsizei, GLsizei) callconv(.c) void = undefined;

pub var SampleCoverage: *const fn (GLclampf, GLboolean) callconv(.c) void = undefined;

pub var StencilFunc: *const fn (GLenum, GLint, GLuint) callconv(.c) void = undefined;
pub var StencilFuncSeparate: *const fn (GLenum, GLenum, GLint, GLuint) callconv(.c) void = undefined;
pub var StencilOp: *const fn (GLenum, GLenum, GLenum) callconv(.c) void = undefined;
pub var StencilOpSeparate: *const fn (GLenum, GLenum, GLenum, GLenum) callconv(.c) void = undefined;

pub const depth_func_t = enum(GLenum) {
    LEQUAL = C.GL_LEQUAL,
    GEQUAL = C.GL_GEQUAL,
    LESS = C.GL_LESS,
    GREATER = C.GL_GREATER,
    EQUAL = C.GL_EQUAL,
    NOTEQUAL = C.GL_NOTEQUAL,
    ALWAYS = C.GL_ALWAYS,
    NEVER = C.GL_NEVER,
};
pub var DepthFunc: *const fn (depth_func_t) callconv(.c) void = undefined;

pub const blend_equation_t = enum(GLenum) {
    FUNC_ADD = C.GL_FUNC_ADD,
    FUNC_SUBTRACT = C.GL_FUNC_SUBTRACT,
    FUNC_REVERSE_SUBTRACT = C.GL_FUNC_REVERSE_SUBTRACT,
    MIN = C.GL_MIN,
    MAX = C.GL_MAX,
};
pub const blend_func_t = enum(GLenum) {
    ZERO = C.GL_ZERO,
    ONE = C.GL_ONE,
    SRC_COLOR = C.GL_SRC_COLOR,
    ONE_MINUS_SRC_COLOR = C.GL_ONE_MINUS_SRC_COLOR,
    DST_COLOR = C.GL_DST_COLOR,
    ONE_MINUS_DST_COLOR = C.GL_ONE_MINUS_DST_COLOR,
    SRC_ALPHA = C.GL_SRC_ALPHA,
    ONE_MINUS_SRC_ALPHA = C.GL_ONE_MINUS_SRC_ALPHA,
    DST_ALPHA = C.GL_DST_ALPHA,
    ONE_MINUS_DST_ALPHA = C.GL_ONE_MINUS_DST_ALPHA,
    CONSTANT_COLOR = C.GL_CONSTANT_COLOR,
    ONE_MINUS_CONSTANT_COLOR = C.GL_ONE_MINUS_CONSTANT_COLOR,
    CONSTANT_ALPHA = C.GL_CONSTANT_ALPHA,
    ONE_MINUS_CONSTANT_ALPHA = C.GL_ONE_MINUS_CONSTANT_ALPHA,
    SRC_ALPHA_SATURATE = C.GL_SRC_ALPHA_SATURATE,
};
pub var BlendEquation: *const fn (blend_equation_t) callconv(.c) void = undefined;
pub var BlendEquationSeparate: *const fn (blend_equation_t, blend_equation_t) callconv(.c) void = undefined;
pub var BlendFunc: *const fn (blend_func_t, blend_func_t) callconv(.c) void = undefined;
pub var BlendFuncSeparate: *const fn (blend_func_t, blend_func_t, blend_func_t, blend_func_t) callconv(.c) void = undefined;
pub var BlendColor: *const fn (GLclampf, GLclampf, GLclampf, GLclampf) callconv(.c) void = undefined;

//
// GLES30: 4.2 Whole Framebuffer Operations
//

pub var DrawBuffers: *const fn (GLsizei, [*]const GLenum) callconv(.c) void = undefined;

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
// drawbuffer (second arg) must be zero?
pub const clear_buffer_fi_t = enum(GLenum) {
    DEPTH_STENCIL = C.GL_DEPTH_STENCIL,
};
pub var ClearBufferfv: *const fn (GLenum, GLint, [*]const GLfloat) callconv(.c) void = undefined;
pub var ClearBufferiv: *const fn (GLenum, GLint, [*]const GLint) callconv(.c) void = undefined;
pub var ClearBufferuiv: *const fn (GLenum, GLint, [*]const GLuint) callconv(.c) void = undefined;
pub var ClearBufferfi: *const fn (clear_buffer_fi_t, GLint, GLfloat, GLint) callconv(.c) void = undefined;

//
// GLES30: 4.3 Reading and Copying Pixels
//

pub var ReadBuffer: *const fn (GLenum) callconv(.c) void = undefined;

pub var ReadPixels: *const fn (GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, ?*anyopaque) callconv(.c) void = undefined;

pub var BlitFramebuffer: *const fn (GLint, GLint, GLint, GLint, GLint, GLint, GLint, GLint, clear_mask_t, texparameter_mag_filter_t) callconv(.c) void = undefined;

//
// GLES30: 4.4 Framebuffer Objects
//

pub const framebuffer_target_t = enum(GLenum) {
    DRAW_FRAMEBUFFER = C.GL_DRAW_FRAMEBUFFER,
    READ_FRAMEBUFFER = C.GL_READ_FRAMEBUFFER,
    FRAMEBUFFER = C.GL_FRAMEBUFFER, // either both, or DRAW_FRAMEBUFFER if that makes no sense
};
pub var GenFramebuffers: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub var DeleteFramebuffers: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub var BindFramebuffer: *const fn (framebuffer_target_t, GLuint) callconv(.c) void = undefined;

pub const renderbuffer_target_t = enum(GLenum) {
    RENDERBUFFER = C.GL_RENDERBUFFER,
};
pub var GenRenderbuffers: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub var DeleteRenderbuffers: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined;
pub var BindRenderbuffer: *const fn (renderbuffer_target_t, GLuint) callconv(.c) void = undefined;

pub var RenderbufferStorageMultisample: *const fn (renderbuffer_target_t, GLsizei, GLenum, GLsizei, GLsizei) callconv(.c) void = undefined;
pub var RenderbufferStorage: *const fn (renderbuffer_target_t, GLenum, GLsizei, GLsizei) callconv(.c) void = undefined;
pub var FramebufferRenderbuffer: *const fn (framebuffer_target_t, GLenum, renderbuffer_target_t, GLuint) callconv(.c) void = undefined;

pub var FramebufferTexture2D: *const fn (framebuffer_target_t, GLenum, texture_partial_type_2d_t, GLuint, GLint) callconv(.c) void = undefined;
pub var FramebufferTextureLayer: *const fn (framebuffer_target_t, GLenum, GLuint, GLint, GLint) callconv(.c) void = undefined;

pub var CheckFramebufferStatus: *const fn (GLenum) callconv(.c) GLenum = undefined;

//
// GLES30: 4.5 Invalidating Framebuffer Contents
//

pub var InvalidateSubFramebuffer: *const fn (GLenum, GLsizei, [*]const GLenum, GLint, GLint, GLsizei, GLsizei) callconv(.c) GLenum = undefined;
pub var InvalidateFramebuffer: *const fn (GLenum, GLsizei, [*]const GLenum) callconv(.c) GLenum = undefined;

//
// GLES30: 5.1 Flush and Finish
//

pub var Flush: *const fn () callconv(.c) void = undefined;
pub var Finish: *const fn () callconv(.c) void = undefined;

//
// GLES30: 5.2 Sync Objects and Fences
//

// flags (the GLbitfield arg) must be 0
pub const fence_sync_type_t = enum(GLenum) {
    SYNC_GPU_COMMANDS_COMPLETE = C.GL_SYNC_GPU_COMMANDS_COMPLETE,
};
pub var FenceSync: *const fn (fence_sync_type_t, GLbitfield) callconv(.c) GLsync = undefined;
pub var DeleteSync: *const fn (GLsync) callconv(.c) void = undefined;

pub var ClientWaitSync: *const fn (GLsync, GLbitfield, GLuint64) callconv(.c) GLenum = undefined;
pub var WaitSync: *const fn (GLsync, GLbitfield, GLuint64) callconv(.c) void = undefined;

//
// GLES30: 5.3 Hints
//

pub var Hint: *const fn (GLenum, GLenum) callconv(.c) void = undefined;

//
// GLES30: 6.1 Querying GL State
//

pub var GetBooleanv: *const fn (GLenum, [*]GLboolean) callconv(.c) void = undefined;
pub var GetIntegerv: *const fn (GLenum, [*]GLint) callconv(.c) void = undefined;
pub var GetInteger64v: *const fn (GLenum, [*]GLint64) callconv(.c) void = undefined;
pub var GetFloatv: *const fn (GLenum, [*]GLfloat) callconv(.c) void = undefined;

pub var GetIntegeri_v: *const fn (GLenum, GLuint, [*]GLint) callconv(.c) void = undefined;
pub var GetInteger64i_v: *const fn (GLenum, GLuint, [*]GLint64) callconv(.c) void = undefined;

pub var IsEnabled: *const fn (enable_type_t) callconv(.c) GLboolean = undefined;

pub var GetTexParameteriv: *const fn (GLenum, GLenum, [*]GLint) callconv(.c) void = undefined;
pub var GetTexParameterfv: *const fn (GLenum, GLenum, [*]GLfloat) callconv(.c) void = undefined;
pub var IsTexture: *const fn (GLuint) callconv(.c) GLboolean = undefined;

pub var IsSampler: *const fn (GLuint) callconv(.c) GLboolean = undefined;
pub var GetSamplerParameteriv: *const fn (GLuint, GLenum, [*]GLint) callconv(.c) void = undefined;
pub var GetSamplerParameterfv: *const fn (GLuint, GLenum, [*]GLfloat) callconv(.c) void = undefined;

pub var GetString: *const fn (GLenum) callconv(.c) ?[*:0]GLubyte = undefined;
pub var GetStringi: *const fn (GLenum, GLuint) callconv(.c) ?[*:0]GLubyte = undefined;

pub const query_get_pname_iv_t = enum(GLenum) {
    CURRENT_QUERY = C.GL_CURRENT_QUERY,
};
pub const query_get_pname_object_iv_t = enum(GLenum) {
    QUERY_RESULT = C.GL_QUERY_RESULT,
    QUERY_RESULT_AVAILABLE = C.GL_QUERY_RESULT_AVAILABLE,
};
pub var IsQuery: *const fn (GLuint) callconv(.c) GLboolean = undefined;
pub var GetQueryiv: *const fn (query_type_t, query_get_pname_iv_t, [*]GLint) callconv(.c) void = undefined;
pub var GetQueryObjectuiv: *const fn (GLuint, query_get_pname_object_iv_t, [*]GLuint) callconv(.c) void = undefined;

pub var GetSynciv: *const fn (GLsync, GLenum, GLsizei, ?*GLsizei, [*]GLint) callconv(.c) void = undefined;
pub var IsSync: *const fn (GLsync) callconv(.c) GLboolean = undefined;

pub var IsBuffer: *const fn (GLuint) callconv(.c) GLboolean = undefined;
pub var GetBufferParameteriv: *const fn (buffer_type_t, GLenum, [*]GLint) callconv(.c) void = undefined;
pub var GetBufferParameteri64v: *const fn (buffer_type_t, GLenum, [*]GLint64) callconv(.c) void = undefined;
pub var GetBufferPointerv: *const fn (buffer_type_t, GLenum, [*]*allowzero anyopaque) callconv(.c) void = undefined;

pub var IsVertexArray: *const fn (GLuint) callconv(.c) GLboolean = undefined;

pub var IsTransformFeedback: *const fn (GLuint) callconv(.c) GLboolean = undefined;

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
pub var GetVertexAttribIiv: *const fn (GLuint, GLenum, [*]GLint) callconv(.c) void = undefined;
pub var GetVertexAttribIuiv: *const fn (GLuint, GLenum, [*]GLuint) callconv(.c) void = undefined;
pub var GetVertexAttribPointerv: *const fn (GLuint, GLenum, [*]*allowzero anyopaque) callconv(.c) void = undefined;
pub var GetUniformfv: *const fn (GLuint, GLint, [*]GLfloat) callconv(.c) void = undefined;
pub var GetUniformiv: *const fn (GLuint, GLint, [*]GLint) callconv(.c) void = undefined;
pub var GetUniformuiv: *const fn (GLuint, GLint, [*]GLuint) callconv(.c) void = undefined;

pub var IsFramebuffer: *const fn (GLuint) callconv(.c) GLboolean = undefined;
pub var GetFramebufferAttachmentParameteriv: *const fn (GLenum, GLenum, GLenum, [*]GLint) callconv(.c) void = undefined;
pub var IsRenderbuffer: *const fn (GLuint) callconv(.c) GLboolean = undefined;
pub var GetRenderbufferParameteriv: *const fn (GLenum, GLenum, [*]GLint) callconv(.c) void = undefined;

pub var GetInternalformativ: *const fn (GLenum, GLenum, GLenum, GLsizei, [*]GLint) callconv(.c) GLboolean = undefined;

//
// KHR_debug
//

pub const GLDEBUGPROC = *const fn (GLenum, GLenum, GLuint, GLenum, GLsizei, [*c]const GLchar, ?*const anyopaque) callconv(.c) void;
pub var DebugMessageCallback: *const fn (GLDEBUGPROC, ?*const anyopaque) callconv(.c) void = undefined;
