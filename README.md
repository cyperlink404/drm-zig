# drm-zig

[![CI](https://github.com/cyperlink404/drm-zig/actions/workflows/ci.yml/badge.svg)](https://github.com/cyperlink404/drm-zig/actions/workflows/ci.yml)

A small, dependency-free DRM/KMS implementation for Wayland compositors,
written in Zig and speaking the Linux DRM UAPI directly. It does **not** link
to libdrm.

The goal is to provide the pieces a compositor actually needs, with Zig-native
types and ownership instead of a C ABI wrapper:

- open DRM devices and query driver/capability information
- enumerate connectors, encoders, CRTCs, planes and framebuffers
- read KMS properties, enums, ranges and blobs
- build and submit atomic modeset requests
- allocate and map dumb buffers, create scanout framebuffers
- receive page-flip, vblank and CRTC-sequence events
- import/export DMA-BUFs through PRIME

## Scope

This package is a **low-level Linux DRM/KMS library**. It covers the layer that
libdrm and drm-rs occupy: ioctl wrappers, KMS objects, atomic requests, buffer
import, sync objects and events.

Higher layers are intentionally out of scope:

- `DrmOutput` / `DrmSurface` state machines
- `DrmCompositor`, plane allocation, damage tracking
- GBM / EGL / Vulkan allocation and rendering
- udev hotplug and libseat/logind session management

Those belong in a compositor backend built on top of this library.

## Status

This is an early foundation, not a complete compositor stack. The package is at
`0.1.0`; expect API changes before `1.0`.

| Area | Status |
|---|---|
| Device open/caps/version | done |
| Device auth / bus id / client info | done |
| Device sysfs / PCI / revision / node identity | done |
| Session fd handoff (`Device.fromFd`) | done |
| Node type and dev major/minor | done |
| KMS resource enumeration | done |
| Connector/encoder/CRTC/plane properties | done |
| Connector getCurrent / force-probe control | done |
| Typed property accessors | done |
| Typed `PropertyValue` view | done |
| Property kind / iterator / name index | done |
| Typed object handles (`ConnectorId`, `CrtcId`, ...) | done |
| Device trait / mock object | not planned (concrete `Device` is the Zig-style API) |
| Generic non-atomic object property setting | done |
| Format / modifier name lookup | done |
| Atomic commits (test-only and real) | done |
| Multi-plane framebuffers + modifiers | done (`Framebuffer`) |
| `IN_FORMATS` parsing | done |
| Dumb buffers + ADDFB2/RMFB | done |
| Legacy ADDFB / GETFB / CLOSEFB | done |
| Buffered page-flip / vblank event queue | done |
| Property blobs | done |
| PRIME fd <-> GEM handle | done |
| GEM flink/open | done |
| Sync objects (`syncobj`) | done |
| Atomic `IN_FENCE_FD` / `OUT_FENCE_PTR` helpers | done |
| Vblank wait / CRTC sequence ioctls | done |
| Leases | done |
| Lease resource filtering | done |
| CRTC list filters / possible CRTCs | done |
| Cursor / gamma | done |
| Legacy ADDFB / GETFB / CLOSEFB | done |
| Legacy SETCRTC / SETPLANE / PAGE_FLIP | done |
| Page flip target sequence | done |
| Device enumeration (`listDevices`) | done |
| Writeback connectors | done |
| DrmOutput / DrmCompositor | out of scope (higher layer) |
| GBM / EGL / Vulkan buffer allocation | out of scope (use GBM/EGL) |
| udev hotplug / libseat session management | out of scope (higher layer) |

Atomic commits require the process to be the DRM master. A normal compositor
gets this from its session manager (libseat/logind, or running as root). The
`drm-modeset --master` flag is only for standalone experiments on an unused
device.

## Requirements

- Linux
- Zig 0.17.x
- Kernel DRM UAPI headers for regenerating `src/uapi.zig` (they are not needed
  for a normal build; the generated file is checked in)

## Build and test

```sh
zig build test
zig build check   # tests + external-package smoke test
zig build
```

Tests live under `tests/` and import the library through the public `drm`
module; `src/` contains no test-only code.

This produces:

- `zig-out/bin/drm-info`
- `zig-out/bin/drm-modeset`

Inspect the devices on the machine (read-only):

```sh
zig build run-info
./zig-out/bin/drm-info /dev/dri/card0
```

Validate an atomic modeset request without touching the display:

```sh
./zig-out/bin/drm-modeset /dev/dri/card0
```

Exercise the DMA-BUF export/import round-trip as well:

```sh
./zig-out/bin/drm-modeset /dev/dri/card0 --prime
```

Actually apply it (requires DRM master; this changes the display):

```sh
./zig-out/bin/drm-modeset /dev/dri/card0 --commit
```

On an unused card in a plain shell, `--master` asks the kernel for master and
drops it on exit:

```sh
./zig-out/bin/drm-modeset /dev/dri/card1 --master
```

## Using as a dependency

Add the package to `build.zig.zon`:

```zig
.dependencies = .{
    .drm_zig = .{ .path = "../drm-zig" },
    // or, for a git checkout:
    // .drm_zig = .{ .url = "git+https://example.com/drm-zig", .hash = "..." },
},
```

Then wire the public `drm` module into an executable or library:

```zig
const drm_dep = b.dependency("drm_zig", .{
    .target = target,
    .optimize = optimize,
});

const exe = b.addExecutable(.{
    .name = "my-compositor",
    .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "drm", .module = drm_dep.module("drm") },
        },
    }),
});
```

Inside the consumer:

```zig
const drm = @import("drm");

var dev = try drm.Device.open("/dev/dri/card0");
defer dev.close();
```

`examples/consumer` is a complete, buildable example of this setup.
`tools/check-package.sh` and `zig build check` verify it from the repository:

```sh
cd examples/consumer
zig build run
```

## API sketch

```zig
const std = @import("std");
const drm = @import("drm");

var dev = try drm.Device.open("/dev/dri/card0");
defer dev.close();

var res = try drm.resources.get(&dev, allocator);
defer res.deinit(allocator);

var conn = try drm.Connector.get(&dev, res.connectors[0], allocator);
defer conn.deinit(allocator);

const mode = conn.preferredMode().?;

var req = drm.AtomicRequest.init(allocator);
defer req.deinit();

const crtc_id = drm.CrtcId.from(42);
const mode_blob = drm.BlobId.from(43);

var crtc = try drm.Crtc.get(&dev, crtc_id, allocator);
defer crtc.deinit(allocator);

try req.set(.{ .connector = conn.id }, conn.props.get("CRTC_ID").?.id, crtc_id.value());
try req.set(.{ .crtc = crtc_id }, crtc.props.get("MODE_ID").?.id, mode_blob.value());
try req.set(.{ .crtc = crtc_id }, crtc.props.get("ACTIVE").?.id, 1);

try req.commit(&dev, .{
    .page_flip_event = true,
    .allow_modeset = true,
}, user_data);
```

The examples show the full sequence, including finding a compatible encoder,
CRTC and primary plane, creating a dumb buffer and waiting for the page-flip
event.

## Design

`libdrm` contains a lot of historical baggage: kernel UAPI mirrors, vendor
command-submission helpers, legacy APIs and tests. This project only mirrors the
modern KMS subset and leaves allocation/rendering to GBM, EGL, Vulkan or a
renderer of your choice.

The generated `src/uapi.zig` contains the exact kernel struct layouts and ioctl
numbers from `drm/drm.h` and `drm/drm_mode.h`. `src/fourcc.zig` is generated
from `drm/drm_fourcc.h` by a small parser, because `translate-c` cannot expand
many of that header's token-pasting modifier macros. The rest of the code is
normal Zig: ownership is explicit, arrays and properties are allocated through
the caller's allocator, and object property sets are exposed by name.

Compared with `drm-rs`/Smithay's DRM backend, the split is intentional:

- this library: raw UAPI + KMS object wrappers + atomic request builder
- future/optional: GBM/EGL interop, renderer integration, session management

## Regenerating the UAPI

```sh
./tools/update-uapi.sh
./tools/gen-fourcc.py
```

The first script runs `zig translate-c` over the host's `drm/drm.h` and
`drm/drm_mode.h`. The second parses `drm/drm_fourcc.h`. Review the diff after a
kernel header update.

## Layout

```
src/
  drm.zig          public root module
  handles.zig      typed connector/crtc/plane/fb/property ids
  uapi.zig         generated Linux DRM UAPI declarations
  fourcc.zig       generated pixel formats and modifiers
  device.zig       device fd, caps, version, PRIME, blobs, framebuffers
  resources.zig    GETRESOURCES + plane ids
  connector.zig    connector, modes, encoders, property set
  encoder.zig      encoders
  crtc.zig         CRTCs
  plane.zig        planes, formats, types
  property.zig     property metadata, enums, blobs
  property_value.zig typed, allocation-free property values
  format_names.zig human-readable format/modifier names
  atomic.zig       atomic request builder
  legacy.zig       legacy SETCRTC/SETPLANE/PAGE_FLIP helpers
  framebuffer.zig  multi-plane framebuffer descriptors
  dumb.zig         dumb buffers + framebuffer creation
  event.zig        buffered page-flip/vblank/sequence events
  syncobj.zig      sync objects and timeline fences
  lease.zig        mode-object leases
  writeback.zig    writeback connector helpers
  vblank.zig       legacy vblank waiting
  node.zig         /dev/dri enumeration, sysfs and node types
  enumerate.zig    one DeviceInfo per primary GPU
  mode.zig         mode/refresh helpers
  types.zig        KMS object types and enums
examples/
  info.zig         read-only inspection tool
  modeset.zig      minimal atomic modeset
  consumer/        standalone package-consumer smoke test
tests/
  root.zig         test root; imports the test files
  fourcc_test.zig
  mode_test.zig
  property_test.zig
  atomic_test.zig
  device_test.zig
  event_test.zig
  framebuffer_test.zig
  plane_test.zig
  syncobj_test.zig
  crtc_test.zig
  vblank_test.zig
  node_test.zig
  lease_test.zig
  legacy_test.zig
  enumerate_test.zig
  writeback_test.zig
  handles_test.zig
  connector_test.zig
  format_names_test.zig
  property_value_test.zig
  kms_helpers_test.zig
tools/
  update-uapi.sh   regenerate uapi.zig
  gen-fourcc.py    regenerate fourcc.zig
  check-package.sh verify external package consumption
```

## License

MIT. The generated UAPI declarations are derived from the Linux DRM UAPI
headers, which are distributed under the MIT license. See `LICENSE`.
