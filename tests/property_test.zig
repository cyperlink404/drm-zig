const std = @import("std");
const drm = @import("drm");

fn makeProperty(
    id: u32,
    name: []const u8,
    flags: drm.PropertyFlags,
    values: []u64,
    enums: []drm.property.EnumValue,
) drm.Property {
    std.debug.assert(name.len <= 32);
    var name_buf: [32]u8 = @splat(0);
    @memcpy(name_buf[0..name.len], name);
    return .{
        .id = drm.PropertyId.from(id),
        .flags = flags,
        .value = 0,
        .name_buf = name_buf,
        .name_len = @intCast(name.len),
        .values = values,
        .enums = enums,
    };
}

test "property flags match the UAPI" {
    try std.testing.expectEqual(
        @as(u32, 1 << 4),
        @as(u32, @bitCast(drm.PropertyFlags{ .blob = true })),
    );
    try std.testing.expectEqual(
        @as(u32, 1 << 31),
        @as(u32, @bitCast(drm.PropertyFlags{ .atomic = true })),
    );
    try std.testing.expectEqual(@as(u32, 0x8000001e), @as(u32, @bitCast(drm.PropertyFlags{
        .range = true,
        .immutable = true,
        .enumerated = true,
        .blob = true,
        .atomic = true,
    })));
}

test "property typed accessors" {
    var range_values = [_]u64{ 1, 100 };
    var enums: [0]drm.property.EnumValue = .{};
    var prop = drm.Property{
        .id = drm.PropertyId.from(1),
        .flags = .{ .range = true },
        .value = 42,
        .name_buf = @as([32]u8, @splat(0)),
        .name_len = 0,
        .values = &range_values,
        .enums = &enums,
    };

    try std.testing.expect(prop.asBool());
    try std.testing.expectEqual(@as(u64, 42), prop.asU64());
    try std.testing.expectEqual(@as(i64, 42), prop.asI64());
    try std.testing.expectEqual(@as(u32, 42), prop.asObjectId());
    try std.testing.expectEqual(@as(u64, 1), prop.range().?.min);
    try std.testing.expectEqual(@as(u64, 100), prop.range().?.max);
    try std.testing.expect(prop.asEnumName() == null);
}

test "subpixel labels" {
    try std.testing.expectEqualStrings("unknown", drm.SubPixel.unknown.label());
    try std.testing.expectEqualStrings("horizontal-rgb", drm.SubPixel.horizontal_rgb.label());
    try std.testing.expectEqualStrings("horizontal-bgr", drm.SubPixel.horizontal_bgr.label());
    try std.testing.expectEqualStrings("vertical-rgb", drm.SubPixel.vertical_rgb.label());
    try std.testing.expectEqualStrings("vertical-bgr", drm.SubPixel.vertical_bgr.label());
    try std.testing.expectEqualStrings("none", drm.SubPixel.none.label());
    try std.testing.expectEqualStrings("unknown", @as(drm.SubPixel, @fromBackingInt(99)).label());
}

test "property kind and kindName" {
    var bool_values = [_]u64{ 0, 1 };
    var range_values = [_]u64{ 0, 100 };
    var no_values = [_]u64{};
    var no_enums = [_]drm.property.EnumValue{};

    const cases = [_]struct {
        flags: drm.PropertyFlags,
        values: []u64,
        kind: drm.Property.Kind,
        name: []const u8,
    }{
        .{ .flags = .{ .range = true }, .values = &bool_values, .kind = .boolean, .name = "boolean" },
        .{ .flags = .{ .range = true }, .values = &range_values, .kind = .unsigned_range, .name = "unsigned-range" },
        .{ .flags = .{ .signed_range = true }, .values = &range_values, .kind = .signed_range, .name = "signed-range" },
        .{ .flags = .{ .enumerated = true }, .values = &no_values, .kind = .enum_value, .name = "enum" },
        .{ .flags = .{ .bitmask = true }, .values = &no_values, .kind = .bitmask, .name = "bitmask" },
        .{ .flags = .{ .blob = true }, .values = &no_values, .kind = .blob, .name = "blob" },
        .{ .flags = .{ .object = true }, .values = &no_values, .kind = .object, .name = "object" },
        .{ .flags = .{}, .values = &no_values, .kind = .raw, .name = "raw" },
    };

    for (cases) |case| {
        const prop = makeProperty(1, "TEST", case.flags, case.values, &no_enums);
        try std.testing.expectEqual(case.kind, prop.kind());
        try std.testing.expectEqualStrings(case.name, prop.kindName());
    }
}

test "property set count and iterator" {
    var no_values = [_]u64{};
    var no_enums = [_]drm.property.EnumValue{};
    var props = [_]drm.Property{
        makeProperty(1, "ACTIVE", .{}, &no_values, &no_enums),
        makeProperty(2, "CRTC_ID", .{}, &no_values, &no_enums),
    };
    const set = drm.PropertySet{ .props = &props };

    try std.testing.expectEqual(@as(usize, 2), set.count());

    var iterator = set.iterator();
    var count: usize = 0;
    while (iterator.next()) |prop| {
        try std.testing.expectEqual(props[count].id.value(), prop.id.value());
        count += 1;
    }
    try std.testing.expectEqual(@as(usize, 2), count);
    try std.testing.expect(iterator.next() == null);

    try std.testing.expectEqual(@as(usize, 0), drm.PropertySet.empty.count());
    var empty_iterator = drm.PropertySet.empty.iterator();
    try std.testing.expect(empty_iterator.next() == null);
}

test "property set require returns a property or MissingProperty" {
    var no_values = [_]u64{};
    var no_enums = [_]drm.property.EnumValue{};
    var props = [_]drm.Property{
        makeProperty(7, "ACTIVE", .{}, &no_values, &no_enums),
    };
    const set = drm.PropertySet{ .props = &props };

    const active = try set.require("ACTIVE");
    try std.testing.expectEqual(@as(u32, 7), active.id.value());
    try std.testing.expectError(error.MissingProperty, set.require("MISSING"));
}

test "property set indexByName borrows names" {
    var no_values = [_]u64{};
    var no_enums = [_]drm.property.EnumValue{};
    var props = [_]drm.Property{
        makeProperty(7, "ACTIVE", .{}, &no_values, &no_enums),
        makeProperty(9, "CRTC_ID", .{}, &no_values, &no_enums),
    };
    const set = drm.PropertySet{ .props = &props };

    var index = try set.indexByName(std.testing.allocator);
    defer index.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(usize, 2), index.count());
    try std.testing.expectEqual(@as(u32, 7), index.get("ACTIVE").?.value());
    try std.testing.expectEqual(@as(u32, 9), index.get("CRTC_ID").?.value());
    try std.testing.expect(index.get("MISSING") == null);

    // Keys are borrowed from the property set rather than duplicated.
    try std.testing.expectEqual(
        @intFromPtr(&props[0].name_buf),
        @intFromPtr(index.getKey("ACTIVE").?.ptr),
    );
}
