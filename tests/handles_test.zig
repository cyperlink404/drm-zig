const std = @import("std");
const drm = @import("drm");

test "typed ids preserve raw values" {
    try std.testing.expectEqual(@as(u32, 42), drm.ConnectorId.from(42).value());
    try std.testing.expectEqual(@as(u32, 43), drm.CrtcId.from(43).value());
    try std.testing.expectEqual(@as(u32, 44), drm.PlaneId.from(44).value());
    try std.testing.expectEqual(@as(u32, 45), drm.FramebufferId.from(45).value());
    try std.testing.expectEqual(@as(u32, 46), drm.PropertyId.from(46).value());
}

test "ObjectId carries type and raw id" {
    const object = drm.ObjectId{ .crtc = drm.CrtcId.from(7) };
    try std.testing.expectEqual(@as(u32, 7), object.value());
    try std.testing.expectEqual(drm.types.ObjectType.crtc, object.objectType());
    try std.testing.expect(drm.ObjectId.eql(object, .{ .crtc = drm.CrtcId.from(7) }));
    try std.testing.expect(!drm.ObjectId.eql(object, .{ .plane = drm.PlaneId.from(7) }));
}
