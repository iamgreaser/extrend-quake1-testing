const std = @import("std");
const log = std.log.scoped(.sdl_host);

const C = @import("C");

const helpers = @import("helpers.zig");

var sdlwnd: ?*C.SDL_Window = null;
var glctx: C.SDL_GLContext = null;
pub const screen_w = 1024;
pub const screen_h = 768;
//pub const screen_w = 3840;
//pub const screen_h = 2160;

pub fn init() !void {
    _ = try helpers.ensure_nonzero(log, C.SDL_Init(C.SDL_INIT_VIDEO | C.SDL_INIT_EVENTS), error.Failed, "could not initialise SDL", .{});
    errdefer _ = C.SDL_Quit();

    sdlwnd = try helpers.ensure_nonnull(log, C.SDL_CreateWindow(
        "レンデ",
        screen_w,
        screen_h,
        C.SDL_WINDOW_OPENGL | C.SDL_WINDOW_ALWAYS_ON_TOP,
    ), error.Failed, "could not create a window", .{});
    errdefer ({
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
            .CONTEXT_MAJOR_VERSION = 3,
            .CONTEXT_MINOR_VERSION = 0,
        };
        inline for (@typeInfo(@TypeOf(ctx_attrs)).@"struct".field_names) |fi_name| {
            _ = try helpers.ensure_nonzero(
                log,
                C.SDL_GL_SetAttribute(@field(C, "SDL_GL_" ++ fi_name), @field(ctx_attrs, fi_name)),
                error.Failed,
                "could not set OpenGL attribute \"{s}\"",
                .{fi_name},
            );
        }
    }
    glctx = try helpers.ensure_nonnull(log, C.SDL_GL_CreateContext(sdlwnd), error.Failed, "could not create an OpenGL context", .{});
    errdefer ({
        _ = C.SDL_GL_DestroyContext(glctx);
        glctx = null;
    });

    _ = try helpers.ensure_nonzero(log, C.SDL_GL_MakeCurrent(sdlwnd, glctx), error.Failed, "could not use OpenGL context", .{});
    errdefer _ = C.SDL_GL_MakeCurrent(sdlwnd, null);
}

pub fn deinit() void {
    _ = C.SDL_GL_MakeCurrent(sdlwnd, null);

    {
        _ = C.SDL_GL_DestroyContext(glctx);
        glctx = null;
    }

    {
        C.SDL_DestroyWindow(sdlwnd);
        sdlwnd = null;
    }

    _ = C.SDL_Quit();
}

pub fn present_frame() !void {
    _ = C.SDL_GL_SwapWindow(sdlwnd);
}

pub fn update() !bool {
    var ev: C.SDL_Event = undefined;
    while (C.SDL_PollEvent(&ev)) {
        switch (ev.type) {
            C.SDL_EVENT_QUIT => return false,
            else => {}, // TODO: whatever type this is
        }
    }

    // Keep looping!
    return true;
}
