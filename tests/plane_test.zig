const std = @import("std");
const drm = @import("drm");

const Header = drm.uapi.struct_drm_format_modifier_blob;
const RawModifier = drm.uapi.struct_drm_format_modifier;

test "parse IN_FORMATS blob" {
    const formats = [_]u32{ drm.fourcc.XRGB8888, drm.fourcc.NV12 };
    const modifiers = [_]RawModifier{.{
        .formats = 0b11,
        .offset = 0,
        .modifier = drm.fourcc.MOD_LINEAR,
    }};

    const formats_offset: usize = @sizeOf(Header);
    const modifiers_offset: usize = formats_offset + @sizeOf(@TypeOf(formats));
    const total: usize = modifiers_offset + @sizeOf(@TypeOf(modifiers));

    const header = Header{
        .version = 1,
        .count_formats = formats.len,
        .formats_offset = @intCast(formats_offset),
        .count_modifiers = modifiers.len,
        .modifiers_offset = @intCast(modifiers_offset),
    };

    var blob: [total]u8 = undefined;
    @memcpy(blob[0..@sizeOf(Header)], std.mem.asBytes(&header));
    @memcpy(
        blob[formats_offset..][0..@sizeOf(@TypeOf(formats))],
        std.mem.asBytes(&formats),
    );
    @memcpy(
        blob[modifiers_offset..][0..@sizeOf(@TypeOf(modifiers))],
        std.mem.asBytes(&modifiers),
    );

    const table = try drm.plane.parseInFormats(&blob, std.testing.allocator);
    defer std.testing.allocator.free(table);

    try std.testing.expectEqual(@as(usize, 2), table.len);
    try std.testing.expectEqual(drm.fourcc.XRGB8888, table[0].format);
    try std.testing.expectEqual(drm.fourcc.MOD_LINEAR, table[0].modifier);
    try std.testing.expectEqual(drm.fourcc.NV12, table[1].format);
    try std.testing.expectEqual(drm.fourcc.MOD_LINEAR, table[1].modifier);
    try std.testing.expect(drm.plane.supportsFormatModifier(
        table,
        drm.fourcc.NV12,
        drm.fourcc.MOD_LINEAR,
    ));
}

test "reject unsupported IN_FORMATS version" {
    var blob: [@sizeOf(Header)]u8 = undefined;
    const header = Header{
        .version = 2,
        .count_formats = 0,
        .formats_offset = @sizeOf(Header),
        .count_modifiers = 0,
        .modifiers_offset = @sizeOf(Header),
    };
    @memcpy(&blob, std.mem.asBytes(&header));

    try std.testing.expectError(
        error.UnsupportedFormatsBlob,
        drm.plane.parseInFormats(&blob, std.testing.allocator),
    );
}

test "reject truncated IN_FORMATS blob" {
    var blob: [4]u8 = undefined;
    try std.testing.expectError(
        error.InvalidFormatsBlob,
        drm.plane.parseInFormats(&blob, std.testing.allocator),
    );
}
