const std = @import("std");
const drm = @import("drm");

test "CrtcListFilter tests mask bits" {
    // Bits 0, 2 and 31 are set.
    const filter = drm.resources.CrtcListFilter{
        .mask = 0b1000_0000_0000_0000_0000_0000_0000_0101,
    };

    try std.testing.expect(filter.containsIndex(0));
    try std.testing.expect(!filter.containsIndex(1));
    try std.testing.expect(filter.containsIndex(2));
    try std.testing.expect(filter.containsIndex(31));
    try std.testing.expect(!filter.containsIndex(32));
    try std.testing.expect(!filter.containsIndex(100));

    const empty = drm.resources.CrtcListFilter{ .mask = 0 };
    try std.testing.expect(!empty.containsIndex(0));
    try std.testing.expect(!empty.containsIndex(31));
}

test "Resources.filterCrtcs selects ids by mask" {
    var crtc_storage = [_]drm.CrtcId{
        drm.CrtcId.from(10),
        drm.CrtcId.from(20),
        drm.CrtcId.from(30),
        drm.CrtcId.from(40),
    };
    const resources = drm.Resources{
        .fbs = &.{},
        .crtcs = &crtc_storage,
        .connectors = &.{},
        .encoders = &.{},
        .min_width = 0,
        .max_width = 0,
        .min_height = 0,
        .max_height = 0,
    };

    const filter = drm.resources.CrtcListFilter{ .mask = 0b0110 };
    try std.testing.expect(filter.contains(drm.CrtcId.from(20), &resources));
    try std.testing.expect(filter.contains(drm.CrtcId.from(30), &resources));
    try std.testing.expect(!filter.contains(drm.CrtcId.from(10), &resources));
    try std.testing.expect(!filter.contains(drm.CrtcId.from(99), &resources));

    const filtered = try resources.filterCrtcs(filter, std.testing.allocator);
    defer std.testing.allocator.free(filtered);
    try std.testing.expectEqualSlices(
        drm.CrtcId,
        &.{ drm.CrtcId.from(20), drm.CrtcId.from(30) },
        filtered,
    );

    const filtered_via_filter = try filter.crtcs(&resources, std.testing.allocator);
    defer std.testing.allocator.free(filtered_via_filter);
    try std.testing.expectEqualSlices(drm.CrtcId, filtered, filtered_via_filter);

    const none = try resources.filterCrtcs(.{ .mask = 0 }, std.testing.allocator);
    defer std.testing.allocator.free(none);
    try std.testing.expectEqual(@as(usize, 0), none.len);

    const all = try resources.filterCrtcs(
        .{ .mask = std.math.maxInt(u32) },
        std.testing.allocator,
    );
    defer std.testing.allocator.free(all);
    try std.testing.expectEqualSlices(drm.CrtcId, &crtc_storage, all);
}

test "Connector.possibleCrtcs queries encoders" {
    var dev = drm.Device{ .fd = -1 };
    var encoders = [_]drm.EncoderId{drm.EncoderId.from(7)};
    var modes: [0]drm.Mode = .{};
    var conn = drm.Connector{
        .id = drm.ConnectorId.from(1),
        .encoder_id = drm.EncoderId.from(7),
        .connector_type = .hdmi_a,
        .connector_type_id = 1,
        .connection = .connected,
        .mm_width = 0,
        .mm_height = 0,
        .subpixel = .unknown,
        .modes = &modes,
        .encoders = &encoders,
        .props = drm.PropertySet.empty,
    };

    // With an encoder present, the encoder ioctl is attempted and fails on
    // the closed device.
    try std.testing.expectError(error.DeviceClosed, conn.possibleCrtcs(&dev));

    // With no encoders there is nothing to query, which is distinct from a
    // present encoder whose possible_crtcs mask happens to be zero.
    conn.encoders = &.{};
    try std.testing.expectEqual(@as(?u32, null), try conn.possibleCrtcs(&dev));

    const resources = drm.Resources{
        .fbs = &.{},
        .crtcs = &.{},
        .connectors = &.{},
        .encoders = &.{},
        .min_width = 0,
        .max_width = 0,
        .min_height = 0,
        .max_height = 0,
    };
    const crtcs = try conn.possibleCrtcIds(&dev, &resources, std.testing.allocator);
    defer std.testing.allocator.free(crtcs);
    try std.testing.expectEqual(@as(usize, 0), crtcs.len);
}

test "lease.getResources propagates closed-device errors" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(
        error.DeviceClosed,
        drm.lease.getResources(&dev, std.testing.allocator),
    );
}
