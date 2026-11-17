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
pub var UniformMatrix2fv: *const fn (GLint, GLsizei, GLboolean, [*]const GLfloat) callconv(.c) void = undefined;
pub var UniformMatrix3fv: *const fn (GLint, GLsizei, GLboolean, [*]const GLfloat) callconv(.c) void = undefined;
pub var UniformMatrix4fv: *const fn (GLint, GLsizei, GLboolean, [*]const GLfloat) callconv(.c) void = undefined;

pub var ValidateProgram: *const fn (GLuint) callconv(.c) void = undefined;

//
// GLES20: 3.4 Line Segments
//

pub var LineWidth: *const fn (GLfloat) callconv(.c) void = undefined;

//
// GLES20: 3.5 Polygons
//

pub var FrontFace: *const fn (GLenum) callconv(.c) void = undefined;
pub var CullFace: *const fn (GLenum) callconv(.c) void = undefined;
pub var PolygonOffset: *const fn (GLfloat, GLfloat) callconv(.c) void = undefined;

//
// GLES20: 3.6 Pixel Rectangles
//

pub var PixelStorei: *const fn (GLenum, GLint) callconv(.c) void = undefined;

//
// GLES20: 3.7 Texturing
//

pub var ActiveTexture: *const fn (GLenum) callconv(.c) void = undefined;

pub var TexImage2D: *const fn (GLenum, GLint, GLint, GLsizei, GLsizei, GLint, GLenum, GLenum, ?*const anyopaque) callconv(.c) void = undefined;
pub var CopyTexImage2D: *const fn (GLenum, GLint, GLenum, GLint, GLint, GLsizei, GLsizei, GLint) callconv(.c) void = undefined;
pub var TexSubImage2D: *const fn (GLenum, GLint, GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, ?*const anyopaque) callconv(.c) void = undefined;
pub var CopyTexSubImage2D: *const fn (GLenum, GLint, GLint, GLint, GLint, GLint, GLsizei, GLsizei) callconv(.c) void = undefined;

pub var CompressedTexImage2D: *const fn (GLenum, GLint, GLenum, GLsizei, GLsizei, GLint, GLsizei, ?*const anyopaque) callconv(.c) void = undefined;
pub var CompressedTexSubImage2D: *const fn (GLenum, GLint, GLint, GLint, GLsizei, GLsizei, GLenum, GLsizei, ?*const anyopaque) callconv(.c) void = undefined;

pub var TexParameteri: *const fn (GLenum, GLenum, GLint) callconv(.c) void = undefined;
pub var TexParameterf: *const fn (GLenum, GLenum, GLfloat) callconv(.c) void = undefined;
pub var TexParameteriv: *const fn (GLenum, GLenum, [*]const GLint) callconv(.c) void = undefined;
pub var TexParameterfv: *const fn (GLenum, GLenum, [*]const GLfloat) callconv(.c) void = undefined;

pub var GenerateMipmap: *const fn (GLenum) callconv(.c) void = undefined;

pub var BindTexture: *const fn (GLenum, GLuint) callconv(.c) void = undefined;
pub var GenTextures: *const fn (GLsizei, [*]GLuint) callconv(.c) void = undefined;
pub var DeleteTextures: *const fn (GLsizei, [*]const GLuint) callconv(.c) void = undefined; // TODO: Confirm that this is actually treated as const, despite not being declared as such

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
