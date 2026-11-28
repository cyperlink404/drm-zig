const std = @import("std");
const drm = @import("drm");

const format_names = drm.format_names;
const fourcc = drm.fourcc;

fn expectFormatName(format: u32, expected: []const u8) !void {
    const name = format_names.formatName(format);
    try std.testing.expectEqualStrings(expected, name.slice());
}

test "formatName names common formats" {
    try expectFormatName(fourcc.XRGB8888, "XR24");
    try expectFormatName(fourcc.C8, "C8");
    try expectFormatName(fourcc.ARGB8888, "AR24");
}

test "formatName appends the big-endian suffix" {
    try expectFormatName(fourcc.ARGB8888 | fourcc.BIG_ENDIAN, "AR24_BE");
}

test "formatName handles the invalid format" {
    try expectFormatName(fourcc.INVALID, "INVALID");
}

test "modifierVendor extracts the vendor id" {
    try std.testing.expectEqual(
        @as(u8, fourcc.MOD_VENDOR_INTEL),
        format_names.modifierVendor(fourcc.modifier(fourcc.MOD_VENDOR_INTEL, 42)),
    );
    try std.testing.expectEqual(
        @as(u8, fourcc.MOD_VENDOR_APPLE),
        format_names.modifierVendor(fourcc.MOD_APPLE_GPU_TILED),
    );
    try std.testing.expectEqual(@as(u8, 0), format_names.modifierVendor(fourcc.MOD_LINEAR));
}

test "modifierVendorName maps known vendors" {
    try std.testing.expectEqualStrings("NONE", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_NONE)));
    try std.testing.expectEqualStrings("INTEL", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_INTEL)));
    try std.testing.expectEqualStrings("AMD", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_AMD)));
    try std.testing.expectEqualStrings("NVIDIA", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_NVIDIA)));
    try std.testing.expectEqualStrings("SAMSUNG", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_SAMSUNG)));
    try std.testing.expectEqualStrings("QCOM", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_QCOM)));
    try std.testing.expectEqualStrings("VIVANTE", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_VIVANTE)));
    try std.testing.expectEqualStrings("BROADCOM", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_BROADCOM)));
    try std.testing.expectEqualStrings("ARM", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_ARM)));
    try std.testing.expectEqualStrings("ALLWINNER", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_ALLWINNER)));
    try std.testing.expectEqualStrings("AMLOGIC", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_AMLOGIC)));
    try std.testing.expectEqualStrings("MTK", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_MTK)));
    try std.testing.expectEqualStrings("APPLE", format_names.modifierVendorName(@intCast(fourcc.MOD_VENDOR_APPLE)));
    try std.testing.expectEqualStrings("UNKNOWN", format_names.modifierVendorName(0xff));
}

test "modifierName names special and generated modifiers" {
    try std.testing.expectEqualStrings("LINEAR", format_names.modifierName(fourcc.MOD_LINEAR).?);
    try std.testing.expectEqualStrings("INVALID", format_names.modifierName(fourcc.MOD_INVALID).?);
    try std.testing.expectEqualStrings(
        "SAMSUNG_64_32_TILE",
        format_names.modifierName(fourcc.MOD_SAMSUNG_64_32_TILE).?,
    );
    try std.testing.expectEqualStrings(
        "APPLE_GPU_TILED_COMPRESSED",
        format_names.modifierName(fourcc.MOD_APPLE_GPU_TILED_COMPRESSED).?,
    );
    try std.testing.expectEqual(
        @as(?[]const u8, null),
        format_names.modifierName(fourcc.modifier(fourcc.MOD_VENDOR_INTEL, 7)),
    );
}
