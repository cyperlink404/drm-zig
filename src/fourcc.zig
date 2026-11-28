//! DRM FourCC pixel formats and format modifiers.
//!
//! Generated from `drm/drm_fourcc.h` by `tools/gen-fourcc.py`.
//! Do not edit by hand.

/// Pack four characters into a DRM FourCC pixel format code.
pub fn code(a: u8, b: u8, c: u8, d: u8) u32 {
    return @as(u32, a) |
        (@as(u32, b) << 8) |
        (@as(u32, c) << 16) |
        (@as(u32, d) << 24);
}

/// Build a vendor-specific format modifier.
pub fn modifier(vendor: u64, value: u64) u64 {
    return (vendor << 56) | (value & ((1 << 56) - 1));
}

/// Sentinel used by the kernel to mean "no modifier".
pub const MOD_INVALID: u64 = (1 << 56) - 1;
/// Linear, unfenced/tiled layout.
pub const MOD_LINEAR: u64 = 0;
pub const MOD_NONE: u64 = 0;

// Format modifier vendor ids.
pub const MOD_VENDOR_NONE: u64 = 0;
pub const MOD_VENDOR_INTEL: u64 = 1;
pub const MOD_VENDOR_AMD: u64 = 2;
pub const MOD_VENDOR_NVIDIA: u64 = 3;
pub const MOD_VENDOR_SAMSUNG: u64 = 4;
pub const MOD_VENDOR_QCOM: u64 = 5;
pub const MOD_VENDOR_VIVANTE: u64 = 6;
pub const MOD_VENDOR_BROADCOM: u64 = 7;
pub const MOD_VENDOR_ARM: u64 = 8;
pub const MOD_VENDOR_ALLWINNER: u64 = 9;
pub const MOD_VENDOR_AMLOGIC: u64 = 0xa;
pub const MOD_VENDOR_MTK: u64 = 0xb;
pub const MOD_VENDOR_APPLE: u64 = 0xc;

// Named modifiers whose definitions are a plain fourcc_mod_code().
pub const MOD_SAMSUNG_64_32_TILE: u64 = modifier(MOD_VENDOR_SAMSUNG, 1);
pub const MOD_SAMSUNG_16_16_TILE: u64 = modifier(MOD_VENDOR_SAMSUNG, 2);
pub const MOD_QCOM_COMPRESSED: u64 = modifier(MOD_VENDOR_QCOM, 1);
pub const MOD_QCOM_TILED3: u64 = modifier(MOD_VENDOR_QCOM, 3);
pub const MOD_QCOM_TILED2: u64 = modifier(MOD_VENDOR_QCOM, 2);
pub const MOD_VIVANTE_TILED: u64 = modifier(MOD_VENDOR_VIVANTE, 1);
pub const MOD_VIVANTE_SUPER_TILED: u64 = modifier(MOD_VENDOR_VIVANTE, 2);
pub const MOD_VIVANTE_SPLIT_TILED: u64 = modifier(MOD_VENDOR_VIVANTE, 3);
pub const MOD_VIVANTE_SPLIT_SUPER_TILED: u64 = modifier(MOD_VENDOR_VIVANTE, 4);
pub const MOD_NVIDIA_TEGRA_TILED: u64 = modifier(MOD_VENDOR_NVIDIA, 1);
pub const MOD_BROADCOM_VC4_T_TILED: u64 = modifier(MOD_VENDOR_BROADCOM, 1);
pub const MOD_BROADCOM_UIF: u64 = modifier(MOD_VENDOR_BROADCOM, 6);
pub const MOD_ALLWINNER_TILED: u64 = modifier(MOD_VENDOR_ALLWINNER, 1);
pub const MOD_APPLE_GPU_TILED: u64 = modifier(MOD_VENDOR_APPLE, 1);
pub const MOD_APPLE_GPU_TILED_COMPRESSED: u64 = modifier(MOD_VENDOR_APPLE, 2);

// Pixel format flag. OR this into a format to mark it big-endian.
pub const BIG_ENDIAN: u32 = 1 << 31;
pub const INVALID: u32 = 0;

// Pixel formats, in the order they appear in drm_fourcc.h.
pub const C1 = code('C', '1', ' ', ' ');
pub const C2 = code('C', '2', ' ', ' ');
pub const C4 = code('C', '4', ' ', ' ');
pub const C8 = code('C', '8', ' ', ' ');
pub const D1 = code('D', '1', ' ', ' ');
pub const D2 = code('D', '2', ' ', ' ');
pub const D4 = code('D', '4', ' ', ' ');
pub const D8 = code('D', '8', ' ', ' ');
pub const R1 = code('R', '1', ' ', ' ');
pub const R2 = code('R', '2', ' ', ' ');
pub const R4 = code('R', '4', ' ', ' ');
pub const R8 = code('R', '8', ' ', ' ');
pub const R10 = code('R', '1', '0', ' ');
pub const R12 = code('R', '1', '2', ' ');
pub const R16 = code('R', '1', '6', ' ');
pub const RG88 = code('R', 'G', '8', '8');
pub const GR88 = code('G', 'R', '8', '8');
pub const RG1616 = code('R', 'G', '3', '2');
pub const GR1616 = code('G', 'R', '3', '2');
pub const RGB332 = code('R', 'G', 'B', '8');
pub const BGR233 = code('B', 'G', 'R', '8');
pub const XRGB4444 = code('X', 'R', '1', '2');
pub const XBGR4444 = code('X', 'B', '1', '2');
pub const RGBX4444 = code('R', 'X', '1', '2');
pub const BGRX4444 = code('B', 'X', '1', '2');
pub const ARGB4444 = code('A', 'R', '1', '2');
pub const ABGR4444 = code('A', 'B', '1', '2');
pub const RGBA4444 = code('R', 'A', '1', '2');
pub const BGRA4444 = code('B', 'A', '1', '2');
pub const XRGB1555 = code('X', 'R', '1', '5');
pub const XBGR1555 = code('X', 'B', '1', '5');
pub const RGBX5551 = code('R', 'X', '1', '5');
pub const BGRX5551 = code('B', 'X', '1', '5');
pub const ARGB1555 = code('A', 'R', '1', '5');
pub const ABGR1555 = code('A', 'B', '1', '5');
pub const RGBA5551 = code('R', 'A', '1', '5');
pub const BGRA5551 = code('B', 'A', '1', '5');
pub const RGB565 = code('R', 'G', '1', '6');
pub const BGR565 = code('B', 'G', '1', '6');
pub const RGB888 = code('R', 'G', '2', '4');
pub const BGR888 = code('B', 'G', '2', '4');
pub const XRGB8888 = code('X', 'R', '2', '4');
pub const XBGR8888 = code('X', 'B', '2', '4');
pub const RGBX8888 = code('R', 'X', '2', '4');
pub const BGRX8888 = code('B', 'X', '2', '4');
pub const ARGB8888 = code('A', 'R', '2', '4');
pub const ABGR8888 = code('A', 'B', '2', '4');
pub const RGBA8888 = code('R', 'A', '2', '4');
pub const BGRA8888 = code('B', 'A', '2', '4');
pub const XRGB2101010 = code('X', 'R', '3', '0');
pub const XBGR2101010 = code('X', 'B', '3', '0');
pub const RGBX1010102 = code('R', 'X', '3', '0');
pub const BGRX1010102 = code('B', 'X', '3', '0');
pub const ARGB2101010 = code('A', 'R', '3', '0');
pub const ABGR2101010 = code('A', 'B', '3', '0');
pub const RGBA1010102 = code('R', 'A', '3', '0');
pub const BGRA1010102 = code('B', 'A', '3', '0');
pub const RGB161616 = code('R', 'G', '4', '8');
pub const BGR161616 = code('B', 'G', '4', '8');
pub const XRGB16161616 = code('X', 'R', '4', '8');
pub const XBGR16161616 = code('X', 'B', '4', '8');
pub const ARGB16161616 = code('A', 'R', '4', '8');
pub const ABGR16161616 = code('A', 'B', '4', '8');
pub const XRGB16161616F = code('X', 'R', '4', 'H');
pub const XBGR16161616F = code('X', 'B', '4', 'H');
pub const ARGB16161616F = code('A', 'R', '4', 'H');
pub const ABGR16161616F = code('A', 'B', '4', 'H');
pub const R16F = code('R', ' ', ' ', 'H');
pub const GR1616F = code('G', 'R', ' ', 'H');
pub const BGR161616F = code('B', 'G', 'R', 'H');
pub const R32F = code('R', ' ', ' ', 'F');
pub const GR3232F = code('G', 'R', ' ', 'F');
pub const BGR323232F = code('B', 'G', 'R', 'F');
pub const ABGR32323232F = code('A', 'B', '8', 'F');
pub const AXBXGXRX106106106106 = code('A', 'B', '1', '0');
pub const YUYV = code('Y', 'U', 'Y', 'V');
pub const YVYU = code('Y', 'V', 'Y', 'U');
pub const UYVY = code('U', 'Y', 'V', 'Y');
pub const VYUY = code('V', 'Y', 'U', 'Y');
pub const AYUV = code('A', 'Y', 'U', 'V');
pub const AVUY8888 = code('A', 'V', 'U', 'Y');
pub const XYUV8888 = code('X', 'Y', 'U', 'V');
pub const XVUY8888 = code('X', 'V', 'U', 'Y');
pub const VUY888 = code('V', 'U', '2', '4');
pub const VUY101010 = code('V', 'U', '3', '0');
pub const Y210 = code('Y', '2', '1', '0');
pub const Y212 = code('Y', '2', '1', '2');
pub const Y216 = code('Y', '2', '1', '6');
pub const Y410 = code('Y', '4', '1', '0');
pub const Y412 = code('Y', '4', '1', '2');
pub const Y416 = code('Y', '4', '1', '6');
pub const XVYU2101010 = code('X', 'V', '3', '0');
pub const XVYU12_16161616 = code('X', 'V', '3', '6');
pub const XVYU16161616 = code('X', 'V', '4', '8');
pub const Y0L0 = code('Y', '0', 'L', '0');
pub const X0L0 = code('X', '0', 'L', '0');
pub const Y0L2 = code('Y', '0', 'L', '2');
pub const X0L2 = code('X', '0', 'L', '2');
pub const YUV420_8BIT = code('Y', 'U', '0', '8');
pub const YUV420_10BIT = code('Y', 'U', '1', '0');
pub const XRGB8888_A8 = code('X', 'R', 'A', '8');
pub const XBGR8888_A8 = code('X', 'B', 'A', '8');
pub const RGBX8888_A8 = code('R', 'X', 'A', '8');
pub const BGRX8888_A8 = code('B', 'X', 'A', '8');
pub const RGB888_A8 = code('R', '8', 'A', '8');
pub const BGR888_A8 = code('B', '8', 'A', '8');
pub const RGB565_A8 = code('R', '5', 'A', '8');
pub const BGR565_A8 = code('B', '5', 'A', '8');
pub const NV12 = code('N', 'V', '1', '2');
pub const NV21 = code('N', 'V', '2', '1');
pub const NV16 = code('N', 'V', '1', '6');
pub const NV61 = code('N', 'V', '6', '1');
pub const NV24 = code('N', 'V', '2', '4');
pub const NV42 = code('N', 'V', '4', '2');
pub const NV15 = code('N', 'V', '1', '5');
pub const NV20 = code('N', 'V', '2', '0');
pub const NV30 = code('N', 'V', '3', '0');
pub const P210 = code('P', '2', '1', '0');
pub const P010 = code('P', '0', '1', '0');
pub const P012 = code('P', '0', '1', '2');
pub const P016 = code('P', '0', '1', '6');
pub const P030 = code('P', '0', '3', '0');
pub const Q410 = code('Q', '4', '1', '0');
pub const Q401 = code('Q', '4', '0', '1');
pub const S010 = code('S', '0', '1', '0');
pub const S210 = code('S', '2', '1', '0');
pub const S410 = code('S', '4', '1', '0');
pub const S012 = code('S', '0', '1', '2');
pub const S212 = code('S', '2', '1', '2');
pub const S412 = code('S', '4', '1', '2');
pub const S016 = code('S', '0', '1', '6');
pub const S216 = code('S', '2', '1', '6');
pub const S416 = code('S', '4', '1', '6');
pub const YUV410 = code('Y', 'U', 'V', '9');
pub const YVU410 = code('Y', 'V', 'U', '9');
pub const YUV411 = code('Y', 'U', '1', '1');
pub const YVU411 = code('Y', 'V', '1', '1');
pub const YUV420 = code('Y', 'U', '1', '2');
pub const YVU420 = code('Y', 'V', '1', '2');
pub const YUV422 = code('Y', 'U', '1', '6');
pub const YVU422 = code('Y', 'V', '1', '6');
pub const YUV444 = code('Y', 'U', '2', '4');
pub const YVU444 = code('Y', 'V', '2', '4');
