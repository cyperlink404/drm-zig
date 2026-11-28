const std = @import("std");
const drm = @import("drm");

test "syncobj flag bits match the UAPI" {
    try std.testing.expectEqual(
        @as(u32, 1),
        @as(u32, @bitCast(drm.syncobj.CreateFlags{ .signaled = true })),
    );
    try std.testing.expectEqual(
        @as(u32, 0b111),
        @as(u32, @bitCast(drm.syncobj.WaitFlags{
            .wait_all = true,
            .wait_for_submit = true,
            .wait_available = true,
        })),
    );
}

test "syncobj wrappers report a closed device" {
    var dev = drm.Device{ .fd = -1 };

    try std.testing.expectError(error.DeviceClosed, drm.syncobj.create(&dev, .{}));
    try std.testing.expectError(error.DeviceClosed, drm.syncobj.destroy(&dev, 1));
    try std.testing.expectError(error.DeviceClosed, drm.syncobj.handleToFd(&dev, 1, .{}, 0));
    try std.testing.expectError(error.DeviceClosed, drm.syncobj.fdToHandle(&dev, -1, .{}, 0));
    try std.testing.expectError(error.DeviceClosed, drm.syncobj.wait(&dev, &.{1}, -1, .{}));
    try std.testing.expectError(error.DeviceClosed, drm.syncobj.reset(&dev, &.{1}));
    try std.testing.expectError(error.DeviceClosed, drm.syncobj.signal(&dev, &.{1}));
    try std.testing.expectError(
        error.DeviceClosed,
        drm.syncobj.timelineWait(&dev, &.{1}, &.{1}, -1, .{}),
    );
    try std.testing.expectError(
        error.DeviceClosed,
        drm.syncobj.timelineSignal(&dev, &.{1}, &.{1}),
    );
    try std.testing.expectError(
        error.DeviceClosed,
        drm.syncobj.transfer(&dev, 1, 2, 0, 0),
    );
    try std.testing.expectError(error.DeviceClosed, drm.syncobj.eventfd(&dev, 1, 0, -1));
}

test "syncobj validates empty and mismatched arrays" {
    var dev = drm.Device{ .fd = -1 };

    try std.testing.expectError(error.InvalidArgument, drm.syncobj.wait(&dev, &.{}, -1, .{}));
    try std.testing.expectError(error.InvalidArgument, drm.syncobj.reset(&dev, &.{}));
    try std.testing.expectError(error.InvalidArgument, drm.syncobj.signal(&dev, &.{}));
    try std.testing.expectError(
        error.InvalidArgument,
        drm.syncobj.timelineWait(&dev, &.{1}, &.{}, -1, .{}),
    );
    try std.testing.expectError(
        error.InvalidArgument,
        drm.syncobj.timelineSignal(&dev, &.{1}, &.{}),
    );
}
