//! KMS mode information helpers.

const std = @import("std");
const uapi = @import("../uapi.zig");

pub const Mode = struct {
    info: uapi.struct_drm_mode_modeinfo,

    pub fn name(self: *const Mode) []const u8 {
        const len = std.mem.indexOfScalar(u8, self.info.name[0..], 0) orelse self.info.name.len;
        return self.info.name[0..len];
    }

    pub fn width(self: *const Mode) u32 {
        return self.info.hdisplay;
    }

    pub fn height(self: *const Mode) u32 {
        return self.info.vdisplay;
    }

    pub fn preferred(self: *const Mode) bool {
        return (self.info.type & @as(u32, @intCast(uapi.DRM_MODE_TYPE_PREFERRED))) != 0;
    }

    /// Approximate refresh rate in millihertz. Uses the kernel-provided
    /// `vrefresh` when present, otherwise derives it from the pixel clock.
    pub fn refreshMilliHz(self: *const Mode) u32 {
        if (self.info.vrefresh != 0) return self.info.vrefresh * 1000;

        const total = @as(u64, self.info.htotal) * @as(u64, self.info.vtotal);
        if (total == 0) return 0;

        var hz = (@as(u64, self.info.clock) * 1000) / total;
        if ((self.info.flags & FLAG_INTERLACE) != 0) hz *= 2;
        return @intCast(hz * 1000);
    }

    pub fn refreshHz(self: *const Mode) f64 {
        return @as(f64, @floatFromInt(self.refreshMilliHz())) / 1000.0;
    }
};

// Selected `DRM_MODE_FLAG_*` bits.
pub const FLAG_PHSYNC: u32 = 1 << 0;
pub const FLAG_NHSYNC: u32 = 1 << 1;
pub const FLAG_PVSYNC: u32 = 1 << 2;
pub const FLAG_NVSYNC: u32 = 1 << 3;
pub const FLAG_INTERLACE: u32 = 1 << 4;
pub const FLAG_DBLSCAN: u32 = 1 << 5;
pub const FLAG_CSYNC: u32 = 1 << 6;
pub const FLAG_PIXMUX: u32 = 1 << 7;
pub const FLAG_DOUBLE_CLOCK: u32 = 1 << 8;
