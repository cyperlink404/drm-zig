const std = @import("std");
const builtin = @import("builtin");
const drm = @import("drm");
const writeback = drm.writeback;

fn testConnector() writeback.Connector {
    return .{
        .id = drm.ConnectorId.from(42),
        .encoder_id = null,
        .connector_type = .writeback,
        .connector_type_id = 1,
        .connection = .disconnected,
        .mm_width = 0,
        .mm_height = 0,
        .subpixel = .unknown,
        .modes = &.{},
        .encoders = &.{},
        .props = .empty,
    };
}

test "parseFormatsBlob reads native-endian fourcc values" {
    const expected = [_]u32{ drm.fourcc.XRGB8888, drm.fourcc.ARGB8888 };
    var blob: [expected.len * @sizeOf(u32)]u8 = undefined;
    for (expected, 0..) |value, i| {
        std.mem.writeInt(
            u32,
            blob[i * @sizeOf(u32) ..][0..@sizeOf(u32)],
            value,
            builtin.cpu.arch.endian(),
        );
    }

    const parsed = try writeback.parseFormatsBlob(&blob, std.testing.allocator);
    defer std.testing.allocator.free(parsed);

    try std.testing.expectEqualSlices(u32, &expected, parsed);
}

test "parseFormatsBlob accepts an empty blob" {
    const parsed = try writeback.parseFormatsBlob("", std.testing.allocator);
    defer std.testing.allocator.free(parsed);

    try std.testing.expectEqual(@as(usize, 0), parsed.len);
}

test "parseFormatsBlob rejects a blob with a partial fourcc" {
    try std.testing.expectError(
        error.InvalidFormatsBlob,
        writeback.parseFormatsBlob(&[_]u8{ 0x00, 0x01, 0x02 }, std.testing.allocator),
    );
}

test "formats returns an empty slice when the property is absent" {
    var dev = writeback.Device{ .fd = -1 };
    const connector = testConnector();

    const parsed = try writeback.formats(&connector, &dev, std.testing.allocator);
    defer std.testing.allocator.free(parsed);

    try std.testing.expectEqual(@as(usize, 0), parsed.len);
}

test "enable reports invalid devices" {
    var dev = writeback.Device{ .fd = -1 };
    try std.testing.expectError(error.DeviceClosed, writeback.enable(&dev));
}

test "setJob requires the writeback properties" {
    var connector = testConnector();
    var request = writeback.AtomicRequest.init(std.testing.allocator);
    defer request.deinit();

    var fence: i32 = -1;
    try std.testing.expectError(
        error.MissingProperty,
        writeback.setJob(&request, &connector, drm.FramebufferId.from(1), &fence),
    );
}
