// THIS CODE IS INCOMPLETE AND POSSIBLY THE WRONG APPROACH. It might be better to handle this in the C API library itself.
//
// auto_update_mux: Automatic renderer spawning and respawning protocol proxy.
// NOTE: This will only work properly if the renderer doesn't crash.
const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.auto_update_mux);

const FROM_TASK_MSG_QUEUE_SIZE = 128;
const TO_TASK_MSG_QUEUE_SIZE = 32;

//
// HANDOVER STEPS:
// 0. Renderer N is running, stdin+stdout connected to application.
// 1. A .watched_file_updated message is received.

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    var from_task_buf: [FROM_TASK_MSG_QUEUE_SIZE]from_task_msg_t = undefined;
    var from_task_queue: Io.Queue(from_task_msg_t) = .init(&from_task_buf);
    defer from_task_queue.close(io);

    var renderers: [2]renderer_t = undefined;
    for (&renderers) |*renderer| {
        renderer.init(&from_task_queue);
    }

    var watcher: watcher_t = undefined;
    watcher.init(&from_task_queue);
    try watcher.start_monitor(io);
    defer watcher.stop_monitor(io);

    try renderers[0].start_monitor(io);
    defer renderers[0].stop_monitor(io);
    try renderers[1].start_monitor(io);
    defer renderers[1].stop_monitor(io);

    // Spawn the first renderer!
    var active_renderer_idx: usize = 0;
    _ = &active_renderer_idx;
    try renderers[active_renderer_idx].send(io, .start_renderer);

    each_msg: while (true) {
        const msg = try from_task_queue.getOne(io);
        log.debug("main message: {any}", .{msg});
        switch (msg.d) {
            .task_closing => break :each_msg,
            .task_crashed => |d| return d.err,
            .watched_file_updated => {
                log.info("time to switch renderers!", .{});
            },
        }
    }
}

pub const from_task_msg_addr_t = union(enum) {
    renderer: *renderer_t,
    watcher: *watcher_t,
};
pub const from_task_msg_body_t = union(enum) {
    // typically renderer
    task_crashed: struct { err: anyerror },
    task_closing: struct {},
    // from watcher
    watched_file_updated: struct {},
};
pub const from_task_msg_t = struct {
    src: from_task_msg_addr_t,
    d: from_task_msg_body_t,
};

//
// This has no input queue. To stop it, call .stop_monitor().
//
pub const watcher_t = struct {
    from_task_queue: *Io.Queue(from_task_msg_t),

    task_main_future: ?Io.Future(@typeInfo(@TypeOf(watcher_t.task_main)).@"fn".return_type.?) = null,

    inotify_file: ?Io.File = null,

    pub fn init(watcher: *watcher_t, from_task_queue: *Io.Queue(from_task_msg_t)) void {
        watcher.* = .{
            .from_task_queue = from_task_queue,
        };
    }

    pub fn start_monitor(watcher: *watcher_t, io: Io) !void {
        watcher.task_main_future = try io.concurrent(watcher_t.task_main, .{ watcher, io });
        errdefer ({
            watcher.task_main_future.?.cancel(io);
            watcher.task_main_future = null;
        });
    }

    pub fn stop_monitor(watcher: *watcher_t, io: Io) void {
        if (watcher.task_main_future) |*future| {
            future.cancel(io);
            watcher.task_main_future = null;
        }
    }

    fn emit(watcher: *watcher_t, io: Io, d: from_task_msg_body_t) !void {
        try watcher.from_task_queue.putOne(io, .{ .src = .{ .watcher = watcher }, .d = d });
    }

    fn task_main(watcher: *watcher_t, io: Io) void {
        watcher.task_main_inner(io) catch |e| {
            log.err("ERROR in watcher {*}: {}", .{ watcher, e });
            watcher.emit(io, .{ .task_crashed = .{ .err = e } }) catch {};
            return;
        };
        watcher.emit(io, .task_closing) catch |e| {
            log.err("ERROR when trying to announce watcher shutdown {*}: {}", .{ watcher, e });
            return;
        };
    }

    fn task_main_inner(watcher: *watcher_t, io: Io) !void {
        _ = &io;
        _ = &watcher;
        log.debug("watcher {*} watch start", .{watcher});

        // Here, we have to watch an inotify stream and then send it to stuff that needs it.
        {
            const fd_or_err = @as(isize, @bitCast(std.os.linux.inotify_init1(0)));
            if (fd_or_err < 0) {
                log.err("ERROR setting up watcher {*} inotify fd: {d}", .{ watcher, fd_or_err });
                return error.InotifyInitFailed;
            }
            watcher.inotify_file = .{ .handle = @intCast(fd_or_err), .flags = .{
                .nonblocking = false,
            } };
        }
        defer if (watcher.inotify_file) |file| {
            file.close(io);
            watcher.inotify_file = null;
        };

        // Set up watches
        {
            const fd_or_err = @as(isize, @bitCast(std.os.linux.inotify_add_watch(
                watcher.inotify_file.?.handle,
                "./extrend/zig-out/bin/",
                std.os.linux.IN.MOVED_TO,
            )));
            if (fd_or_err < 0) {
                log.err("ERROR adding watch to watcher {*} inotify fd: {d}", .{ watcher, fd_or_err });
                return error.InotifyAddWatchFailed;
            }
        }

        // Now read stuff!
        var file_reader_buf: [1024]u8 = undefined;
        var file_reader = watcher.inotify_file.?.reader(io, &file_reader_buf);
        const reader = &file_reader.interface;
        while (true) {
            const ev = try reader.peekStructPointer(std.os.linux.inotify_event);
            const ev_len = @sizeOf(@TypeOf(ev.*)) + ev.len;
            try reader.fill(ev_len);
            // Zig does have a .getName() helper, but for some reason it requires the structure to be aligned.
            // So we have to do this manually...
            const ev_name: []const u8 = std.mem.sliceTo(@as([*:0]const u8, @ptrFromInt(@intFromPtr(ev) + @sizeOf(@TypeOf(ev.*)))), 0);
            log.debug("inotify {*} {d} {any} \"{s}\"", .{ watcher, ev_len, ev, ev_name });
            if ((ev.mask & std.os.linux.IN.MOVED_TO) != 0) {
                if (std.mem.eql(u8, ev_name, "extrend")) {
                    log.info("extrend update detected", .{});
                    try watcher.emit(io, .watched_file_updated);
                }
            }
            // Now move onto the next event!
            try reader.discardAll(ev_len);
        }
    }
};

pub const renderer_t = struct {
    pub const to_renderer_msg_t = union(enum) {
        start_renderer: struct {},
        stop_renderer: struct {},
        send_state_dump: struct { writer: Io.Writer },
    };
    from_task_queue: *Io.Queue(from_task_msg_t),
    to_renderer_queue: Io.Queue(to_renderer_msg_t),
    to_renderer_buf: [TO_TASK_MSG_QUEUE_SIZE]to_renderer_msg_t = undefined,

    task_future: ?Io.Future(@typeInfo(@TypeOf(renderer_t.task_main)).@"fn".return_type.?) = null,
    stdin: ?Io.Writer = null,
    stdout: ?Io.Reader = null,

    pub fn init(renderer: *renderer_t, from_task_queue: *Io.Queue(from_task_msg_t)) void {
        renderer.* = .{
            .from_task_queue = from_task_queue,
            .to_renderer_queue = .init(&renderer.to_renderer_buf),
        };
    }

    pub fn start_monitor(renderer: *renderer_t, io: Io) !void {
        renderer.task_future = try io.concurrent(renderer_t.task_main, .{ renderer, io });
        errdefer ({
            renderer.task_future.?.cancel(io);
            renderer.task_future = null;
        });
    }

    pub fn stop_monitor(renderer: *renderer_t, io: Io) void {
        if (renderer.task_future) |*future| {
            future.cancel(io);
            renderer.task_future = null;
        }
    }

    fn send(renderer: *renderer_t, io: Io, msg: to_renderer_msg_t) !void {
        try renderer.to_renderer_queue.putOne(io, msg);
    }

    fn emit(renderer: *renderer_t, io: Io, d: from_task_msg_body_t) !void {
        try renderer.from_task_queue.putOne(io, .{ .src = .{ .renderer = renderer }, .d = d });
    }

    fn task_main(renderer: *renderer_t, io: Io) void {
        renderer.task_main_inner(io) catch |e| {
            log.err("ERROR in renderer {*}: {}", .{ renderer, e });
            renderer.emit(io, .{ .task_crashed = .{ .err = e } }) catch {};
            return;
        };
        renderer.emit(io, .task_closing) catch |e| {
            log.err("ERROR when trying to announce renderer shutdown {*}: {}", .{ renderer, e });
            return;
        };
    }

    fn task_main_inner(renderer: *renderer_t, io: Io) !void {
        while (true) {
            const msg = try renderer.to_renderer_queue.getOne(io);
            log.debug("message {*}: {any}", .{ renderer, msg });
            switch (msg) {
                .start_renderer => {},
                .stop_renderer => {},
                .send_state_dump => {},
            }
        }
    }
};
