const std = @import("std");
const drm = @import("drm");

test "mode refresh calculation" {
    var mode = drm.Mode{ .info = std.mem.zeroes(drm.uapi.struct_drm_mode_modeinfo) };
    mode.info.clock = 148500;
    mode.info.htotal = 2200;
    mode.info.vtotal = 1125;
    try std.testing.expectEqual(@as(u32, 60_000), mode.refreshMilliHz());
}

test "mode name is NUL terminated" {
    var mode = drm.Mode{ .info = std.mem.zeroes(drm.uapi.struct_drm_mode_modeinfo) };
    @memcpy(mode.info.name[0..9], "1920x1080");
    try std.testing.expectEqualStrings("1920x1080", mode.name());
}
