#!/usr/bin/env python3
"""Generate src/fourcc.zig from the Linux DRM FourCC header.

`drm_fourcc.h` is mostly a macro table.  `zig translate-c` cannot translate
many of its token-pasting modifier macros, so this small parser emits the
parts that are useful to a compositor: every pixel format, the vendor ids,
and the modifiers that are simple `fourcc_mod_code()` expressions.
"""

import argparse
import re

FORMAT_RE = re.compile(
    r"^#define\s+DRM_FORMAT_([A-Z0-9_]+)\s+"
    r"fourcc_code\(\s*'(.)'\s*,\s*'(.)'\s*,\s*'(.)'\s*,\s*'(.)'\s*\)"
)
MODIFIER_RE = re.compile(
    r"^#define\s+DRM_FORMAT_MOD_([A-Z0-9_]+)\s+"
    r"fourcc_mod_code\(\s*([A-Z0-9_]+)\s*,\s*([^)]+)\)"
)
VENDOR_RE = re.compile(
    r"^#define\s+DRM_FORMAT_MOD_VENDOR_([A-Z0-9_]+)\s+(0x[0-9a-fA-F]+|\d+)"
)


def zig_char(char: str) -> str:
    if char == "\\":
        return "'\\\\'"
    if char == "'":
        return "'\\''"
    return f"'{char}'"


def zig_int(value: int) -> str:
    return f"0x{value:x}" if value > 9 else str(value)


def main() -> None:
    arg_parser = argparse.ArgumentParser(description=__doc__)
    arg_parser.add_argument(
        "header",
        nargs="?",
        default="/usr/include/drm/drm_fourcc.h",
        help="path to drm_fourcc.h",
    )
    arg_parser.add_argument(
        "output",
        nargs="?",
        default="src/fourcc.zig",
        help="output Zig file",
    )
    args = arg_parser.parse_args()

    text = open(args.header, encoding="utf-8").read()

    formats = []
    for line in text.splitlines():
        match = FORMAT_RE.match(line)
        if match:
            formats.append((match.group(1), match.group(2, 3, 4, 5)))

    vendors = []
    for line in text.splitlines():
        match = VENDOR_RE.match(line)
        if match:
            vendors.append((match.group(1), int(match.group(2), 0)))

    modifiers = []
    for line in text.splitlines():
        match = MODIFIER_RE.match(line)
        if not match:
            continue
        suffix, vendor, value = match.group(1), match.group(2), match.group(3)
        if suffix in {"INVALID", "LINEAR", "NONE"}:
            continue
        try:
            value_int = int(value, 0)
        except ValueError:
            continue
        modifiers.append((suffix, vendor, value_int))

    out = []
    out.append("//! DRM FourCC pixel formats and format modifiers.")
    out.append("//!")
    out.append("//! Generated from `drm/drm_fourcc.h` by `tools/gen-fourcc.py`.")
    out.append("//! Do not edit by hand.")
    out.append("")
    out.append("/// Pack four characters into a DRM FourCC pixel format code.")
    out.append("pub fn code(a: u8, b: u8, c: u8, d: u8) u32 {")
    out.append("    return @as(u32, a) |")
    out.append("        (@as(u32, b) << 8) |")
    out.append("        (@as(u32, c) << 16) |")
    out.append("        (@as(u32, d) << 24);")
    out.append("}")
    out.append("")
    out.append("/// Build a vendor-specific format modifier.")
    out.append("pub fn modifier(vendor: u64, value: u64) u64 {")
    out.append("    return (vendor << 56) | (value & ((1 << 56) - 1));")
    out.append("}")
    out.append("")
    out.append("/// Sentinel used by the kernel to mean \"no modifier\".")
    out.append("pub const MOD_INVALID: u64 = (1 << 56) - 1;")
    out.append("/// Linear, unfenced/tiled layout.")
    out.append("pub const MOD_LINEAR: u64 = 0;")
    out.append("pub const MOD_NONE: u64 = 0;")
    out.append("")
    out.append("// Format modifier vendor ids.")
    for name, value in vendors:
        out.append(f"pub const MOD_VENDOR_{name}: u64 = {zig_int(value)};")
    out.append("")
    out.append("// Named modifiers whose definitions are a plain fourcc_mod_code().")
    for suffix, vendor, value in modifiers:
        out.append(
            f"pub const MOD_{suffix}: u64 = "
            f"modifier(MOD_VENDOR_{vendor}, {zig_int(value)});"
        )
    out.append("")
    out.append("// Pixel format flag. OR this into a format to mark it big-endian.")
    out.append("pub const BIG_ENDIAN: u32 = 1 << 31;")
    out.append("pub const INVALID: u32 = 0;")
    out.append("")
    out.append("// Pixel formats, in the order they appear in drm_fourcc.h.")
    for name, chars in formats:
        format_args = ", ".join(zig_char(char) for char in chars)
        out.append(f"pub const {name} = code({format_args});")
    out.append("")

    with open(args.output, "w", encoding="utf-8") as file:
        file.write("\n".join(out))


if __name__ == "__main__":
    main()
