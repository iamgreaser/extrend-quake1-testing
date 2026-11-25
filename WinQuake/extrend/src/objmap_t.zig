const std = @import("std");
const log = std.log.scoped(.objmap_t);

pub fn objmap_t(comptime T: type, comptime N: usize) type {
    return struct {
        pub const len = N;
        a: [N]?T = @splat(null),

        fn find_opt_ptr_reference(om: *@This(), idx1: u16) !?*?T {
            if (idx1 < 1) {
                log.err("invalid {s} index {d}", .{ @typeName(T), idx1 });
                return error.ProtocolViolation;
            } else {
                const idx0 = idx1 - 1;
                if (idx0 < om.a.len) {
                    return &om.a[idx0];
                } else {
                    return null;
                }
            }
        }

        pub fn ensure_mutable_ptr(om: *@This(), idx1: u16) error{ProtocolViolation}!?*T {
            const opt_ptr = ((try om.find_opt_ptr_reference(idx1)) orelse return null);
            opt_ptr.* = opt_ptr.* orelse .{};
            return &opt_ptr.*.?;
        }

        pub fn existing_mutable_ptr(om: *@This(), idx1: u16) error{ProtocolViolation}!?*T {
            const opt_ptr = ((try om.find_opt_ptr_reference(idx1)) orelse return null);
            return &(opt_ptr.* orelse {
                log.err("attempted to use unallocated {s} index {d}", .{ @typeName(T), idx1 });
                return error.ProtocolViolation;
            });
        }

        pub fn deallocate_idx(om: *@This(), idx1: u16) void {
            if (om.find_opt_ptr_reference(idx1) catch |e| {
                log.err("invalid {s} index {d} ({})", .{ @typeName(T), idx1, e });
                // can't do an error here, shouldn't happen here, panic instead
                @panic("invalid index to deallocate");
                //return error.ProtocolViolation;
            }) |opt_ptr| {
                opt_ptr.* = null;
            }
        }

        pub fn mutable_ptr(om: *@This(), idx1: u16) !?*T {
            const opt_ptr = ((try om.find_opt_ptr_reference(idx1)) orelse return null);
            return if (opt_ptr.*) |*ptr| ptr else null;
        }

        pub fn const_ptr(om: *@This(), idx1: u16) !?*const T {
            return om.mutable_ptr(idx1);
        }

        pub fn deallocate_and_reset(om: *@This(), allocator: std.mem.Allocator) void {
            for (&om.a) |*opt_obj| {
                if (opt_obj.*) |*obj| {
                    obj.deallocate_and_reset(allocator);
                    opt_obj.* = null;
                }
            }
        }

        pub fn dump_state(om: *@This(), proto_writer: *std.Io.Writer) !void {
            for (&om.a, 1..) |*opt_ptr, idx| {
                if (opt_ptr.*) |*ptr| {
                    try ptr.dump_state(@intCast(idx), proto_writer);
                }
            }
        }
    };
}
