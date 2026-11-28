# drm-zig

[![CI](https://github.com/cyperlink404/drm-zig/actions/workflows/ci.yml/badge.svg)](https://github.com/cyperlink404/drm-zig/actions/workflows/ci.yml)
[![KMS](https://github.com/cyperlink404/drm-zig/actions/workflows/kms.yml/badge.svg)](https://github.com/cyperlink404/drm-zig/actions/workflows/kms.yml)

> **Status: experimental 0.x.** API may change between minor releases. KMS
> integration is tested on vkms in CI; real hardware modeset validation remains
> opt-in.

A small, dependency-free implementation of the Linux DRM/KMS userspace API for
Wayland compositor backends, written in Zig. It speaks the DRM UAPI directly and
does **not** link to libdrm.

Current release: **0.2.0** (Linux, Zig 0.17.x).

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
| CI | Linux + Zig 0.17.1, unit tests in Debug/ReleaseFast, package consumer, aarch64 cross-compile, vkms KMS integration |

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
module; `src/` contains no test-only code. The unit tests include UAPI struct
layout and ioctl-number checks; a foreign-target build such as
`zig build test -Dtarget=aarch64-linux-gnu` type-checks those assertions for
another ABI.

The optional KMS integration test exercises real ioctls on a free device,
typically vkms. It takes DRM master, performs a modeset/page flip, tests the
cursor plane and DMA-BUF import, then restores the saved state:

```sh
sudo modprobe vkms
zig build test-kms -- /dev/dri/card1
```

The separate `KMS` GitHub Actions workflow loads vkms and runs this test on
GitHub-hosted Ubuntu for pushes, pull requests and a weekly schedule. It can
also be triggered manually with `gh workflow run kms.yml`. Local real-hardware
modeset validation remains opt-in; use a dedicated vkms card or spare device
rather than a card driving your desktop.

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
        .url = "git+https://github.com/cyperlink404/drm-zig#v0.2.0",
        .hash = "...", // run: zig fetch --save git+https://github.com/cyperlink404/drm-zig#v0.2.0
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

`Device` owns its fd. Treat it as a **move-only** handle: keep one owner,
pass `*Device` to KMS objects, and do not copy the struct (Zig does not have
Rust-style move checking). Use `Device.move()` to transfer the whole handle,
`Device.takeFd()` to transfer only the fd, or `Device.clone()` when a
duplicated fd is really required. Wrapper objects (`Connector`, `Crtc`,
`Plane`, `DumbBuffer`, `Framebuffer`, `ScanoutBuffer`, `Lease`, ...) are tied
to the device that produced them. Objects that retain the device pointer
(`DumbBuffer`, `Framebuffer`, `ScanoutBuffer`) must be destroyed before
`dev.close()`, and the device must stay at the same address for as long as
they are alive. The owning wrapper structs are copyable too, so do not copy
them after creation.

Resource cleanup distinguishes recoverable and best-effort paths. For example,
`Framebuffer.destroy()` returns an error if `RMFB` is rejected (often because
the framebuffer is still attached to a plane), while
`Framebuffer.deinit()`/`destroyBestEffort()` ignore the error for `defer`
blocks. Detach a framebuffer from active KMS state before destroying it.

Ioctl errors are mapped to typed errors such as `Timeout` (syncobj deadlines),
`NoSpace` (atomic bandwidth/resource rejection), `Busy`, `AccessDenied` and
`WouldBlock`. The raw kernel errno from the most recent ioctl is kept in
`Device.last_errno` for logging. `takeFd`, `clone` and any ioctl wrapper on
an already-closed handle return `error.DeviceClosed`; the ioctl wrapper checks
this before issuing the syscall, so `last_errno` is left unchanged. `EINTR`
from `ioctl`, event `poll` and event `read` is retried internally and is not
returned to the caller.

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

A connector's possible-CRTC mask can be resolved directly from the filter:

```zig
const mask = try connector.possibleCrtcs(&dev) orelse return error.NoEncoder;
const filter = drm.CrtcListFilter{ .mask = mask };
const crtcs = try filter.crtcs(&res, allocator);
defer allocator.free(crtcs);
```

`res.filterCrtcs(filter, allocator)` is equivalent. `possibleCrtcs` returns
`null` when the connector has no encoders; a zero mask means encoders exist but
none can drive a CRTC. `connector.possibleCrtcIds(&dev, &res, allocator)` does
the mask-to-id resolution in one call.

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
defer fb.deinit(); // best-effort; fb.destroy() returns errors

const mode_blob = try dev.createPropertyBlob(std.mem.asBytes(&mode.info));
defer dev.destroyPropertyBlob(mode_blob) catch {};

var req = drm.AtomicRequest.init(allocator);
defer req.deinit();

try req.set(.{ .connector = conn.id }, (try conn.props.require("CRTC_ID")).id, crtc.id.value());
try req.set(.{ .crtc = crtc.id }, (try crtc.props.require("MODE_ID")).id, mode_blob.value());
try req.set(.{ .crtc = crtc.id }, (try crtc.props.require("ACTIVE")).id, 1);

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

For DMA-BUF/EGL import, `importFramebuffer` performs `PRIME_FD_TO_HANDLE` for
each plane, creates the framebuffer with `ADDFB2`, and closes the temporary GEM
handles on both success and failure. The source fds remain owned by the caller:

```zig
const planes = [_]drm.DmaBufPlane{.{
    .fd = dmabuf_fd,
    .pitch = pitch,
    .offset = 0,
    .modifier = modifier,
}};
var imported = try drm.importFramebuffer(&dev, .{
    .width = width,
    .height = height,
    .format = drm.fourcc.XRGB8888,
    .planes = &planes,
    .with_modifiers = true,
});
defer imported.deinit();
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

When the main loop already polls the fd, use `reader.nextReady()` (or its
compatibility alias `reader.drain()`) to take one ready event without blocking.
After a poll, repeated `reader.pop()` calls consume events already buffered by
an earlier read without issuing another poll or read. Both return `null` when
nothing is available. Event reads and waits retry `EINTR` internally; an
interrupted syscall is never returned as an error. A non-negative
`reader.wait(timeout)` is an absolute monotonic deadline, so repeated `EINTR`
interruptions do not restart the full timeout. `nextReady()`/`wait()` also map
a non-blocking `EAGAIN` race to `null`.

An atomic commit that touches multiple CRTCs produces one page-flip event per
CRTC. All of them carry the same `user_data`, so use `flip.crtc_id` to find the
output that completed:

```zig
.page_flip => |flip| {
    const output = outputs.get(flip.crtc_id) orelse continue;
    output.frameCompleted(flip.user_data);
},
```

### Sync objects and explicit fences

```zig
const sync = try drm.syncobj.create(&dev, .{});
defer drm.syncobj.destroy(&dev, sync) catch {};

try drm.syncobj.signal(&dev, &.{sync});
_ = try drm.syncobj.wait(&dev, &.{sync}, -1, .{});

try plane.setInFence(&req, in_fd);
try crtc.setOutFence(&req, &out_fd);
```

`setInFence` and `setOutFence` look up `IN_FENCE_FD` / `OUT_FENCE_PTR`
themselves. Fd ownership stays with the caller: drm-zig neither closes the
input fence nor takes ownership of the output fence. A finite syncobj wait that
expires returns `error.Timeout`.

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
request builder. `Device` and `Lease` expose `deinit()` aliases for
`close()`. `Framebuffer.deinit()` is a best-effort alias for
`destroyBestEffort()`; call `Framebuffer.destroy()` when the cleanup result
matters.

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

`v0.2.0` is tagged. See `RELEASING.md` for the release checklist.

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
  types.zig        KMS object types and enums
  core/
    device.zig     device fd, caps, auth, PRIME, blobs, framebuffers
    node.zig       /dev/dri enumeration, sysfs and node identity
    enumerate.zig  one DeviceInfo per primary GPU
  kms/
    resources.zig  GETRESOURCES, plane ids, CRTC filters
    connector.zig  connector, modes, encoders, property set
    encoder.zig    encoders
    crtc.zig       CRTCs, gamma, sequence
    plane.zig      planes, formats, IN_FORMATS
    property.zig   property metadata, enums, blobs, name index
    property_value.zig typed, allocation-free property values
    atomic.zig     atomic request builder and fence helpers
    legacy.zig     legacy SETCRTC/SETPLANE/PAGE_FLIP/SETPROPERTY
    lease.zig      mode-object leases and typed resources
    writeback.zig  writeback connector helpers
    vblank.zig     legacy vblank waiting
    mode.zig       mode/refresh helpers
  memory/
    framebuffer.zig multi-plane framebuffer descriptors
    dumb.zig        dumb buffers + framebuffer creation
  sync/
    syncobj.zig     sync objects and timeline fences
  event/
    reader.zig      buffered page-flip/vblank/sequence events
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
