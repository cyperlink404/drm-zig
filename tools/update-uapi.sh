#!/usr/bin/env bash
# Regenerate src/uapi.zig from the host's Linux DRM UAPI headers.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/wrap.h" <<'EOF'
#include <drm/drm.h>
#include <drm/drm_mode.h>
EOF

{
    echo '//! Linux DRM UAPI declarations.'
    echo '//!'
    echo '//! Generated with `zig translate-c` from the MIT-licensed Linux UAPI'
    echo '//! headers `drm/drm.h` and `drm/drm_mode.h`. Do not edit by hand.'
    echo '//! Regenerate with `tools/update-uapi.sh`.'
    echo
    zig translate-c -I/usr/include "$tmp/wrap.h"
} > "$root/src/uapi.zig"

echo "wrote $root/src/uapi.zig"
