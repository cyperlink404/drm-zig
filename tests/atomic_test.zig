const std = @import("std");
const drm = @import("drm");

test "atomic request overwrites duplicate properties" {
    var req = drm.AtomicRequest.init(std.testing.allocator);
    defer req.deinit();

    const connector = drm.ConnectorId.from(1);
    const crtc = drm.CrtcId.from(2);
    const prop_a = drm.PropertyId.from(10);
    const prop_b = drm.PropertyId.from(20);

    try req.set(.{ .connector = connector }, prop_a, 100);
    try req.set(.{ .connector = connector }, prop_a, 200);
    try req.set(.{ .crtc = crtc }, prop_b, 300);

    try std.testing.expectEqual(@as(usize, 2), req.objects.items.len);
    try std.testing.expectEqual(@as(usize, 1), req.objects.items[0].values.items.len);
    try std.testing.expectEqual(@as(u64, 200), req.get(.{ .connector = connector }, prop_a).?);
    try std.testing.expectEqual(@as(u64, 300), req.get(.{ .crtc = crtc }, prop_b).?);
}

test "atomic request clear releases objects but stays reusable" {
    var req = drm.AtomicRequest.init(std.testing.allocator);
    defer req.deinit();

    const connector = drm.ConnectorId.from(1);
    const prop = drm.PropertyId.from(10);

    try req.set(.{ .connector = connector }, prop, 100);
    req.clear();

    try std.testing.expectEqual(@as(usize, 0), req.objects.items.len);
    try std.testing.expectEqual(@as(?u64, null), req.get(.{ .connector = connector }, prop));

    try req.set(.{ .connector = connector }, prop, 200);
    try std.testing.expectEqual(@as(?u64, 200), req.get(.{ .connector = connector }, prop));
}

test "atomic commit reuses staging buffers" {
    var req = drm.AtomicRequest.init(std.testing.allocator);
    defer req.deinit();

    try req.set(.{ .connector = drm.ConnectorId.from(1) }, drm.PropertyId.from(10), 1);
    try req.set(.{ .crtc = drm.CrtcId.from(2) }, drm.PropertyId.from(20), 2);

    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(error.IoctlFailed, req.commit(&dev, .{}, 0));

    // A second commit with the same shape must not allocate. The invalid fd
    // still makes the ioctl itself fail.
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{
        .fail_index = 0,
    });
    req.allocator = failing.allocator();

    try std.testing.expectError(error.IoctlFailed, req.commit(&dev, .{}, 0));
}

test "atomic request clear retains object storage for rebuild" {
    var req = drm.AtomicRequest.init(std.testing.allocator);
    defer req.deinit();

    const connector = drm.ConnectorId.from(1);
    const crtc = drm.CrtcId.from(2);
    const prop_a = drm.PropertyId.from(10);
    const prop_b = drm.PropertyId.from(20);

    try req.set(.{ .connector = connector }, prop_a, 1);
    try req.set(.{ .crtc = crtc }, prop_b, 2);

    // Warm the object pool, then rebuild to consume it.
    req.clear();
    try req.set(.{ .connector = connector }, prop_a, 10);
    try req.set(.{ .crtc = crtc }, prop_b, 20);

    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{
        .fail_index = 0,
    });
    req.allocator = failing.allocator();

    req.clear();
    try std.testing.expectEqual(@as(usize, 0), req.objects.items.len);

    try req.set(.{ .connector = connector }, prop_a, 100);
    try req.set(.{ .crtc = crtc }, prop_b, 200);

    try std.testing.expectEqual(@as(?u64, 100), req.get(.{ .connector = connector }, prop_a));
    try std.testing.expectEqual(@as(?u64, 200), req.get(.{ .crtc = crtc }, prop_b));
}

test "atomic flag bits match the UAPI" {
    try std.testing.expectEqual(@as(u32, 0x401), @as(u32, @bitCast(drm.AtomicFlags{
        .page_flip_event = true,
        .allow_modeset = true,
    })));
    try std.testing.expectEqual(@as(u32, 0x500), @as(u32, @bitCast(drm.AtomicFlags{
        .test_only = true,
        .allow_modeset = true,
    })));
}

test "atomic fence property encoding" {
    try std.testing.expectEqual(
        std.math.maxInt(u64),
        drm.atomic.inFenceFd(-1),
    );

    var out_fd: i32 = -1;
    try std.testing.expectEqual(
        @as(u64, @intFromPtr(&out_fd)),
        drm.atomic.outFencePtr(&out_fd),
    );
}
