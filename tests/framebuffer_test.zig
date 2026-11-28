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

test "single-plane framebuffer reaches the ioctl" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(
        error.IoctlFailed,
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

test "importFramebuffer reports PRIME failures" {
    var dev = drm.Device{ .fd = -1 };
    const planes = [_]drm.DmaBufPlane{.{
        .fd = -1,
        .pitch = 4,
    }};
    try std.testing.expectError(
        error.IoctlFailed,
        drm.importFramebuffer(&dev, .{
            .width = 1,
            .height = 1,
            .format = drm.fourcc.XRGB8888,
            .planes = &planes,
        }),
    );
}
