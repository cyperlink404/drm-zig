const std = @import("std");
const drm = @import("drm");

test "ScanoutBuffer creation reports a closed device" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(
        error.DeviceClosed,
        drm.ScanoutBuffer.create(&dev, 16, 16, 32, drm.fourcc.XRGB8888),
    );
}
