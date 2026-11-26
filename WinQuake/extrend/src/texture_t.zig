const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.texture_t);

const helpers = @import("helpers.zig");
const GL = @import("GL.zig");

const C = @import("C");

const xtr_context_t = @import("xtr_context_t.zig");

const texture_t = @This();

// Enable this if you want to test if the locally-stored textures are correct.
// ... ironically, enabling this gives faster results if the packet size is small, as this currently doesn't batch uploads
const DEBUG_FULL_IMAGE_UPLOAD: bool = true;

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

gl_object: GL.GLuint = 0,
data_type: texture_data_type_t = .RGBA8,
interpolation: texture_interpolation_t = .nearest,
x_len: u16 = 0,
y_len: u16 = 0,
data: ?[]u8 = null,

gl_data_type: GL.sized_internal_format_t = .R8,
gl_unsized_format: GL.base_internal_format_t = .RED,
gl_unsized_type: GL.texture_type_t = .UNSIGNED_BYTE,
gl_mag_filter: GL.texparameter_mag_filter_t = .NEAREST,

mip_levels: u16 = 1,
pending_mip_recalc: bool = false,

gl_buffer: GL.GLuint = 0,
mapped_buffer: ?[]u8 = null,

pub fn deallocate_and_reset(texture: *texture_t, allocator: std.mem.Allocator) void {
    if (texture.mapped_buffer != null) {
        GL.BindBuffer(.PIXEL_UNPACK_BUFFER, texture.gl_buffer);
        // TODO: Fix GL_INVALID_OPERATION
        var is_mapped: GL.GLint = 0;
        GL.GetBufferParameteriv(.PIXEL_UNPACK_BUFFER, C.GL_BUFFER_MAPPED, @ptrCast(&is_mapped));
        if (is_mapped != 0) {
            _ = GL.UnmapBuffer(.PIXEL_UNPACK_BUFFER);
        } else {
            log.err("TODO FIX THIS STUPID BUG WHERE THE BUFFER AUTOMATICALLY UNMAPS - texture buffer {d}", .{texture.gl_buffer});
        }
        GL.BindBuffer(.PIXEL_UNPACK_BUFFER, 0);
    }
    if (texture.gl_buffer != 0) {
        GL.DeleteBuffer(texture.gl_buffer);
    }
    if (texture.gl_object != 0) {
        GL.DeleteBuffer(texture.gl_object);
    }
    if (texture.data) |data| {
        allocator.free(data);
    }
    texture.* = .{};
}

pub fn dump_state(texture: *texture_t, texture_idx: u16, proto_writer: *std.Io.Writer) !void {
    try xtr_context_t.write_msg(proto_writer, .{ .texture_control_texture_allocate_2d = .{
        .texture_idx = @intCast(texture_idx),
        .data_type = texture.data_type,
        .interpolation = texture.interpolation,
        .x_len = texture.x_len,
        .y_len = texture.y_len,
    } });

    if (texture.data) |data| {
        const pixel_size: usize = texture.gl_data_type.external_size_per_pixel();
        const max_slice_len: usize = @divFloor(xtr_context_t.MAX_PACKET_SIZE - 2 - (2 + 2 + 2 + 2 + 2), pixel_size);
        const span_size = pixel_size * @as(usize, texture.x_len);
        var offset: usize = 0;
        var y: usize = 0;
        while (y < texture.y_len) {
            const slice_len = span_size;
            const lines: usize = @min(@max(1, @divFloor(max_slice_len, slice_len)), texture.y_len - y);
            const slice = data[offset..][0 .. slice_len * lines];
            if (lines == 1) {
                // 1-line, possibly sliced
                var line_offs: usize = 0;
                while (line_offs < texture.x_len) {
                    const line_remainder = @min(texture.x_len - line_offs, max_slice_len);
                    try xtr_context_t.write_msg(proto_writer, .{ .texture_control_texture_load_2d = .{
                        .texture_idx = @intCast(texture_idx),
                        .x_offset = @intCast(line_offs),
                        .y_offset = @intCast(y),
                        .x_len = @intCast(line_remainder),
                        .y_len = 1,
                        .data = slice[line_offs * pixel_size ..][0 .. line_remainder * pixel_size],
                    } });
                    line_offs += line_remainder;
                }
            } else {
                // Multi-line
                try xtr_context_t.write_msg(proto_writer, .{ .texture_control_texture_load_2d = .{
                    .texture_idx = @intCast(texture_idx),
                    .x_offset = 0,
                    .y_offset = @intCast(y),
                    .x_len = @intCast(texture.x_len),
                    .y_len = @intCast(lines),
                    .data = slice,
                } });
            }
            offset += slice_len * lines;
            y += lines;
        }
    }
}

pub fn update_mipmap_levels(texture: *texture_t) !void {
    if (texture.pending_mip_recalc) {
        GL.BindTexture(.TEXTURE_2D, texture.gl_object);
        // TEST: Full image upload, less painfully slow edition
        if (DEBUG_FULL_IMAGE_UPLOAD) {
            if (false) {
                GL.TexSubImage2D(.TEXTURE_2D, 0, 0, 0, texture.x_len, texture.y_len, texture.gl_unsized_format, texture.gl_unsized_type, texture.data.?.ptr);
            } else {
                GL.BindBuffer(.PIXEL_UNPACK_BUFFER, texture.gl_buffer);
                if (texture.mapped_buffer) |mapped_buffer| {
                    GL.FlushMappedBufferRange(.PIXEL_UNPACK_BUFFER, 0, @intCast(mapped_buffer.len));
                    // For some reason, you have to unmap this buffer in order to call TexSubImage2D.
                    texture.mapped_buffer = null;
                    _ = GL.UnmapBuffer(.PIXEL_UNPACK_BUFFER);
                }
                GL.TexSubImage2D(.TEXTURE_2D, 0, 0, 0, texture.x_len, texture.y_len, texture.gl_unsized_format, texture.gl_unsized_type, @ptrFromInt(0));

                // ... and now we have to remap it again!
                {
                    const ptr: [*]u8 = @ptrCast(try helpers.ensure_nonnull(log, GL.MapBufferRange(
                        .PIXEL_UNPACK_BUFFER,
                        0,
                        @intCast(texture.data.?.len),
                        .{
                            .MAP_WRITE_BIT = true,
                            .MAP_FLUSH_EXPLICIT_BIT = true,
                        },
                    ), error.FailedMapping, "could not map buffer", .{}));
                    texture.mapped_buffer = ptr[0..texture.data.?.len];
                }
                GL.BindBuffer(.PIXEL_UNPACK_BUFFER, 0);
            }
        }
        if (texture.mip_levels > 1) {
            GL.GenerateMipmap(.TEXTURE_2D);
        }
        GL.BindTexture(.TEXTURE_2D, 0);
        texture.pending_mip_recalc = false;
    }
}

pub const submsg_texture_control_texture_deallocate_t = struct {
    texture_idx: u16,

    pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
        _ = io;

        if (try context.texture_map.mutable_ptr(msg.texture_idx)) |texture| {
            texture.deallocate_and_reset(allocator);
            context.texture_map.deallocate_idx(msg.texture_idx);
        }
    }
};

pub const submsg_texture_control_texture_allocate_2d_t = struct {
    texture_idx: u16,
    data_type: texture_data_type_t,
    interpolation: texture_interpolation_t,
    x_len: u16,
    y_len: u16,

    pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
        _ = .{ allocator, io };

        if (try context.texture_map.ensure_mutable_ptr(msg.texture_idx)) |texture| {
            if (texture.gl_object != 0) {
                // Delete it first, glTexStorage*() has already made the image specs immutable
                GL.DeleteTexture(texture.gl_object);
                texture.* = .{};
            }
            if (texture.gl_object == 0) {
                texture.gl_object = (try helpers.ensure_nonzero(log, GL.GenTexture(), error.Failed, "could not create texture object", .{}));
            }
            // Create PBO
            if (texture.gl_buffer == 0) {
                texture.gl_buffer = (try helpers.ensure_nonzero(log, GL.GenBuffer(), error.Failed, "could not create texture PBO", .{}));
                log.debug("texture buffer {d}", .{texture.gl_buffer});
            }
            texture.data_type = msg.data_type;
            texture.interpolation = msg.interpolation;
            texture.gl_data_type, texture.gl_unsized_format, texture.gl_unsized_type = switch (msg.data_type) {
                .RGBA8 => .{ .RGBA8, .RGBA, .UNSIGNED_BYTE },
                .RGB32F => .{ .RGB32F, .RGB, .FLOAT },
                .RGBA32F => .{ .RGBA32F, .RGBA, .FLOAT },
                else => |v| {
                    log.err("unhandled texture type {X:0>2} ({})", .{ @backingInt(v), v });
                    return error.ProtocolViolation;
                },
            };
            texture.gl_mag_filter = switch (msg.interpolation) {
                .nearest => .NEAREST,
                .linear => .LINEAR,
                else => |v| {
                    log.err("unhandled interpolation type {X:0>2} ({})", .{ @backingInt(v), v });
                    return error.ProtocolViolation;
                },
            };
            texture.x_len = msg.x_len;
            texture.y_len = msg.y_len;
            texture.mip_levels = 1;
            // Ensure valid before attempting to mipmap
            // Must be color-renderable and texture-filterable
            if (texture.gl_data_type.can_be_mipmapped()) {
                // Ensure power-of-2 before attempting to mipmap
                if ((msg.x_len & (msg.x_len - 1)) == 0 and (msg.y_len & (msg.y_len - 1)) == 0) {
                    var xl = msg.x_len;
                    var yl = msg.y_len;
                    while (xl > 1 or yl > 1) {
                        xl = (xl + 1) >> 1;
                        yl = (yl + 1) >> 1;
                        texture.mip_levels += 1;
                    }
                }
            }
            const pixel_size: u32 = texture.gl_data_type.external_size_per_pixel();
            const needed_size: usize = (@as(usize, pixel_size) * msg.x_len) * msg.y_len;
            errdefer texture.deallocate_and_reset(allocator);
            if (texture.data == null or needed_size != texture.data.?.len) {
                log.debug("texture realloc {d} -> {d}", .{ if (texture.data) |data| data.len else 0, needed_size });
                texture.data = if (texture.data) |data|
                    try allocator.realloc(data, @intCast(needed_size))
                else
                    try allocator.alloc(u8, @intCast(needed_size));
                @memset(texture.data.?, 0);

                // Bind and map PBO
                GL.BindBuffer(.PIXEL_UNPACK_BUFFER, texture.gl_buffer);
                if (texture.mapped_buffer != null) {
                    _ = GL.UnmapBuffer(.PIXEL_UNPACK_BUFFER);
                    texture.mapped_buffer = null;
                }
                GL.BufferData(.PIXEL_UNPACK_BUFFER, @intCast(needed_size), null, .DYNAMIC_DRAW);
                {
                    const ptr: [*]u8 = @ptrCast(try helpers.ensure_nonnull(log, GL.MapBufferRange(
                        .PIXEL_UNPACK_BUFFER,
                        0,
                        @intCast(needed_size),
                        .{
                            .MAP_WRITE_BIT = true,
                            .MAP_FLUSH_EXPLICIT_BIT = true,
                        },
                    ), error.FailedMapping, "could not map buffer", .{}));
                    texture.mapped_buffer = ptr[0..needed_size];
                }
                GL.BindBuffer(.PIXEL_UNPACK_BUFFER, 0);
                @memset(texture.mapped_buffer.?, 0);
            } else {
                log.debug("texture {d} refresh {d}", .{ msg.texture_idx, needed_size });
            }
            GL.BindTexture(.TEXTURE_2D, texture.gl_object);
            GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MAG_FILTER, texture.gl_mag_filter);
            // TODO FIXME: Cracks still appear if mipmapping is enabled!
            //GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MIN_FILTER, if (texture.mip_levels == 1) .LINEAR else .LINEAR_MIPMAP_LINEAR);
            GL.TexParameteri(.TEXTURE_2D, .TEXTURE_MIN_FILTER, .LINEAR);
            GL.TexStorage2D(.TEXTURE_2D, texture.mip_levels, texture.gl_data_type, texture.x_len, texture.y_len);
            GL.BindTexture(.TEXTURE_2D, 0);
        }
    }
};

pub const submsg_texture_control_texture_load_2d_t = struct {
    texture_idx: u16,
    x_offset: u16,
    y_offset: u16,
    x_len: u16,
    y_len: u16,
    data: []const u8,

    pub fn apply(msg: *const @This(), context: *xtr_context_t, allocator: std.mem.Allocator, io: std.Io) !void {
        _ = .{ allocator, io };

        if (try context.texture_map.existing_mutable_ptr(msg.texture_idx)) |texture| {
            if (msg.x_offset +| msg.x_len > texture.x_len) {
                log.err("texture chunk upload x {d} + {d} overflows texture len {d}", .{ msg.x_offset, msg.x_len, texture.x_len });
                return error.ProtocolViolation;
            }
            if (msg.y_offset +| msg.y_len > texture.y_len) {
                log.err("texture chunk upload y {d} + {d} overflows texture len {d}", .{ msg.y_offset, msg.y_len, texture.y_len });
                return error.ProtocolViolation;
            }

            const pixel_size: usize = texture.gl_data_type.external_size_per_pixel();
            const needed_size: usize = (@as(usize, pixel_size) * msg.x_len) * msg.y_len;
            if (@as(u64, @intCast(msg.data.len)) != needed_size) {
                log.err("texture chunk upload buffer of {d} bytes is != {d} bytes needed ({d} bytes per pixel)", .{ msg.data.len, needed_size, pixel_size });
                return error.ProtocolViolation;
            }
            // if (msg.texture_idx == 3) { log.debug("data {d} {d} {d} {d} {X}", .{ msg.x_offset, msg.y_offset, msg.x_len, msg.y_len, reader.buffered() }); }
            // Upload local copy
            {
                const out_stride: usize = pixel_size * texture.x_len;
                const out_byte_offset: usize = (pixel_size * msg.x_offset) + (out_stride * msg.y_offset);
                const span_size: usize = pixel_size * msg.x_len;
                for (0..msg.y_len) |y| {
                    @memcpy(texture.data.?[out_byte_offset + (out_stride * y) ..][0..span_size], msg.data[span_size * y ..][0..span_size]);
                    @memcpy(texture.mapped_buffer.?[out_byte_offset + (out_stride * y) ..][0..span_size], msg.data[span_size * y ..][0..span_size]);
                }
            }

            if (!DEBUG_FULL_IMAGE_UPLOAD) {
                GL.BindTexture(.TEXTURE_2D, texture.gl_object);

                if (true) {
                    // The PBO is really, really slow for this case.
                    GL.TexSubImage2D(.TEXTURE_2D, 0, msg.x_offset, msg.y_offset, msg.x_len, msg.y_len, texture.gl_unsized_format, texture.gl_unsized_type, msg.data.ptr);
                } else {
                    // NOTE: If doing full image upload testing, the upload happens as a part of mipmap recalculation.
                    GL.BindBuffer(.PIXEL_UNPACK_BUFFER, texture.gl_buffer);
                    if (texture.mapped_buffer) |mapped_buffer| {
                        GL.FlushMappedBufferRange(.PIXEL_UNPACK_BUFFER, 0, @intCast(mapped_buffer.len));
                        // For some reason, you have to unmap this buffer in order to call TexSubImage2D.
                        texture.mapped_buffer = null;
                        _ = GL.UnmapBuffer(.PIXEL_UNPACK_BUFFER);
                    }
                    // Yep, these need to be set.
                    GL.PixelStorei(C.GL_UNPACK_ROW_LENGTH, texture.x_len);
                    GL.PixelStorei(C.GL_UNPACK_SKIP_ROWS, msg.y_offset);
                    GL.PixelStorei(C.GL_UNPACK_SKIP_PIXELS, msg.x_offset);
                    GL.PixelStorei(C.GL_UNPACK_ALIGNMENT, 1);
                    GL.PixelStorei(C.GL_UNPACK_IMAGE_HEIGHT, texture.y_len);
                    GL.PixelStorei(C.GL_UNPACK_SKIP_IMAGES, 0);
                    GL.TexSubImage2D(.TEXTURE_2D, 0, msg.x_offset, msg.y_offset, msg.x_len, msg.y_len, texture.gl_unsized_format, texture.gl_unsized_type, @ptrFromInt(0));

                    // ... and now we have to remap it again!
                    {
                        const ptr: [*]u8 = @ptrCast(try helpers.ensure_nonnull(log, GL.MapBufferRange(
                            .PIXEL_UNPACK_BUFFER,
                            0,
                            @intCast(texture.data.?.len),
                            .{
                                .MAP_WRITE_BIT = true,
                                .MAP_FLUSH_EXPLICIT_BIT = true,
                            },
                        ), error.FailedMapping, "could not map buffer", .{}));
                        texture.mapped_buffer = ptr[0..texture.data.?.len];
                    }
                    GL.BindBuffer(.PIXEL_UNPACK_BUFFER, 0);
                }
                GL.BindTexture(.TEXTURE_2D, 0);
            }

            texture.pending_mip_recalc = true;
        }
    }
};
