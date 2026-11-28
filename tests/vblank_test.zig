const std = @import("std");
const drm = @import("drm");

test "vblank rejects invalid crtc indexes" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(
        error.InvalidArgument,
        drm.vblank.wait(&dev, 32, .{ .relative = 1 }, .{}, 0),
    );
}

test "vblank reports a closed device" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(
        error.DeviceClosed,
        drm.vblank.wait(&dev, 0, .{ .absolute = 1 }, .{ .event = true }, 0x1234),
    );
}
