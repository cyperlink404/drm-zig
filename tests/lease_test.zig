const std = @import("std");
const drm = @import("drm");

test "lease wrappers reach the ioctls" {
    var dev = drm.Device{ .fd = -1 };

    try std.testing.expectError(
        error.IoctlFailed,
        drm.lease.create(&dev, &.{}, drm.lease.CLOEXEC),
    );
    try std.testing.expectError(
        error.IoctlFailed,
        drm.lease.list(&dev, std.testing.allocator),
    );
    try std.testing.expectError(
        error.IoctlFailed,
        drm.lease.get(&dev, std.testing.allocator),
    );
    try std.testing.expectError(error.IoctlFailed, drm.lease.revoke(&dev, drm.LesseeId.from(1)));
}
