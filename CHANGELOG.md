# Changelog

## Unreleased

- Source tree: group non-generated modules under `core/`, `kms/`, `memory/`,
  `sync/` and `event/`. The public `drm` module and its re-exports are
  unchanged.
- Events: `parseEvent` and the buffered event reader now decode UAPI fields
  from bytes instead of casting the input slice to an aligned struct pointer.
  Unaligned event buffers are accepted, and malformed buffered events are
  discarded instead of leaving the reader stuck. `readEvent`/`waitEvent`
  return `error.DeviceClosed` for a closed handle, and `EventReader` documents
  that `EINTR` from poll/read is retried internally and never surfaced.
  `waitEvent` now treats a non-negative timeout as an absolute monotonic
  deadline, so an interrupted poll retries with the remaining time instead of
  restarting the full timeout.
- Device: document the move-only ownership contract, add `isOpen`, `move`,
  `takeFd` and `clone`, and add `error.DeviceClosed`. `ioctl` and
  `getDeviceInfo` now return `error.DeviceClosed` without touching the fd for
  a closed handle.
- Framebuffer: `destroy` now returns an error and leaves the object valid on
  failure; add `destroyBestEffort`/`deinit` for cleanup paths. This is
  source-breaking for `defer fb.destroy();` — use `defer fb.deinit();` when
  the result does not matter. Dumb buffers gained a checked `destroy` as well.
- Property: fix `enumName()` returning a slice into a by-value loop copy in
  optimized builds; names now borrow the property's enum storage.
- Tests: add UAPI struct-layout/ioctl-number checks, forced-misaligned event
  parsing, non-blocking event-reader coverage, closed-device handling,
  deadline-boundary checks and ownership/cleanup tests.
- Tests: run the KMS DMA-BUF import through a second DRM file so
  `PRIME_FD_TO_HANDLE` cannot return and close the source GEM handle.
- CI: add a `KMS` GitHub Actions workflow that loads vkms on a hosted Ubuntu
  runner and runs the integration test (atomic modeset, page flip, cursor and
  DMA-BUF import) on pushes, pull requests and a weekly schedule.

## 0.2.0 - 2026-11-28

This release supersedes the withdrawn `v0.1.3` tag. `Connector.possibleCrtcs()`
is source-breaking, so the changes are published as a minor release under
`0.x` semver.

- Device: map `ETIME`, `ENOSPC` and `EAGAIN` to `error.Timeout`,
  `error.NoSpace` and `error.WouldBlock`, and keep the raw errno in
  `Device.last_errno`. `Device.deinit()` is an alias for `close()`.
- Property: add `PropertySet.require(name)` returning `error.MissingProperty`.
- Connector: `possibleCrtcs()` now returns `?u32` so "no encoder" is distinct
  from a zero mask. This is a source-breaking change. Add
  `possibleCrtcIds()` for mask-to-id resolution.
- Framebuffer: add `DmaBufPlane`, `DmaBufDesc` and `importFramebuffer()` with
  automatic temporary GEM-handle cleanup. `Framebuffer.deinit()` is an alias
  for `destroy()`.
- Atomic: add `Plane.setInFence()` and `Crtc.setOutFence()` convenience
  methods. Fd ownership remains with the caller.
- Events: add `EventReader.nextReady()` and `EventReader.pop()`; `drain()` is
  retained as a compatibility alias. Document multi-CRTC page-flip routing.
- Build: add the opt-in `zig build test-kms -- /dev/dri/cardX` integration
  target for vkms and other free DRM devices. KMS integration coverage is
  limited; `check` compiles the target, but real modeset validation is opt-in
  and not part of default CI.
- Lease: `Lease.deinit()` is an alias for `close()`.

## 0.1.2 - 2026-11-28

- Atomic: `AtomicRequest.clear()` now keeps cleared objects and their property
  arrays in an internal pool, so clear-and-rebuild cycles with the same shape do
  not allocate after warm-up. `Object.clearRetainingCapacity()` is available for
  callers managing property sets directly.

## 0.1.1 - 2026-11-28

Additive changes; existing `open`, `fromFd`, `AtomicRequest`, `Device` and
`Event` usage keeps working.

- Device: add `OpenOptions`, `openWithOptions` and `fromFdWithOptions` so
  legacy-only drivers can be opened with `.require_atomic = false`. `open` and
  `fromFd` still require atomic modesetting.
- Atomic: reuse commit staging arrays inside `AtomicRequest`, removing
  per-frame allocations after capacity warm-up. Add `AtomicRequest.clear()` for
  request reuse.
- Resources: add `CrtcListFilter.crtcs()` as a shorthand for
  `Resources.filterCrtcs()`.
- Dumb buffers: add the RAII `ScanoutBuffer` pairing a dumb buffer with its
  framebuffer and destroying them in the correct order.
- Events: add non-blocking `EventReader.drain()` for compositor main loops.

## 0.1.0 - 2026-11-28

Initial standalone Zig package.

- Direct Linux DRM UAPI access without libdrm
- Device open, fd handoff, capabilities, auth, master, client info
- Device enumeration with sysfs, PCI ids, revision and node pairing
- Node type and dev major/minor identity
- KMS resource, connector, encoder, CRTC and plane enumeration
- Connector `getCurrent` / explicit `force_probe`
- Typed object ids and typed property values
- Property metadata, enums, ranges, blobs, kind/name index
- Atomic commits with multi-plane framebuffers and modifiers
- `IN_FORMATS` parsing and format/modifier names
- Dumb buffers, ADDFB/ADDFB2, GETFB/GETFB2, RMFB, CLOSEFB, DIRTYFB
- PRIME fd/GEM handle exchange, GEM flink/open/close
- Buffered page-flip/vblank/CRTC-sequence event queue
- Legacy modeset, cursor, gamma and page-flip helpers
- Vblank wait and CRTC sequence get/queue
- Sync objects, timeline points and atomic fence helpers
- DRM leases and typed lease resources
- Writeback connector helpers
- Public `drm` module consumable as a Zig package dependency
- `drm-info` and `drm-modeset` examples

Out of scope for the core library: `DrmOutput`/`DrmCompositor`, GBM/EGL/Vulkan,
udev hotplug and libseat/logind session management.
