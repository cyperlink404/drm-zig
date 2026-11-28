const std = @import("std");
const drm = @import("drm");

test "fourcc packing" {
    try std.testing.expectEqual(@as(u32, 0x34325258), drm.fourcc.XRGB8888);
    try std.testing.expectEqualStrings("XR24", std.mem.asBytes(&drm.fourcc.XRGB8888)[0..4]);
}

test "modifier encoding" {
    try std.testing.expectEqual(@as(u64, 0), drm.fourcc.MOD_LINEAR);
    try std.testing.expectEqual(
        @as(u64, 1 << 56),
        drm.fourcc.modifier(drm.fourcc.MOD_VENDOR_INTEL, 0),
    );
    try std.testing.expectEqual(@as(u64, (1 << 56) - 1), drm.fourcc.MOD_INVALID);
}
