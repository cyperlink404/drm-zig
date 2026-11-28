# drm-zig

[![CI](https://github.com/cyperlink404/drm-zig/actions/workflows/ci.yml/badge.svg)](https://github.com/cyperlink404/drm-zig/actions/workflows/ci.yml)

A small, dependency-free implementation of the Linux DRM/KMS userspace API for
Wayland compositor backends, written in Zig. It speaks the DRM UAPI directly and
does **not** link to libdrm.

Current release: **0.1.2** (Linux, Zig 0.17.x).

## What you get

| Area | Included |
|---|---|
| Device | open/from fd, version, caps, master/auth, client info, sysfs/PCI ids, dev major/minor, enumeration |
| KMS | resources, connector/encoder/CRTC/plane, modes, properties, blobs, `IN_FORMATS` |
| Atomic | request builder, test-only commits, `IN_FENCE_FD` / `OUT_FENCE_PTR` helpers |
| Buffers | dumb buffers, RAII `ScanoutBuffer`, multi-plane framebuffers, modifiers, PRIME, GEM flink/open/close |
| Sync | buffered `EventReader`, vblank, CRTC sequence, syncobj/timeline |
| Legacy | SETCRTC/SETPLANE/PAGE_FLIP, cursor, gamma, ADDFB/GETFB/CLOSEFB |
| Extras | leases, writeback, typed handles and property values, format/modifier names |
| CI | Linux + Zig 0.17.1, unit tests + external package consumer |

The public API is Zig-native: explicit ownership, caller-provided allocators,
typed object ids and no C ABI.

## Scope

This package is a **low-level Linux DRM/KMS library**. It covers the layer
occupied by libdrm and drm-rs: ioctl wrappers, KMS objects, atomic requests,
buffer import, sync objects and events. The public API is Zig-native with
explicit ownership, caller-provided allocators and typed object ids.

## Requirements

- Linux
- Zig 0.17.x
- Kernel DRM UAPI headers only when regenerating `src/uapi.zig`; normal builds
  use the checked-in generated files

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

Inspect devices (read-only):

```sh
zig build run-info
./zig-out/bin/drm-info /dev/dri/card0
```

Validate an atomic modeset without touching the display:

```sh
./zig-out/bin/drm-modeset /dev/dri/card0
```

Exercise the DMA-BUF round-trip:

```sh
./zig-out/bin/drm-modeset /dev/dri/card0 --prime
```

Apply the mode (requires DRM master; changes the display):

```sh
./zig-out/bin/drm-modeset /dev/dri/card0 --commit
```

On an unused card, `--master` asks the kernel for master and drops it on exit:

```sh
./zig-out/bin/drm-modeset /dev/dri/card1 --master
```

## Using as a dependency

For a released tag, add it to `build.zig.zon`:

```zig
.dependencies = .{
    .drm_zig = .{
        .url = "git+https://github.com/cyperlink404/drm-zig#v0.1.2",
        .hash = "...", // run: zig fetch --save git+https://github.com/cyperlink404/drm-zig#v0.1.2
    },
},
```

For local development:

```zig
.dependencies = .{
    .drm_zig = .{ .path = "../drm-zig" },
},
```

Then wire the `drm` module:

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

`examples/consumer` is a complete, buildable example of this setup.

## API overview

### Device and enumeration

```zig
const drm = @import("drm");

var dev = try drm.Device.open("/dev/dri/card0"); // requires atomic
defer dev.close();

// Legacy-only driver/backend: skip DRM_CLIENT_CAP_ATOMIC.
var legacy = try drm.Device.openWithOptions("/dev/dri/card0", .{
    .require_atomic = false,
    .universal_planes = false,
});
defer legacy.close();

const info = try dev.getDeviceInfo(allocator);
defer info.deinit(allocator);

const devices = try drm.listDevices(io, allocator);
defer drm.enumerate.freeDevices(devices, allocator);
```

When a compositor receives an fd from libseat/logind, use `Device.fromFd`
(atomic required) or `Device.fromFdWithOptions` with the same options. The fd is
closed if setup fails.

### Resources and typed ids

```zig
var res = try drm.resources.get(&dev, allocator);
defer res.deinit(allocator);

const connector_id: drm.ConnectorId = res.connectors[0];
var conn = try drm.Connector.getCurrent(&dev, connector_id, allocator);
defer conn.deinit(allocator);

const encoder = try drm.Encoder.get(&dev, conn.encoders[0]);
const crtc = try drm.Crtc.get(&dev, encoder.crtc_id.?, allocator);
```

Object ids are typed (`ConnectorId`, `CrtcId`, `PlaneId`, `FramebufferId`,
`PropertyId`, `BlobId`, ...). At ioctl boundaries use `.value()`; construct with
`ConnectorId.from(raw)` etc.

A connector's `possible_crtcs` mask can be resolved directly from the filter:

```zig
const filter = drm.CrtcListFilter{ .mask = connector.possible_crtcs };
const crtcs = try filter.crtcs(&res, allocator);
defer allocator.free(crtcs);
```

`res.filterCrtcs(filter, allocator)` is equivalent.

### Atomic commit and framebuffers

```zig
var fb = try drm.Framebuffer.create(&dev, .{
    .width = width,
    .height = height,
    .format = drm.fourcc.XRGB8888,
    .planes = &.{drm.FramebufferPlane{
        .handle = gem_handle,
        .pitch = pitch,
        .offset = 0,
    }},
});
defer fb.destroy();

const mode_blob = try dev.createPropertyBlob(std.mem.asBytes(&mode.info));
defer dev.destroyPropertyBlob(mode_blob) catch {};

var req = drm.AtomicRequest.init(allocator);
defer req.deinit();

try req.set(.{ .connector = conn.id }, conn.props.get("CRTC_ID").?.id, crtc.id.value());
try req.set(.{ .crtc = crtc.id }, crtc.props.get("MODE_ID").?.id, mode_blob.value());
try req.set(.{ .crtc = crtc.id }, crtc.props.get("ACTIVE").?.id, 1);

try req.commit(&dev, .{
    .page_flip_event = true,
    .allow_modeset = true,
}, user_data);
```

`Request` keeps its commit staging arrays and reuses their capacity, so repeated
page-flip commits do not allocate after the first one. `req.clear()` keeps
cleared objects and their property arrays in an internal pool, so a
clear-and-rebuild cycle with the same shape also avoids allocations after
warm-up. To overwrite a fixed property set instead, keep the request and call
`set` again; duplicate property ids update in place.

For the common dumb-buffer case, `ScanoutBuffer` owns the buffer and its
framebuffer and destroys them in the correct order:

```zig
var scanout = try drm.ScanoutBuffer.create(
    &dev,
    width,
    height,
    32,
    drm.fourcc.XRGB8888,
);
defer scanout.deinit();

scanout.dumb.fill(0x00204080);
// Use scanout.framebuffer.id (or scanout.dumb.handle) in the atomic request.
```

### Events

```zig
var reader = drm.EventReader.init(&dev);
while (try reader.next()) |event| {
    switch (event) {
        .page_flip => |flip| { /* ... */ },
        .vblank => |vblank| { /* ... */ },
        .crtc_sequence => |seq| { /* ... */ },
        else => {},
    }
}
```

When the main loop already polls the fd, use `reader.drain()` to take one
ready event without blocking. It returns `null` if nothing is queued.

### Sync objects and explicit fences

```zig
const sync = try drm.syncobj.create(&dev, .{});
defer drm.syncobj.destroy(&dev, sync) catch {};

try drm.syncobj.signal(&dev, &.{sync});
_ = try drm.syncobj.wait(&dev, &.{sync}, -1, .{});

try req.set(.{ .plane = plane.id }, fence_prop.id, drm.atomic.inFenceFd(fd));
try req.set(.{ .crtc = crtc.id }, out_fence_prop.id, drm.atomic.outFencePtr(&out_fd));
```

### Property and format helpers

```zig
const value = drm.property_value.fromProperty(&prop);
const kind = prop.kindName();
const format_name = drm.format_names.formatName(drm.fourcc.XRGB8888);
const modifier_name = drm.format_names.modifierName(modifier);
```

## Design

`libdrm` contains a lot of historical baggage: kernel UAPI mirrors, vendor
command-submission helpers, legacy APIs and tests. This project mirrors the
modern KMS subset used by compositors.

`src/uapi.zig` contains the exact kernel struct layouts and ioctl numbers from
`drm/drm.h` and `drm/drm_mode.h`. `src/fourcc.zig` is generated from
`drm/drm_fourcc.h` by a small parser, because `translate-c` cannot expand many
of that header's token-pasting modifier macros. The rest of the code is normal
Zig: ownership is explicit and object property sets are exposed by name.

The library implements the low-level UAPI, KMS object wrappers and the atomic
request builder.

## Regenerating generated sources

```sh
./tools/update-uapi.sh
./tools/gen-fourcc.py
```

The first script runs `zig translate-c` over the host's `drm/drm.h` and
`drm/drm_mode.h`. The second parses `drm/drm_fourcc.h`. Review the diff after a
kernel header update.

## CI and releases

The GitHub Actions workflow runs on Linux with Zig 0.17.1:

```sh
zig fmt --check src tests examples build.zig
zig build check --summary all
zig build
zig build -Doptimize=ReleaseSafe
```

`v0.1.2` is tagged. See `RELEASING.md` for the release checklist.

Releases use explicit semver tags and every user-visible change is recorded in
`CHANGELOG.md`. Between tags, changes to the core `Device`, `AtomicRequest` and
`Event` types are additive unless a breaking change is called out in the
changelog. Consumers that pin a tag or commit therefore do not follow `main`.

## Layout

```
src/
  drm.zig          public root module
  handles.zig      typed connector/crtc/plane/fb/property ids
  uapi.zig         generated Linux DRM UAPI declarations
  fourcc.zig       generated pixel formats and modifiers
  format_names.zig human-readable format/modifier names
  device.zig       device fd, caps, auth, PRIME, blobs, framebuffers
  resources.zig    GETRESOURCES, plane ids, CRTC filters
  connector.zig    connector, modes, encoders, property set
  encoder.zig      encoders
  crtc.zig         CRTCs, gamma, sequence
  plane.zig        planes, formats, IN_FORMATS
  property.zig     property metadata, enums, blobs, name index
  property_value.zig typed, allocation-free property values
  atomic.zig       atomic request builder and fence helpers
  legacy.zig       legacy SETCRTC/SETPLANE/PAGE_FLIP/SETPROPERTY
  framebuffer.zig  multi-plane framebuffer descriptors
  dumb.zig         dumb buffers + framebuffer creation
  event.zig        buffered page-flip/vblank/sequence events
  syncobj.zig      sync objects and timeline fences
  lease.zig        mode-object leases and typed resources
  writeback.zig    writeback connector helpers
  vblank.zig       legacy vblank waiting
  node.zig         /dev/dri enumeration, sysfs and node identity
  enumerate.zig    one DeviceInfo per primary GPU
  mode.zig         mode/refresh helpers
  types.zig        KMS object types and enums
examples/
  info.zig         read-only inspection tool
  modeset.zig      minimal atomic modeset
  consumer/        standalone package-consumer smoke test
tests/             unit tests; imported by tests/root.zig
tools/
  update-uapi.sh   regenerate uapi.zig
  gen-fourcc.py    regenerate fourcc.zig
  check-package.sh verify external package consumption
```

## License

MIT. The generated UAPI declarations are derived from the Linux DRM UAPI
headers, which are distributed under the MIT license. See `LICENSE`.
