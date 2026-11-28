//! Smoke test: consume drm-zig as an external package dependency.

const std = @import("std");
const drm = @import("drm");

pub fn main(_: std.process.Init) !void {
    std.debug.print(
        "drm-zig {s}\n  Device: {s}\n  XRGB8888: 0x{x:0>8}\n  MOD_LINEAR: {d}\n",
        .{
            drm.version,
            @typeName(drm.Device),
            drm.fourcc.XRGB8888,
            drm.fourcc.MOD_LINEAR,
        },
    );
}
