//! KMS CRTCs.

const std = @import("std");
const posix = std.posix;
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const atomic = @import("./atomic.zig");
const PropertySet = @import("./property.zig").PropertySet;
const Mode = @import("./mode.zig").Mode;
const types = @import("../types.zig");
const handles = @import("../handles.zig");

pub const Crtc = struct {
    id: handles.CrtcId,
    fb_id: ?handles.FramebufferId,
    x: u32,
    y: u32,
    gamma_size: u32,
    mode: ?Mode,
    props: PropertySet,

    pub fn deinit(self: *Crtc, allocator: std.mem.Allocator) void {
        self.props.deinit(allocator);
        self.* = undefined;
    }

    pub fn get(device: *Device, id: handles.CrtcId, allocator: std.mem.Allocator) !Crtc {
        var crtc: uapi.struct_drm_mode_crtc = .{ .crtc_id = id.value() };
        try device.ioctl(uapi.DRM_IOCTL_MODE_GETCRTC, &crtc);

        var props = try PropertySet.fetch(device, .{ .crtc = id }, allocator);
        errdefer props.deinit(allocator);

        return .{
            .id = id,
            .fb_id = if (crtc.fb_id == 0)
                null
            else
                handles.FramebufferId.from(crtc.fb_id),
            .x = crtc.x,
            .y = crtc.y,
            .gamma_size = crtc.gamma_size,
            .mode = if (crtc.mode_valid != 0) Mode{ .info = crtc.mode } else null,
            .props = props,
        };
    }

    pub fn active(self: Crtc) bool {
        const value = self.props.getValue("ACTIVE") orelse return self.mode != null;
        return value != 0;
    }

    /// Set this CRTC's `OUT_FENCE_PTR` property on an atomic request. The
    /// output fd is written by the kernel during the commit; the pointer and
    /// the resulting fd remain owned by the caller.
    pub fn setOutFence(
        self: *const Crtc,
        request: *atomic.Request,
        out_fd: *i32,
    ) !void {
        const prop = try self.props.require("OUT_FENCE_PTR");
        try request.set(.{ .crtc = self.id }, prop.id, atomic.outFencePtr(out_fd));
    }
};

pub const Sequence = struct {
    sequence: u64,
    sequence_ns: i64,
    active: bool,
};

/// Query the current CRTC sequence number and timestamp.
pub fn getSequence(device: *Device, crtc_id: handles.CrtcId) !Sequence {
    var args: uapi.struct_drm_crtc_get_sequence = .{ .crtc_id = crtc_id.value() };
    try device.ioctl(uapi.DRM_IOCTL_CRTC_GET_SEQUENCE, &args);
    return .{
        .sequence = args.sequence,
        .sequence_ns = args.sequence_ns,
        .active = args.active != 0,
    };
}

/// Queue a CRTC sequence event. The event is delivered through the normal DRM
/// event queue and carries `user_data`.
pub fn queueSequence(
    device: *Device,
    crtc_id: handles.CrtcId,
    sequence: u64,
    user_data: u64,
) !void {
    var args: uapi.struct_drm_crtc_queue_sequence = .{
        .crtc_id = crtc_id.value(),
        .sequence = sequence,
        .user_data = user_data,
    };
    try device.ioctl(uapi.DRM_IOCTL_CRTC_QUEUE_SEQUENCE, &args);
}

pub const Gamma = struct {
    red: []u16,
    green: []u16,
    blue: []u16,

    pub fn deinit(self: *Gamma, allocator: std.mem.Allocator) void {
        allocator.free(self.red);
        allocator.free(self.green);
        allocator.free(self.blue);
        self.* = undefined;
    }
};

/// Read the CRTC gamma ramp into newly allocated arrays.
pub fn getGamma(device: *Device, crtc_id: handles.CrtcId, allocator: std.mem.Allocator) !Gamma {
    var crtc: uapi.struct_drm_mode_crtc = .{ .crtc_id = crtc_id.value() };
    try device.ioctl(uapi.DRM_IOCTL_MODE_GETCRTC, &crtc);

    const size: usize = crtc.gamma_size;
    const red = try allocator.alloc(u16, size);
    errdefer allocator.free(red);
    const green = try allocator.alloc(u16, size);
    errdefer allocator.free(green);
    const blue = try allocator.alloc(u16, size);
    errdefer allocator.free(blue);

    if (size > 0) {
        var lut: uapi.struct_drm_mode_crtc_lut = .{
            .crtc_id = crtc_id.value(),
            .gamma_size = crtc.gamma_size,
            .red = @intFromPtr(red.ptr),
            .green = @intFromPtr(green.ptr),
            .blue = @intFromPtr(blue.ptr),
        };
        try device.ioctl(uapi.DRM_IOCTL_MODE_GETGAMMA, &lut);
    }

    return .{ .red = red, .green = green, .blue = blue };
}

/// Set the CRTC gamma ramp. All three arrays must have the same length.
pub fn setGamma(
    device: *Device,
    crtc_id: handles.CrtcId,
    red: []const u16,
    green: []const u16,
    blue: []const u16,
) !void {
    if (red.len != green.len or red.len != blue.len) return error.InvalidArgument;
    if (red.len == 0) return;

    var lut: uapi.struct_drm_mode_crtc_lut = .{
        .crtc_id = crtc_id.value(),
        .gamma_size = std.math.cast(u32, red.len) orelse return error.InvalidArgument,
        .red = @intFromPtr(red.ptr),
        .green = @intFromPtr(green.ptr),
        .blue = @intFromPtr(blue.ptr),
    };
    try device.ioctl(uapi.DRM_IOCTL_MODE_SETGAMMA, &lut);
}
