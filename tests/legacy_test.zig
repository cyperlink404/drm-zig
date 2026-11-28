const std = @import("std");
const drm = @import("drm");
const legacy = drm.legacy;

test "legacy ioctls report a closed device" {
    var dev = drm.Device{ .fd = -1 };

    try std.testing.expectError(
        error.DeviceClosed,
        legacy.setCrtc(&dev, drm.CrtcId.from(1), drm.FramebufferId.from(1), 0, 0, &.{}, null),
    );
    try std.testing.expectError(
        error.DeviceClosed,
        legacy.setPlane(&dev, drm.PlaneId.from(1), drm.CrtcId.from(1), drm.FramebufferId.from(1), 0, 0, 0, 1920, 1080, 0, 0, 1920 << 16, 1080 << 16),
    );
    try std.testing.expectError(
        error.DeviceClosed,
        legacy.pageFlip(&dev, drm.CrtcId.from(1), drm.FramebufferId.from(1), .{ .event = true }, 42),
    );
    try std.testing.expectError(
        error.DeviceClosed,
        legacy.setProperty(&dev, drm.ConnectorId.from(1), drm.PropertyId.from(1), 1),
    );
}

test "setCrtc accepts a mode and connector list" {
    var dev = drm.Device{ .fd = -1 };
    var mode = std.mem.zeroes(drm.uapi.struct_drm_mode_modeinfo);
    mode.clock = 148_500;
    mode.hdisplay = 1920;
    mode.vdisplay = 1080;
    @memcpy(mode.name[0..9], "1920x1080");

    try std.testing.expectError(
        error.DeviceClosed,
        legacy.setCrtc(&dev, drm.CrtcId.from(1), drm.FramebufferId.from(1), 0, 0, &.{ drm.ConnectorId.from(2), drm.ConnectorId.from(3) }, &mode),
    );
}

test "page flip flags match the UAPI bits" {
    try std.testing.expectEqual(
        @as(u32, 0),
        @as(u32, @bitCast(legacy.PageFlipFlags{})),
    );
    try std.testing.expectEqual(
        @as(u32, @intCast(drm.uapi.DRM_MODE_PAGE_FLIP_EVENT)),
        @as(u32, @bitCast(legacy.PageFlipFlags{ .event = true })),
    );
    try std.testing.expectEqual(
        @as(u32, @intCast(drm.uapi.DRM_MODE_PAGE_FLIP_ASYNC)),
        @as(u32, @bitCast(legacy.PageFlipFlags{ .async = true })),
    );
    try std.testing.expectEqual(
        @as(u32, @intCast(drm.uapi.DRM_MODE_PAGE_FLIP_EVENT | drm.uapi.DRM_MODE_PAGE_FLIP_ASYNC)),
        @as(u32, @bitCast(legacy.PageFlipFlags{
            .event = true,
            .async = true,
        })),
    );
}

test "pageFlipTarget reports a closed device for absolute and relative targets" {
    var dev = drm.Device{ .fd = -1 };

    try std.testing.expectError(
        error.DeviceClosed,
        legacy.pageFlipTarget(
            &dev,
            drm.CrtcId.from(1),
            drm.FramebufferId.from(1),
            .{ .event = true },
            .{ .absolute = 120 },
            42,
        ),
    );
    try std.testing.expectError(
        error.DeviceClosed,
        legacy.pageFlipTarget(
            &dev,
            drm.CrtcId.from(1),
            drm.FramebufferId.from(1),
            .{ .async = true },
            .{ .relative = 2 },
            43,
        ),
    );
}

test "setObjectProperty reports a closed device" {
    var dev = drm.Device{ .fd = -1 };

    try std.testing.expectError(
        error.DeviceClosed,
        legacy.setObjectProperty(&dev, .{ .crtc = drm.CrtcId.from(1) }, drm.PropertyId.from(2), 1),
    );
}

test "PageFlipTarget tags and values round-trip" {
    const absolute: legacy.PageFlipTarget = .{ .absolute = 120 };
    switch (absolute) {
        .absolute => |sequence| try std.testing.expectEqual(@as(u32, 120), sequence),
        .relative => return error.UnexpectedTag,
    }

    const relative: legacy.PageFlipTarget = .{ .relative = 3 };
    switch (relative) {
        .absolute => return error.UnexpectedTag,
        .relative => |sequence| try std.testing.expectEqual(@as(u32, 3), sequence),
    }
}
