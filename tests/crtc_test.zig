const std = @import("std");
const drm = @import("drm");

test "crtc sequence wrappers report a closed device" {
    var dev = drm.Device{ .fd = -1 };
    const crtc = drm.CrtcId.from(1);
    try std.testing.expectError(error.DeviceClosed, drm.crtc.getSequence(&dev, crtc));
    try std.testing.expectError(error.DeviceClosed, drm.crtc.queueSequence(&dev, crtc, 100, 0x1234));
}

test "gamma wrappers report a closed device" {
    var dev = drm.Device{ .fd = -1 };
    const crtc = drm.CrtcId.from(1);
    try std.testing.expectError(
        error.DeviceClosed,
        drm.crtc.getGamma(&dev, crtc, std.testing.allocator),
    );

    const ramp = [_]u16{ 0, 1, 2 };
    try std.testing.expectError(
        error.DeviceClosed,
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

fn makeProperty(id: u32, name: []const u8) drm.Property {
    std.debug.assert(name.len <= 32);
    var name_buf: [32]u8 = @splat(0);
    @memcpy(name_buf[0..name.len], name);
    return .{
        .id = drm.PropertyId.from(id),
        .flags = .{},
        .value = 0,
        .name_buf = name_buf,
        .name_len = @intCast(name.len),
        .values = &.{},
        .enums = &.{},
    };
}

test "Crtc.setOutFence sets OUT_FENCE_PTR" {
    var atom = drm.AtomicRequest.init(std.testing.allocator);
    defer atom.deinit();

    var props = [_]drm.Property{makeProperty(43, "OUT_FENCE_PTR")};
    const crtc = drm.Crtc{
        .id = drm.CrtcId.from(6),
        .fb_id = null,
        .x = 0,
        .y = 0,
        .gamma_size = 0,
        .mode = null,
        .props = .{ .props = &props },
    };

    var out_fd: i32 = -1;
    try crtc.setOutFence(&atom, &out_fd);
    try std.testing.expectEqual(
        drm.atomic.outFencePtr(&out_fd),
        atom.get(.{ .crtc = crtc.id }, drm.PropertyId.from(43)).?,
    );
}

test "Crtc.setOutFence requires the property" {
    var atom = drm.AtomicRequest.init(std.testing.allocator);
    defer atom.deinit();

    const crtc = drm.Crtc{
        .id = drm.CrtcId.from(6),
        .fb_id = null,
        .x = 0,
        .y = 0,
        .gamma_size = 0,
        .mode = null,
        .props = drm.PropertySet.empty,
    };

    var out_fd: i32 = -1;
    try std.testing.expectError(error.MissingProperty, crtc.setOutFence(&atom, &out_fd));
}
