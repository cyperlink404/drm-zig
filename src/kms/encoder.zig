//! KMS encoders.

const std = @import("std");
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const handles = @import("../handles.zig");

pub const Encoder = struct {
    id: handles.EncoderId,
    encoder_type: u32,
    crtc_id: ?handles.CrtcId,
    possible_crtcs: u32,
    possible_clones: u32,

    pub fn get(device: *Device, id: handles.EncoderId) !Encoder {
        var enc: uapi.struct_drm_mode_get_encoder = .{ .encoder_id = id.value() };
        try device.ioctl(uapi.DRM_IOCTL_MODE_GETENCODER, &enc);
        return .{
            .id = id,
            .encoder_type = enc.encoder_type,
            .crtc_id = if (enc.crtc_id == 0)
                null
            else
                handles.CrtcId.from(enc.crtc_id),
            .possible_crtcs = enc.possible_crtcs,
            .possible_clones = enc.possible_clones,
        };
    }

    pub fn typeName(self: Encoder) []const u8 {
        return switch (self.encoder_type) {
            0 => "none",
            1 => "DAC",
            2 => "TMDS",
            3 => "LVDS",
            4 => "TVDAC",
            5 => "virtual",
            6 => "DSI",
            7 => "DPMST",
            8 => "DPI",
            else => "unknown",
        };
    }
};
