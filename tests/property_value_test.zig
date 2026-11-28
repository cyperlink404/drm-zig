const std = @import("std");
const drm = @import("drm");

const property_value = drm.property_value;

fn makeProperty(
    flags: drm.PropertyFlags,
    value: u64,
    values: []u64,
    enums: []drm.property.EnumValue,
    name_buf: *[32]u8,
) drm.Property {
    return .{
        .id = drm.PropertyId.from(1),
        .flags = flags,
        .value = value,
        .name_buf = name_buf.*,
        .name_len = 0,
        .values = values,
        .enums = enums,
    };
}

fn makeEnum(value: u64, name: []const u8) drm.property.EnumValue {
    std.debug.assert(name.len <= 32);
    var name_buf: [32]u8 = @splat(0);
    @memcpy(name_buf[0..name.len], name);
    return .{
        .value = value,
        .name_buf = name_buf,
        .name_len = @intCast(name.len),
    };
}

test "blob property maps to a BlobId" {
    var values = [_]u64{};
    var enums = [_]drm.property.EnumValue{};
    var name_buf: [32]u8 = @splat(0);
    var prop = makeProperty(.{ .blob = true }, 7, &values, &enums, &name_buf);

    // fromProperty only takes the property; no allocator is involved.
    const value = property_value.fromProperty(&prop);

    try std.testing.expectEqual(
        property_value.Value{ .blob = drm.BlobId.from(7) },
        value,
    );
    try std.testing.expectEqual(@as(u32, 7), value.blob.value());
    try std.testing.expect(property_value.asBool(value) == null);
}

test "object property maps to a raw object id" {
    var values = [_]u64{};
    var enums = [_]drm.property.EnumValue{};
    var name_buf: [32]u8 = @splat(0);
    var prop = makeProperty(.{ .object = true }, 9, &values, &enums, &name_buf);

    const value = property_value.fromProperty(&prop);

    try std.testing.expectEqual(property_value.Value{ .object = 9 }, value);
    try std.testing.expectEqual(@as(u32, 9), value.object);
    try std.testing.expectEqual(@as(u64, 9), property_value.asU64(value).?);
}

test "signed_range property maps to a signed value" {
    var values = [_]u64{};
    var enums = [_]drm.property.EnumValue{};
    var name_buf: [32]u8 = @splat(0);
    const negative_raw: u64 = @bitCast(@as(i64, -5));
    var prop = makeProperty(.{ .signed_range = true }, negative_raw, &values, &enums, &name_buf);

    const value = property_value.fromProperty(&prop);

    try std.testing.expectEqual(property_value.Value{ .signed = -5 }, value);
    try std.testing.expectEqual(@as(i64, -5), property_value.asI64(value).?);
    try std.testing.expect(property_value.asU64(value) == null);
}

test "range property maps to an unsigned value" {
    var values = [_]u64{ 1, 100 };
    var enums = [_]drm.property.EnumValue{};
    var name_buf: [32]u8 = @splat(0);
    var prop = makeProperty(.{ .range = true }, 42, &values, &enums, &name_buf);

    const value = property_value.fromProperty(&prop);

    try std.testing.expectEqual(property_value.Value{ .unsigned = 42 }, value);
    try std.testing.expectEqual(@as(u64, 42), property_value.asU64(value).?);
    try std.testing.expectEqual(@as(i64, 42), property_value.asI64(value).?);
}

test "0..1 range follows the DRM boolean convention" {
    var values = [_]u64{ 0, 1 };
    var enums = [_]drm.property.EnumValue{};
    var name_buf: [32]u8 = @splat(0);
    var prop = makeProperty(.{ .range = true }, 1, &values, &enums, &name_buf);

    try std.testing.expectEqual(
        property_value.Value{ .boolean = true },
        property_value.fromProperty(&prop),
    );

    prop.value = 0;
    try std.testing.expectEqual(
        property_value.Value{ .boolean = false },
        property_value.fromProperty(&prop),
    );
}

test "bitmask property maps to a bitmask value" {
    var values = [_]u64{};
    var enums = [_]drm.property.EnumValue{};
    var name_buf: [32]u8 = @splat(0);
    var prop = makeProperty(.{ .bitmask = true }, 0x5, &values, &enums, &name_buf);

    try std.testing.expectEqual(
        property_value.Value{ .bitmask = 0x5 },
        property_value.fromProperty(&prop),
    );
}

test "enumerated property carries value and symbolic name" {
    var values = [_]u64{};
    var enums = [_]drm.property.EnumValue{
        makeEnum(0, "Off"),
        makeEnum(2, "On"),
    };
    var name_buf: [32]u8 = @splat(0);
    var prop = makeProperty(.{ .enumerated = true }, 2, &values, &enums, &name_buf);

    const value = property_value.fromProperty(&prop);
    switch (value) {
        .enumerated => |enum_value| {
            try std.testing.expectEqual(@as(u64, 2), enum_value.value);
            try std.testing.expectEqualStrings("On", enum_value.name.?);
        },
        else => return error.ExpectedEnumerated,
    }

    prop.value = 3;
    const unknown = property_value.fromProperty(&prop);
    switch (unknown) {
        .enumerated => |enum_value| {
            try std.testing.expectEqual(@as(u64, 3), enum_value.value);
            try std.testing.expect(enum_value.name == null);
        },
        else => return error.ExpectedEnumerated,
    }
}

test "untyped immutable and pending properties use the boolean convention" {
    var values = [_]u64{};
    var enums = [_]drm.property.EnumValue{};
    var name_buf: [32]u8 = @splat(0);
    var prop = makeProperty(.{ .immutable = true }, 1, &values, &enums, &name_buf);

    try std.testing.expectEqual(
        property_value.Value{ .boolean = true },
        property_value.fromProperty(&prop),
    );

    prop.flags = .{ .pending = true };
    prop.value = 0;
    try std.testing.expectEqual(
        property_value.Value{ .boolean = false },
        property_value.fromProperty(&prop),
    );
}

test "unrecognized untyped property falls back to raw" {
    var values = [_]u64{};
    var enums = [_]drm.property.EnumValue{};
    var name_buf: [32]u8 = @splat(0);
    var prop = makeProperty(.{}, 0xdead_beef, &values, &enums, &name_buf);

    const value = property_value.fromProperty(&prop);

    try std.testing.expectEqual(property_value.Value{ .raw = 0xdead_beef }, value);
    try std.testing.expectEqual(@as(u64, 0xdead_beef), property_value.asU64(value).?);
}

test "value conversion helpers" {
    try std.testing.expectEqual(
        @as(?bool, true),
        property_value.asBool(.{ .boolean = true }),
    );
    try std.testing.expectEqual(
        @as(?bool, true),
        property_value.asBool(.{ .unsigned = 3 }),
    );
    try std.testing.expect(property_value.asBool(.{ .object = 3 }) == null);

    try std.testing.expectEqual(
        @as(?u64, 1),
        property_value.asU64(.{ .boolean = true }),
    );
    try std.testing.expectEqual(
        @as(?u64, 7),
        property_value.asU64(.{ .blob = drm.BlobId.from(7) }),
    );
    try std.testing.expect(property_value.asU64(.{ .signed = -1 }) == null);

    try std.testing.expectEqual(
        @as(?i64, -1),
        property_value.asI64(.{ .signed = -1 }),
    );
    try std.testing.expect(property_value.asI64(.{ .unsigned = std.math.maxInt(u64) }) == null);
}
