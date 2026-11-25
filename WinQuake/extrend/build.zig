const std = @import("std");
const Translator = @import("translate_c").Translator;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const translate_c = b.dependency("translate_c", .{});

    const xlat_c: Translator = .init(translate_c, .{
        .c_source_file = b.path("src/c_base.c"),
        .target = target,
        .optimize = optimize,
    });

    const mod = b.addModule("extrend", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .link_libc = true,
        //.imports = &.{},
    });
    mod.linkSystemLibrary("sdl3", .{});
    mod.linkSystemLibrary("GL", .{});
    const exe = b.addExecutable(.{
        .name = "extrend",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "extrend", .module = mod },
                .{ .name = "C", .module = xlat_c.mod },
            },
        }),
    });
    b.installArtifact(exe);

    const auto_update_mux_exe = b.addExecutable(.{
        .name = "extrend-auto-update-mux",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/auto_update_mux.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{},
        }),
    });
    b.installArtifact(auto_update_mux_exe);

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());

    run_cmd.addPassthruArgs();

    const mod_tests = b.addTest(.{
        .root_module = mod,
    });

    const run_mod_tests = b.addRunArtifact(mod_tests);

    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });

    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_mod_tests.step);
    test_step.dependOn(&run_exe_tests.step);
}
