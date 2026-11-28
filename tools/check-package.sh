#!/usr/bin/env bash
# Verify that the repository can be consumed as an external Zig package.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root/examples/consumer"

zig build
./zig-out/bin/drm-consumer
