//! Legacy vblank waiting (`DRM_IOCTL_WAIT_VBLANK`).

const std = @import("std");
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;

pub const Flags = packed struct(u32) {
    /// Return a vblank event instead of blocking.
    event: bool = false,
    /// If the requested sequence was missed, wait for the next vblank.
    next_on_miss: bool = false,
    _: u30 = 0,
};

pub const Target = union(enum) {
    absolute: u32,
    relative: u32,
};

pub const Reply = struct {
    sequence: u32,
    tv_sec: i64,
    tv_usec: i64,
};

/// Wait for a vblank on `crtc_index`. Returns the vblank reply. When
/// `flags.event` is set the ioctl queues an event and the reply may be empty.
pub fn wait(
    device: *Device,
    crtc_index: u32,
    target: Target,
    flags: Flags,
    user_data: u64,
) !Reply {
    if (crtc_index >= 32) return error.InvalidArgument;

    const target_bits: u32 = switch (target) {
        .absolute => 0,
        .relative => 1,
    };
    const sequence = switch (target) {
        .absolute => |seq| seq,
        .relative => |seq| seq,
    };
    const flags_bits: u32 =
        (if (flags.event) @as(u32, @intCast(uapi._DRM_VBLANK_EVENT)) else 0) |
        (if (flags.next_on_miss) @as(u32, @intCast(uapi._DRM_VBLANK_NEXTONMISS)) else 0);
    const crtc_bits = (crtc_index << 1) & @as(u32, @intCast(uapi._DRM_VBLANK_HIGH_CRTC_MASK));

    var args: uapi.union_drm_wait_vblank = undefined;
    args.request = .{
        .type = target_bits | flags_bits | crtc_bits,
        .sequence = sequence,
        .signal = @intCast(user_data),
    };

    try device.ioctl(uapi.DRM_IOCTL_WAIT_VBLANK, &args);

    return .{
        .sequence = args.reply.sequence,
        .tv_sec = args.reply.tval_sec,
        .tv_usec = args.reply.tval_usec,
    };
}
