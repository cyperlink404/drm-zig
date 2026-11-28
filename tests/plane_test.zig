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

test "Plane.setInFence sets IN_FENCE_FD" {
    var atom = drm.AtomicRequest.init(std.testing.allocator);
    defer atom.deinit();

    var props = [_]drm.Property{makeProperty(42, "IN_FENCE_FD")};
    var formats = [_]u32{};
    const plane = drm.Plane{
        .id = drm.PlaneId.from(5),
        .crtc_id = null,
        .fb_id = null,
        .possible_crtcs = 0,
        .formats = &formats,
        .props = .{ .props = &props },
    };

    try plane.setInFence(&atom, 7);
    try std.testing.expectEqual(
        drm.atomic.inFenceFd(7),
        atom.get(.{ .plane = plane.id }, drm.PropertyId.from(42)).?,
    );
}

test "Plane.setInFence requires the property" {
    var atom = drm.AtomicRequest.init(std.testing.allocator);
    defer atom.deinit();

    var formats = [_]u32{};
    const plane = drm.Plane{
        .id = drm.PlaneId.from(5),
        .crtc_id = null,
        .fb_id = null,
        .possible_crtcs = 0,
        .formats = &formats,
        .props = drm.PropertySet.empty,
    };

    try std.testing.expectError(error.MissingProperty, plane.setInFence(&atom, 7));
}
