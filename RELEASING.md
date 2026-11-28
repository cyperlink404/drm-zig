# Releasing drm-zig

This project is a Zig source package; there is no binary ABI to publish. A
release is a git tag plus a package tarball/URL that consumers reference from
`build.zig.zon`.

## Checklist

1. **Update the version**
   - `build.zig.zon` `.version`
   - `src/drm.zig` `pub const version`
   - `CHANGELOG.md` heading and notes

2. **Run the local checks**

   ```sh
   zig build check
   cd examples/consumer && zig build run && cd ../..
   ```

   `zig build check` runs the unit tests and the external-package smoke test.

3. **Verify the package tarball**

   ```sh
   cd ..
   tar --exclude='drm-zig/.zig-cache' \
       --exclude='drm-zig/zig-out' \
       --exclude='drm-zig/examples/consumer/.zig-cache' \
       --exclude='drm-zig/examples/consumer/zig-out' \
       -czf /tmp/drm-zig-<version>.tar.gz drm-zig

   cd /tmp
   zig fetch --save=drm_zig /tmp/drm-zig-<version>.tar.gz
   ```

   Then build a tiny consumer that imports `drm_dep.module("drm")`.

4. **Commit and tag**

   ```sh
   git add .
   git commit -m "drm-zig <version>"
   git tag -a v<version> -m "drm-zig <version>"
   git remote add origin <git-url>
   git push -u origin main --tags
   ```

5. **Consumer dependency URL**

   After the tag exists, consumers can use:

   ```zig
   .drm_zig = .{
       .url = "git+https://example.com/<owner>/drm-zig#v<version>",
       .hash = "...", // from `zig fetch --save`
   },
   ```

## API stability

The package follows semver starting at `0.1.0`. During `0.x`, breaking API
changes are allowed; call them out in `CHANGELOG.md`. Prefer additive changes
for the core `Device`, `AtomicRequest` and `Event` types, and keep `CHANGELOG.md`
explicit about anything that is not source-compatible. The strongly typed object
handles introduced in `0.1.0` were one breaking change.

## Out of scope

The release intentionally does not include a C ABI, vendor-specific libdrm
helpers, or the higher-level `DrmOutput`/`DrmCompositor`, GBM/EGL/Vulkan,
udev/libseat layers.
