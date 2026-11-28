const std = @import("std");
const drm = @import("drm");

test "connector get and getCurrent reach the ioctl" {
    var dev = drm.Device{ .fd = -1 };
    const connector = drm.ConnectorId.from(1);

    try std.testing.expectError(
        error.IoctlFailed,
        drm.Connector.get(&dev, connector, std.testing.allocator),
    );
    try std.testing.expectError(
        error.IoctlFailed,
        drm.Connector.getCurrent(&dev, connector, std.testing.allocator),
    );
}
