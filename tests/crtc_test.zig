const std = @import("std");
const drm = @import("drm");

test "crtc sequence wrappers reach the ioctls" {
    var dev = drm.Device{ .fd = -1 };
    const crtc = drm.CrtcId.from(1);
    try std.testing.expectError(error.IoctlFailed, drm.crtc.getSequence(&dev, crtc));
    try std.testing.expectError(error.IoctlFailed, drm.crtc.queueSequence(&dev, crtc, 100, 0x1234));
}

test "gamma wrappers reach the ioctls" {
    var dev = drm.Device{ .fd = -1 };
    const crtc = drm.CrtcId.from(1);
    try std.testing.expectError(
        error.IoctlFailed,
        drm.crtc.getGamma(&dev, crtc, std.testing.allocator),
    );

    const ramp = [_]u16{ 0, 1, 2 };
    try std.testing.expectError(
        error.IoctlFailed,
        drm.crtc.setGamma(&dev, crtc, &ramp, &ramp, &ramp),
    );
}

test "gamma rejects mismatched ramps" {
    var dev = drm.Device{ .fd = -1 };
    const crtc = drm.CrtcId.from(1);
    const red = [_]u16{ 0, 1 };
    const green = [_]u16{ 0, 1, 2 };
    try std.testing.expectError(
        error.InvalidArgument,
        drm.crtc.setGamma(&dev, crtc, &red, &green, &red),
    );
}
