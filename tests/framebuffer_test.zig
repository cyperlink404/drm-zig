const std = @import("std");
const drm = @import("drm");

test "framebuffer rejects an empty plane list" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(
        error.InvalidPlaneCount,
        drm.Framebuffer.create(&dev, .{
            .width = 1,
            .height = 1,
            .format = drm.fourcc.XRGB8888,
            .planes = &.{},
        }),
    );
}

test "single-plane framebuffer reports a closed device" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(
        error.DeviceClosed,
        drm.Framebuffer.createSingle(
            &dev,
            1,
            1,
            drm.fourcc.XRGB8888,
            1,
            4,
            0,
            null,
        ),
    );
}

test "framebuffer destroy reports errors and preserves the handle" {
    var dev = drm.Device{ .fd = -1 };
    var fb = drm.Framebuffer{
        .device = &dev,
        .id = drm.FramebufferId.from(7),
        .width = 1,
        .height = 1,
        .pixel_format = drm.fourcc.XRGB8888,
        .plane_count = 1,
    };

    try std.testing.expectError(error.DeviceClosed, fb.destroy());
    try std.testing.expectEqual(@as(u32, 7), fb.id.value());
    try std.testing.expect(fb.device == &dev);

    // Best-effort cleanup is explicitly allowed to swallow the error.
    fb.destroyBestEffort();
}

test "importFramebuffer rejects an empty plane list" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(
        error.InvalidPlaneCount,
        drm.importFramebuffer(&dev, .{
            .width = 1,
            .height = 1,
            .format = drm.fourcc.XRGB8888,
            .planes = &.{},
        }),
    );
}

test "importFramebuffer reports a closed device" {
    var dev = drm.Device{ .fd = -1 };
    const planes = [_]drm.DmaBufPlane{.{
        .fd = -1,
        .pitch = 4,
    }};
    try std.testing.expectError(
        error.DeviceClosed,
        drm.importFramebuffer(&dev, .{
            .width = 1,
            .height = 1,
            .format = drm.fourcc.XRGB8888,
            .planes = &planes,
        }),
    );
}
