const std = @import("std");
const drm = @import("drm");

// These tests are pure: they never touch /dev/dri or sysfs. They expect the
// library to expose `enumerate` as `drm.enumerate`, matching `drm.node`.

test "freeDevices accepts an empty allocated slice" {
    const devices = try std.testing.allocator.alloc(drm.DeviceInfo, 0);
    drm.enumerate.freeDevices(devices, std.testing.allocator);
}

test "freeDevices releases all owned device strings" {
    const allocator = std.testing.allocator;

    var info: drm.DeviceInfo = .{
        .node_path = try allocator.dupe(u8, "/dev/dri/card0"),
        .node_name = try allocator.dupe(u8, "card0"),
        .node_type = .primary,
        .bus_type = .pci,
    };
    errdefer info.deinit(allocator);

    info.driver = try allocator.dupe(u8, "test-driver");
    info.bus_id = try allocator.dupe(u8, "0000:00:02.0");
    info.vendor_id = 0x8086;
    info.device_id = 0x1234;
    info.primary_path = try allocator.dupe(u8, "/dev/dri/card0");
    info.control_path = try allocator.dupe(u8, "/dev/dri/controlD64");
    info.render_path = try allocator.dupe(u8, "/dev/dri/renderD128");

    const devices = try allocator.alloc(drm.DeviceInfo, 1);
    errdefer allocator.free(devices);
    devices[0] = info;

    drm.enumerate.freeDevices(devices, allocator);
}

test "primary node names are the enumeration candidates" {
    try std.testing.expectEqual(drm.NodeType.primary, drm.node.typeFromName("card0").?);
    try std.testing.expectEqual(drm.NodeType.primary, drm.node.typeFromName("card12").?);

    try std.testing.expectEqual(drm.NodeType.render, drm.node.typeFromName("renderD128").?);
    try std.testing.expectEqual(drm.NodeType.control, drm.node.typeFromName("controlD64").?);
    try std.testing.expectEqual(@as(?drm.NodeType, null), drm.node.typeFromName("by-path"));
}
