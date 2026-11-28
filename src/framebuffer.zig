//! Multi-plane KMS framebuffers.

const std = @import("std");
const uapi = @import("uapi.zig");
const Device = @import("device.zig").Device;
const handles = @import("handles.zig");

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

    pub fn destroy(self: *Framebuffer) void {
        self.device.removeFramebuffer(self.id) catch {};
        self.* = undefined;
    }
};
