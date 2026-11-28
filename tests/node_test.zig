const std = @import("std");
const drm = @import("drm");

test "classify DRM node names" {
    try std.testing.expectEqual(drm.NodeType.primary, drm.node.typeFromName("card0").?);
    try std.testing.expectEqual(drm.NodeType.control, drm.node.typeFromName("controlD64").?);
    try std.testing.expectEqual(drm.NodeType.render, drm.node.typeFromName("renderD128").?);
    try std.testing.expect(drm.node.typeFromName("by-path") == null);
    try std.testing.expectEqualStrings("render", drm.NodeType.render.label());
}

test "statPath reports device numbers" {
    const dev_null = try drm.node.statPath("/dev/null");
    _ = dev_null;

    // Regular files have no device node, so their rdev is zero.
    const exe = try drm.node.statPath("/proc/self/exe");
    try std.testing.expectEqual(@as(u32, 0), exe.rdev_major);
    try std.testing.expectEqual(@as(u32, 0), exe.rdev_minor);

    try std.testing.expectError(
        error.FileNotFound,
        drm.node.statPath("/nonexistent/drm-node"),
    );
}

test "parse DRM sysfs uevent" {
    const data =
        \\DRIVER=amdgpu
        \\PCI_CLASS=30000
        \\PCI_ID=1002:73BF
        \\PCI_SUBSYS_ID=1002:0E3A
        \\PCI_SLOT_NAME=0000:03:00.0
        \\MODALIAS=pci:v00001002d000073BF
        \\
    ;

    var uevent = try drm.node.parseUevent(data, std.testing.allocator);
    defer uevent.deinit(std.testing.allocator);

    try std.testing.expectEqual(drm.BusType.pci, uevent.bus_type);
    try std.testing.expectEqualStrings("amdgpu", uevent.driver.?);
    try std.testing.expectEqualStrings("0000:03:00.0", uevent.bus_id.?);
    try std.testing.expectEqual(@as(u32, 0x1002), uevent.vendor_id.?);
    try std.testing.expectEqual(@as(u32, 0x73bf), uevent.device_id.?);
    try std.testing.expectEqual(@as(u32, 0x1002), uevent.subsystem_vendor_id.?);
    try std.testing.expectEqual(@as(u32, 0x0e3a), uevent.subsystem_device_id.?);
}

test "parse platform uevent compatible string" {
    const data =
        \\OF_NAME=vop
        \\OF_COMPATIBLE_0=rockchip,rk3399-vop
        \\OF_COMPATIBLE_N=1
        \\DRIVER=rockchip
        \\
    ;

    var uevent = try drm.node.parseUevent(data, std.testing.allocator);
    defer uevent.deinit(std.testing.allocator);

    try std.testing.expectEqual(drm.BusType.platform, uevent.bus_type);
    try std.testing.expectEqualStrings("rockchip,rk3399-vop", uevent.compatible.?);
    try std.testing.expectEqualStrings("rockchip", uevent.driver.?);
}
