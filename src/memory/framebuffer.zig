//! Multi-plane KMS framebuffers.

const std = @import("std");
const posix = std.posix;
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const handles = @import("../handles.zig");

/// One plane of a framebuffer. Handles are GEM handles on `Device`.
pub const Plane = struct {
    handle: u32,
    pitch: u32,
    offset: u32 = 0,
    modifier: u64 = 0,
};

pub const Desc = struct {
    width: u32,
    height: u32,
    format: u32,
    planes: []const Plane,
    /// Set to true to submit per-plane modifiers (DRM_MODE_FB_MODIFIERS).
    with_modifiers: bool = false,
};

/// One DMA-BUF plane to import. The fd remains owned by the caller.
pub const DmaBufPlane = struct {
    fd: posix.fd_t,
    pitch: u32,
    offset: u32 = 0,
    modifier: u64 = 0,
};

pub const DmaBufDesc = struct {
    width: u32,
    height: u32,
    format: u32,
    planes: []const DmaBufPlane,
    with_modifiers: bool = false,
};

/// A KMS framebuffer backed by GEM handles on `device`.
///
/// The framebuffer borrows `device`; the device must remain open and at the
/// same address until the framebuffer has been destroyed. The kernel may
/// reject removing a framebuffer that is still attached to a CRTC/plane, so
/// detach it (disable the plane or commit a new framebuffer) before calling
/// `destroy`.
pub const Framebuffer = struct {
    device: *Device,
    id: handles.FramebufferId,
    width: u32,
    height: u32,
    pixel_format: u32,
    plane_count: u8,

    pub fn create(device: *Device, desc: Desc) !Framebuffer {
        if (desc.planes.len == 0 or desc.planes.len > 4) {
            return error.InvalidPlaneCount;
        }

        var fb: uapi.struct_drm_mode_fb_cmd2 = .{
            .width = desc.width,
            .height = desc.height,
            .pixel_format = desc.format,
        };

        if (desc.with_modifiers) {
            fb.flags = uapi.DRM_MODE_FB_MODIFIERS;
        }

        for (desc.planes, 0..) |plane, i| {
            fb.handles[i] = plane.handle;
            fb.pitches[i] = plane.pitch;
            fb.offsets[i] = plane.offset;
            fb.modifier[i] = if (desc.with_modifiers) plane.modifier else 0;
        }

        try device.ioctl(uapi.DRM_IOCTL_MODE_ADDFB2, &fb);

        return .{
            .device = device,
            .id = handles.FramebufferId.from(fb.fb_id),
            .width = desc.width,
            .height = desc.height,
            .pixel_format = desc.format,
            .plane_count = @intCast(desc.planes.len),
        };
    }

    /// Convenience wrapper for the common single-plane case.
    pub fn createSingle(
        device: *Device,
        width: u32,
        height: u32,
        format: u32,
        handle: u32,
        pitch: u32,
        offset: u32,
        modifier: ?u64,
    ) !Framebuffer {
        const planes = [_]Plane{.{
            .handle = handle,
            .pitch = pitch,
            .offset = offset,
            .modifier = modifier orelse 0,
        }};
        return create(device, .{
            .width = width,
            .height = height,
            .format = format,
            .planes = &planes,
            .with_modifiers = modifier != null,
        });
    }

    /// Remove the framebuffer from the device and invalidate this object.
    ///
    /// On error the framebuffer id is still valid and `self` is left intact,
    /// so the caller can decide whether to retry, detach it from a plane, or
    /// perform a best-effort cleanup. Some drivers reject removal while the
    /// framebuffer is still attached to an active plane/CRTC.
    pub fn destroy(self: *Framebuffer) !void {
        try self.device.removeFramebuffer(self.id);
        self.* = undefined;
    }

    /// Remove the framebuffer, ignoring errors, then invalidate this object.
    /// Intended for `defer`/generic cleanup paths where there is no useful
    /// recovery action left. Use `destroy` when the result matters.
    pub fn destroyBestEffort(self: *Framebuffer) void {
        self.device.removeFramebuffer(self.id) catch {};
        self.* = undefined;
    }

    /// Best-effort alias for `destroyBestEffort`, for generic cleanup code.
    /// Call `destroy` instead when cleanup errors need to be observed.
    pub fn deinit(self: *Framebuffer) void {
        self.destroyBestEffort();
    }
};

/// Import DMA-BUF fds as GEM handles and create a framebuffer for them.
///
/// The source fds remain owned by the caller and are never closed here. The
/// temporary GEM handles created by `PRIME_FD_TO_HANDLE` are closed on both
/// success and failure, after `ADDFB2` has taken its references. The returned
/// object therefore only needs `Framebuffer.deinit`/`Framebuffer.destroy`.
///
/// This is intended for buffers imported from another device or EGL. Importing
/// a buffer that already belongs to this device may return an existing handle;
/// do not use this helper for buffers whose original GEM handle you still need.
pub fn importFramebuffer(device: *Device, desc: DmaBufDesc) !Framebuffer {
    if (desc.planes.len == 0 or desc.planes.len > 4) {
        return error.InvalidPlaneCount;
    }

    var imported_handles: [4]u32 = undefined;
    var imported_count: usize = 0;
    defer {
        for (imported_handles[0..imported_count]) |handle| {
            device.closeGemHandle(handle) catch {};
        }
    }

    var planes: [4]Plane = undefined;
    for (desc.planes, 0..) |plane, i| {
        imported_handles[i] = try device.primeFdToHandle(plane.fd, 0);
        imported_count += 1;
        planes[i] = .{
            .handle = imported_handles[i],
            .pitch = plane.pitch,
            .offset = plane.offset,
            .modifier = plane.modifier,
        };
    }

    return Framebuffer.create(device, .{
        .width = desc.width,
        .height = desc.height,
        .format = desc.format,
        .planes = planes[0..desc.planes.len],
        .with_modifiers = desc.with_modifiers,
    });
}
