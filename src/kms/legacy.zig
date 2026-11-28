//! Legacy KMS modesetting ioctls.
//!
//! These helpers wrap the pre-atomic modesetting API (SETCRTC, SETPLANE and
//! PAGE_FLIP) plus the legacy connector/object property ioctls. New code should
//! prefer atomic commits; the legacy path remains useful for simple compositors
//! and for bring-up on older drivers.

const std = @import("std");
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const handles = @import("../handles.zig");

/// Flags for `pageFlip`. Bit values match `DRM_MODE_PAGE_FLIP_*`.
pub const PageFlipFlags = packed struct(u32) {
    event: bool = false,
    async: bool = false,
    _: u30 = 0,
};

/// Vblank target for `pageFlipTarget`.
pub const PageFlipTarget = union(enum) {
    /// Absolute vblank sequence number.
    absolute: u32,
    /// Vblank sequence number relative to the current one.
    relative: u32,
};

/// Set a CRTC mode with the legacy SETCRTC ioctl.
///
/// `connectors` lists the connectors to drive with this CRTC. Pass `mode =
/// null` to turn the CRTC off. The connector and mode data are only read for
/// the duration of the call.
pub fn setCrtc(
    device: *Device,
    crtc_id: handles.CrtcId,
    fb_id: handles.FramebufferId,
    x: u32,
    y: u32,
    connectors: []const handles.ConnectorId,
    mode: ?*const uapi.struct_drm_mode_modeinfo,
) !void {
    var crtc: uapi.struct_drm_mode_crtc = .{
        .set_connectors_ptr = if (connectors.len == 0) 0 else @intFromPtr(connectors.ptr),
        .count_connectors = std.math.cast(u32, connectors.len) orelse return error.InvalidArgument,
        .crtc_id = crtc_id.value(),
        .fb_id = fb_id.value(),
        .x = x,
        .y = y,
    };

    if (mode) |info| {
        crtc.mode_valid = 1;
        crtc.mode = info.*;
    }

    try device.ioctl(uapi.DRM_IOCTL_MODE_SETCRTC, &crtc);
}

/// Set a plane's CRTC, framebuffer and rectangle with the legacy SETPLANE ioctl.
///
/// Source coordinates are in 16.16 fixed point; destination coordinates and
/// dimensions are in pixels.
pub fn setPlane(
    device: *Device,
    plane_id: handles.PlaneId,
    crtc_id: handles.CrtcId,
    fb_id: handles.FramebufferId,
    flags: u32,
    crtc_x: i32,
    crtc_y: i32,
    crtc_w: u32,
    crtc_h: u32,
    src_x: u32,
    src_y: u32,
    src_w: u32,
    src_h: u32,
) !void {
    var plane: uapi.struct_drm_mode_set_plane = .{
        .plane_id = plane_id.value(),
        .crtc_id = crtc_id.value(),
        .fb_id = fb_id.value(),
        .flags = flags,
        .crtc_x = crtc_x,
        .crtc_y = crtc_y,
        .crtc_w = crtc_w,
        .crtc_h = crtc_h,
        .src_x = src_x,
        .src_y = src_y,
        .src_w = src_w,
        .src_h = src_h,
    };
    try device.ioctl(uapi.DRM_IOCTL_MODE_SETPLANE, &plane);
}

/// Queue a legacy page flip for `crtc_id`.
///
/// Set `flags.event` to receive a `DRM_EVENT_FLIP_COMPLETE` event carrying
/// `user_data`; set `flags.@"async"` to request an immediate (tearing) flip.
pub fn pageFlip(
    device: *Device,
    crtc_id: handles.CrtcId,
    fb_id: handles.FramebufferId,
    flags: PageFlipFlags,
    user_data: u64,
) !void {
    var raw_flags: u32 = 0;
    if (flags.event) raw_flags |= @intCast(uapi.DRM_MODE_PAGE_FLIP_EVENT);
    if (flags.async) raw_flags |= @intCast(uapi.DRM_MODE_PAGE_FLIP_ASYNC);

    var flip: uapi.struct_drm_mode_crtc_page_flip = .{
        .crtc_id = crtc_id.value(),
        .fb_id = fb_id.value(),
        .flags = raw_flags,
        .user_data = user_data,
    };
    try device.ioctl(uapi.DRM_IOCTL_MODE_PAGE_FLIP, &flip);
}

fn pageFlipTargetFlags(flags: PageFlipFlags, target: PageFlipTarget) u32 {
    var raw_flags: u32 = 0;
    if (flags.event) raw_flags |= @intCast(uapi.DRM_MODE_PAGE_FLIP_EVENT);
    if (flags.async) raw_flags |= @intCast(uapi.DRM_MODE_PAGE_FLIP_ASYNC);
    raw_flags |= switch (target) {
        .absolute => @intCast(uapi.DRM_MODE_PAGE_FLIP_TARGET_ABSOLUTE),
        .relative => @intCast(uapi.DRM_MODE_PAGE_FLIP_TARGET_RELATIVE),
    };
    return raw_flags;
}

/// Queue a legacy page flip targeting a specific vblank for `crtc_id`.
///
/// This uses the extended page-flip ioctl that carries a vblank `sequence`
/// derived from `target`. Set `flags.event` to receive a
/// `DRM_EVENT_FLIP_COMPLETE` event carrying `user_data`; set `flags.@"async"`
/// to request an immediate (tearing) flip.
pub fn pageFlipTarget(
    device: *Device,
    crtc_id: handles.CrtcId,
    fb_id: handles.FramebufferId,
    flags: PageFlipFlags,
    target: PageFlipTarget,
    user_data: u64,
) !void {
    var flip: uapi.struct_drm_mode_crtc_page_flip_target = .{
        .crtc_id = crtc_id.value(),
        .fb_id = fb_id.value(),
        .flags = pageFlipTargetFlags(flags, target),
        .sequence = switch (target) {
            inline else => |sequence| sequence,
        },
        .user_data = user_data,
    };
    try device.ioctl(uapi.DRM_IOCTL_MODE_PAGE_FLIP, &flip);
}

/// Set a connector property through the legacy SETPROPERTY ioctl.
///
/// This predates the generic object property API and only works for connector
/// properties. `value` is the raw property value (enum value, boolean as 0/1,
/// or object id).
pub fn setProperty(
    device: *Device,
    connector_id: handles.ConnectorId,
    prop_id: handles.PropertyId,
    value: u64,
) !void {
    var prop: uapi.struct_drm_mode_connector_set_property = .{
        .value = value,
        .prop_id = prop_id.value(),
        .connector_id = connector_id.value(),
    };
    try device.ioctl(uapi.DRM_IOCTL_MODE_SETPROPERTY, &prop);
}

/// Set a property on any mode object through the generic SETPROPERTY ioctl.
///
/// `value` is the raw property value (enum value, boolean as 0/1, or object
/// id). The object type is derived from `object`.
pub fn setObjectProperty(
    device: *Device,
    object: handles.ObjectId,
    prop_id: handles.PropertyId,
    value: u64,
) !void {
    var prop: uapi.struct_drm_mode_obj_set_property = .{
        .value = value,
        .prop_id = prop_id.value(),
        .obj_id = object.value(),
        .obj_type = object.objectType(),
    };
    try device.ioctl(uapi.DRM_IOCTL_MODE_OBJ_SETPROPERTY, &prop);
}
