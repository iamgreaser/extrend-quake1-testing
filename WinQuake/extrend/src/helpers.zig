pub fn ensure_nonzero(log: anytype, v: anytype, fail_type: anyerror, comptime msg_err: []const u8, msg_err_args: anytype) !@TypeOf(v) {
    if (if (@TypeOf(v) == bool) (!v) else (v == @as(@TypeOf(v), 0))) {
        log.err("ERROR: " ++ msg_err, msg_err_args);
        return fail_type;
    } else {
        return v;
    }
}

pub fn ensure_nonnull(log: anytype, v: anytype, fail_type: anyerror, comptime msg_err: []const u8, msg_err_args: anytype) !@typeInfo(@TypeOf(v)).optional.child {
    if (v) |result| {
        return result;
    } else {
        log.err("ERROR: " ++ msg_err, msg_err_args);
        return fail_type;
    }
}
