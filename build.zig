const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const drm_mod = b.addModule("drm", .{
        .root_source_file = b.path("src/drm.zig"),
        .target = target,
    });

    const test_mod = b.createModule(.{
        .root_source_file = b.path("tests/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "drm", .module = drm_mod }},
    });
    const tests = b.addTest(.{ .root_module = test_mod });
    const run_tests = b.addRunArtifact(tests);
    // Cross-compiled tests still go through type checking/ABI checks; only the
    // execution step is skipped when the target cannot run on the host.
    run_tests.skip_foreign_checks = true;
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_tests.step);

    const check_package = b.addSystemCommand(&.{ "bash", "tools/check-package.sh" });
    const check_package_step = b.step("check-package", "Verify external package consumption");
    check_package_step.dependOn(&check_package.step);
    const check_step = b.step("check", "Run tests and verify package consumption");
    check_step.dependOn(&run_tests.step);
    check_step.dependOn(&check_package.step);

    const info = b.addExecutable(.{
        .name = "drm-info",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/info.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "drm", .module = drm_mod }},
        }),
    });
    b.installArtifact(info);

    const info_run = b.addRunArtifact(info);
    info_run.step.dependOn(b.getInstallStep());
    info_run.addPassthruArgs();
    const run_info_step = b.step("run-info", "Enumerate DRM devices and KMS resources");
    run_info_step.dependOn(&info_run.step);

    const modeset = b.addExecutable(.{
        .name = "drm-modeset",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/modeset.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "drm", .module = drm_mod }},
        }),
    });
    b.installArtifact(modeset);

    const modeset_run = b.addRunArtifact(modeset);
    modeset_run.step.dependOn(b.getInstallStep());
    modeset_run.addPassthruArgs();
    const run_modeset_step = b.step("run-modeset", "Run the atomic modeset example");
    run_modeset_step.dependOn(&modeset_run.step);

    const kms_test = b.addExecutable(.{
        .name = "drm-kms-test",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/kms_integration.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "drm", .module = drm_mod }},
        }),
    });

    const kms_test_run = b.addRunArtifact(kms_test);
    kms_test_run.addPassthruArgs();
    const kms_test_step = b.step(
        "test-kms",
        "Run the opt-in KMS integration test against a DRM device (e.g. vkms)",
    );
    kms_test_step.dependOn(&kms_test_run.step);

    // Compile the integration test as part of `check`, but never run it
    // without an explicitly selected DRM device.
    check_step.dependOn(&kms_test.step);
}
