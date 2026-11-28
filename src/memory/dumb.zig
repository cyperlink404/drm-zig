//! Dumb buffer allocation and scanout framebuffers.

const std = @import("std");
const posix = std.posix;
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const Framebuffer = @import("./framebuffer.zig").Framebuffer;
const handles = @import("../handles.zig");

/// A mapped dumb GEM buffer allocated on `device`.
///
/// The buffer borrows `device`; the device must remain open and at the same
/// address until `deinit`/`destroy` has run. Destroy any framebuffer created
/// from this buffer before releasing it.
pub const DumbBuffer = struct {
    device: *Device,
    handle: u32,
    width: u32,
    height: u32,
    bpp: u32,
    pitch: u32,
    size: u64,
    pixels: []align(std.heap.page_size_min) u8,

    pub fn create(device: *Device, width: u32, height: u32, bpp: u32) !DumbBuffer {
        var dumb: uapi.struct_drm_mode_create_dumb = .{
            .width = width,
            .height = height,
            .bpp = bpp,
        };
        try device.ioctl(uapi.DRM_IOCTL_MODE_CREATE_DUMB, &dumb);

        errdefer {
            var destroy_cmd: uapi.struct_drm_mode_destroy_dumb = .{ .handle = dumb.handle };
            device.ioctl(uapi.DRM_IOCTL_MODE_DESTROY_DUMB, &destroy_cmd) catch {};
        }

        var map: uapi.struct_drm_mode_map_dumb = .{ .handle = dumb.handle };
        try device.ioctl(uapi.DRM_IOCTL_MODE_MAP_DUMB, &map);

        if (dumb.size == 0) return error.InvalidDumbBuffer;
        const map_size = std.math.cast(usize, dumb.size) orelse
            return error.InvalidDumbBuffer;

        const pixels = try posix.mmap(
            null,
            map_size,
            .{ .READ = true, .WRITE = true },
            .{ .TYPE = .SHARED },
            device.fd,
            map.offset,
        );
        errdefer posix.munmap(pixels);

        return .{
            .device = device,
            .handle = dumb.handle,
            .width = width,
            .height = height,
            .bpp = bpp,
            .pitch = dumb.pitch,
            .size = dumb.size,
            .pixels = pixels,
        };
    }

    /// Destroy the dumb buffer, reporting a failed `DESTROY_DUMB` ioctl.
    /// On error the mapping and handle are left intact, so the caller can
    /// retry; `deinit` performs best-effort cleanup if the error is not
    /// actionable.
    pub fn destroy(self: *DumbBuffer) !void {
        var destroy_cmd: uapi.struct_drm_mode_destroy_dumb = .{ .handle = self.handle };
        try self.device.ioctl(uapi.DRM_IOCTL_MODE_DESTROY_DUMB, &destroy_cmd);
        posix.munmap(self.pixels);
        self.* = undefined;
    }

    /// Best-effort cleanup; use `destroy` when the ioctl result matters.
    /// Always releases the userspace mapping, even if the ioctl fails.
    pub fn deinit(self: *DumbBuffer) void {
        self.destroy() catch {
            posix.munmap(self.pixels);
            self.* = undefined;
        };
    }

    /// Create a scanout framebuffer for this buffer. The returned object owns
    /// the framebuffer id; call `destroy` when it is no longer scanned out.
    pub fn createFramebuffer(self: *const DumbBuffer, format: u32) !Framebuffer {
        return Framebuffer.createSingle(
            self.device,
            self.width,
            self.height,
            format,
            self.handle,
            self.pitch,
            0,
            null,
        );
    }

    /// Create a scanout framebuffer and return only its id. The caller owns
    /// the id and must remove it with `Device.removeFramebuffer`.
    pub fn framebuffer(self: *const DumbBuffer, format: u32) !handles.FramebufferId {
        const fb = try self.createFramebuffer(format);
        return fb.id;
    }

    /// Fill every pixel with `color`. The buffer is assumed to be a 32-bit
    /// packed format such as XRGB8888/ARGB8888.
    pub fn fill(self: *DumbBuffer, color: u32) void {
        std.debug.assert(self.bpp == 32);
        var y: usize = 0;
        while (y < self.height) : (y += 1) {
            const row = self.pixels[y * self.pitch ..][0..self.pitch];
            var x: usize = 0;
            while (x < self.width) : (x += 1) {
                const pixel = row[x * 4 ..][0..4];
                std.mem.writeInt(u32, pixel, color, .little);
            }
        }
    }
};

/// A dumb buffer together with the framebuffer that scans it out.
///
/// This is an owning, move-only composite: do not copy it after creation.
/// `deinit` destroys the framebuffer before releasing the underlying dumb
/// buffer, which avoids the common ordering mistake of destroying the buffer
/// while the framebuffer still references it.
pub const ScanoutBuffer = struct {
    dumb: DumbBuffer,
    framebuffer: Framebuffer,

    /// Allocate a dumb buffer and create a single-plane framebuffer for it.
    pub fn create(
        device: *Device,
        width: u32,
        height: u32,
        bpp: u32,
        format: u32,
    ) !ScanoutBuffer {
        var dumb = try DumbBuffer.create(device, width, height, bpp);
        errdefer dumb.deinit();

        const framebuffer = try dumb.createFramebuffer(format);
        return .{
            .dumb = dumb,
            .framebuffer = framebuffer,
        };
    }

    /// Destroy the framebuffer and then the dumb buffer, reporting errors.
    ///
    /// The CRTC/plane must no longer be scanning out this buffer, otherwise
    /// the kernel may reject `RMFB` with `error.Busy`. If framebuffer removal
    /// fails, both members are left intact. If dumb-buffer destruction fails
    /// after the framebuffer has been removed, the whole object is invalidated
    /// because it can no longer be used or retried safely.
    pub fn destroy(self: *ScanoutBuffer) !void {
        try self.framebuffer.destroy();

        // The framebuffer is gone now, so this object cannot be used as a
        // whole even if the dumb-buffer ioctl fails. Still unmap the buffer
        // before reporting the failure.
        self.dumb.destroy() catch |err| {
            self.dumb.deinit();
            self.* = undefined;
            return err;
        };
        self.* = undefined;
    }

    /// Best-effort cleanup. The CRTC/plane must no longer be scanning out this
    /// buffer, otherwise the kernel may reject `RMFB` and the framebuffer id
    /// can leak.
    pub fn deinit(self: *ScanoutBuffer) void {
        self.framebuffer.destroyBestEffort();
        self.dumb.deinit();
        self.* = undefined;
    }
};
