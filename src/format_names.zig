//! Human-readable names for DRM FourCC pixel formats and format modifiers.
//!
//! These helpers mirror libdrm's `drmGetFormatName` naming rules without
//! allocating: format names are stored in a small fixed-size buffer and
//! modifier names point at string literals.

const fourcc = @import("./fourcc.zig");

/// A fixed-size, non-allocating FourCC format name.
///
/// Four characters plus an optional `_BE` suffix fit in the buffer, and
/// `INVALID` fits as well. Use `slice` to access the name.
pub const FormatName = struct {
    buffer: [8]u8,
    len: u8,

    pub fn slice(self: *const FormatName) []const u8 {
        return self.buffer[0..@min(@as(usize, self.len), self.buffer.len)];
    }
};

/// Return the human-readable name for a FourCC pixel format.
///
/// This matches libdrm's `drmGetFormatName`: the four characters are read in
/// little-endian order, trailing spaces are trimmed, and `_BE` is appended for
/// formats carrying `BIG_ENDIAN`.
pub fn formatName(format: u32) FormatName {
    const big_endian = (format & fourcc.BIG_ENDIAN) != 0;
    const value = format & ~fourcc.BIG_ENDIAN;

    if (value == fourcc.INVALID) {
        return .{
            .buffer = .{ 'I', 'N', 'V', 'A', 'L', 'I', 'D', 0 },
            .len = 7,
        };
    }

    var name: FormatName = .{
        .buffer = @splat(0),
        .len = 0,
    };

    var len: usize = 4;
    while (len > 1 and ((value >> @intCast(8 * (len - 1))) & 0xff) == ' ') {
        len -= 1;
    }

    for (0..len) |i| {
        name.buffer[i] = @truncate(value >> @intCast(8 * i));
    }

    if (big_endian) {
        name.buffer[len..][0..3].* = "_BE".*;
        len += 3;
    }

    name.len = @intCast(len);
    return name;
}

/// Extract the vendor id from a format modifier.
pub fn modifierVendor(modifier: u64) u8 {
    return @truncate((modifier >> 56) & 0xff);
}

/// Return the human-readable name for a modifier vendor id.
pub fn modifierVendorName(vendor: u8) []const u8 {
    return switch (vendor) {
        @intCast(fourcc.MOD_VENDOR_NONE) => "NONE",
        @intCast(fourcc.MOD_VENDOR_INTEL) => "INTEL",
        @intCast(fourcc.MOD_VENDOR_AMD) => "AMD",
        @intCast(fourcc.MOD_VENDOR_NVIDIA) => "NVIDIA",
        @intCast(fourcc.MOD_VENDOR_SAMSUNG) => "SAMSUNG",
        @intCast(fourcc.MOD_VENDOR_QCOM) => "QCOM",
        @intCast(fourcc.MOD_VENDOR_VIVANTE) => "VIVANTE",
        @intCast(fourcc.MOD_VENDOR_BROADCOM) => "BROADCOM",
        @intCast(fourcc.MOD_VENDOR_ARM) => "ARM",
        @intCast(fourcc.MOD_VENDOR_ALLWINNER) => "ALLWINNER",
        @intCast(fourcc.MOD_VENDOR_AMLOGIC) => "AMLOGIC",
        @intCast(fourcc.MOD_VENDOR_MTK) => "MTK",
        @intCast(fourcc.MOD_VENDOR_APPLE) => "APPLE",
        else => "UNKNOWN",
    };
}

/// Return the human-readable name for a format modifier, if one is known.
///
/// Only the simple generated modifiers from `fourcc.zig` are named here.
/// Vendor- and parameter-specific modifiers return `null`.
pub fn modifierName(modifier: u64) ?[]const u8 {
    return switch (modifier) {
        fourcc.MOD_LINEAR => "LINEAR",
        fourcc.MOD_INVALID => "INVALID",
        fourcc.MOD_SAMSUNG_64_32_TILE => "SAMSUNG_64_32_TILE",
        fourcc.MOD_SAMSUNG_16_16_TILE => "SAMSUNG_16_16_TILE",
        fourcc.MOD_QCOM_COMPRESSED => "QCOM_COMPRESSED",
        fourcc.MOD_QCOM_TILED3 => "QCOM_TILED3",
        fourcc.MOD_QCOM_TILED2 => "QCOM_TILED2",
        fourcc.MOD_VIVANTE_TILED => "VIVANTE_TILED",
        fourcc.MOD_VIVANTE_SUPER_TILED => "VIVANTE_SUPER_TILED",
        fourcc.MOD_VIVANTE_SPLIT_TILED => "VIVANTE_SPLIT_TILED",
        fourcc.MOD_VIVANTE_SPLIT_SUPER_TILED => "VIVANTE_SPLIT_SUPER_TILED",
        fourcc.MOD_NVIDIA_TEGRA_TILED => "NVIDIA_TEGRA_TILED",
        fourcc.MOD_BROADCOM_VC4_T_TILED => "BROADCOM_VC4_T_TILED",
        fourcc.MOD_BROADCOM_UIF => "BROADCOM_UIF",
        fourcc.MOD_ALLWINNER_TILED => "ALLWINNER_TILED",
        fourcc.MOD_APPLE_GPU_TILED => "APPLE_GPU_TILED",
        fourcc.MOD_APPLE_GPU_TILED_COMPRESSED => "APPLE_GPU_TILED_COMPRESSED",
        else => null,
    };
}
