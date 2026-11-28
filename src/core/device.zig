//! Low-level DRM device handling.

const std = @import("std");
const linux = std.os.linux;
const posix = std.posix;
const uapi = @import("../uapi.zig");
const node_mod = @import("./node.zig");
const handles = @import("../handles.zig");

pub const Error = error{
    AccessDenied,
    DeviceNotFound,
    DeviceClosed,
    NotDrmDevice,
    AtomicNotSupported,
    Busy,
    InvalidArgument,
    NotSupported,
    OutOfMemory,
    ResourceChanged,
    Timeout,
    NoSpace,
    WouldBlock,
    IoctlFailed,
};

pub const Version = struct {
    major: u32,
    minor: u32,
    patchlevel: u32,
    name_buf: [64]u8 = undefined,
    name_len: usize = 0,
    date_buf: [64]u8 = undefined,
    date_len: usize = 0,
    desc_buf: [128]u8 = undefined,
    desc_len: usize = 0,

    pub fn name(self: *const Version) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    pub fn date(self: *const Version) []const u8 {
        return self.date_buf[0..self.date_len];
    }

    pub fn description(self: *const Version) []const u8 {
        return self.desc_buf[0..self.desc_len];
    }
};

pub const Capability = enum(u64) {
    dumb_buffer = 1,
    vblank_high_crtc = 2,
    dumb_preferred_depth = 3,
    dumb_prefer_shadow = 4,
    prime = 5,
    timestamp_monotonic = 6,
    async_page_flip = 7,
    cursor_width = 8,
    cursor_height = 9,
    addfb2_modifiers = 16,
    page_flip_target = 17,
    crtc_in_vblank_event = 18,
    syncobj = 19,
    syncobj_timeline = 20,
    atomic_async_page_flip = 21,
    cursor_plane_hotspot = 22,
};

pub const ClientCapability = enum(u64) {
    stereo_3d = 1,
    universal_planes = 2,
    atomic = 3,
    aspect_ratio = 4,
    writeback_connectors = 5,
    cursor_plane_hotspot = 6,
    plane_color_pipeline = 7,
};

/// Flags for `Device.primeHandleToFd`.
pub const PrimeFlag = struct {
    pub fn cloexec() u32 {
        return @bitCast(posix.O{ .CLOEXEC = true });
    }

    pub fn readWrite() u32 {
        return @bitCast(posix.O{ .ACCMODE = .RDWR });
    }
};

/// An owned DRM file descriptor and its per-fd event read buffer.
///
/// Ownership rules:
///
/// * A `Device` owns its fd. Zig structs are copyable, so treat `Device` as a
///   move-only handle by convention: keep one owner and pass `*Device` to the
///   rest of the library. Do not copy a `Device` value.
/// * Use `move` to transfer the whole handle (including buffered events),
///   `takeFd` to transfer only fd ownership, or `clone` to duplicate the
///   underlying file description when a second independent handle is really
///   needed.
/// * KMS wrapper objects are tied to the device that produced them. Objects
///   that retain the device pointer (`DumbBuffer`, `Framebuffer`,
///   `ScanoutBuffer`) must be destroyed before calling `close`; all wrapper
///   data should be treated as invalid afterwards. Do not move the `Device`
///   value to a different address while such objects are alive.
/// * `close` is idempotent for a single `Device` value, but it cannot protect
///   against two independently copied owners of the same fd.
pub const Device = struct {
    /// Options for `openWithOptions` and `fromFdWithOptions`.
    pub const OpenOptions = struct {
        /// Request `DRM_CLIENT_CAP_ATOMIC` and fail with
        /// `error.AtomicNotSupported` when the driver does not support it.
        ///
        /// Set this to false for legacy-only drivers/backends. Atomic commits
        /// are unavailable in that case.
        require_atomic: bool = true,
        /// Request `DRM_CLIENT_CAP_UNIVERSAL_PLANES`. Atomic clients get this
        /// capability implicitly from the kernel; it is primarily useful for
        /// legacy clients that want to enumerate all planes.
        universal_planes: bool = true,
    };

    fd: posix.fd_t = -1,
    /// Errno from the most recent `ioctl` call, including the successful case
    /// (`.SUCCESS`). Useful for logging when an ioctl maps to `IoctlFailed`.
    last_errno: linux.E = .SUCCESS,
    /// Buffer for complete DRM events read from the fd. `read(2)` can return
    /// several events at once; `event.readEvent` consumes them one by one.
    event_buffer: [1024]u8 align(8) = undefined,
    event_start: usize = 0,
    event_end: usize = 0,

    /// Open a DRM control node and require atomic modesetting support.
    /// Render nodes cannot be used for KMS.
    pub fn open(path: []const u8) !Device {
        return openWithOptions(path, .{});
    }

    /// Open a DRM control node with explicit capability options. Pass
    /// `.require_atomic = false` to open devices that only support legacy
    /// modesetting. Render nodes cannot be used for KMS.
    pub fn openWithOptions(path: []const u8, options: Device.OpenOptions) !Device {
        const fd = try posix.openat(linux.AT.FDCWD, path, .{
            .ACCMODE = .RDWR,
            .CLOEXEC = true,
        }, 0);
        return fromFdWithOptions(fd, options);
    }

    /// Take ownership of an already-open DRM fd. This is the entry point for
    /// compositors that receive the device fd from libseat/logind.
    pub fn fromFd(fd: posix.fd_t) !Device {
        return fromFdWithOptions(fd, .{});
    }

    /// Take ownership of an already-open DRM fd with explicit capability
    /// options. The fd is closed if opening fails.
    pub fn fromFdWithOptions(fd: posix.fd_t, options: Device.OpenOptions) !Device {
        var dev = Device{ .fd = fd };
        errdefer dev.close();

        _ = try dev.getVersion();

        if (options.require_atomic) {
            dev.setClientCap(.atomic, true) catch |err| switch (err) {
                error.NotSupported, error.InvalidArgument => return error.AtomicNotSupported,
                else => return err,
            };
        }
        if (options.universal_planes) {
            try dev.setClientCap(.universal_planes, true);
        }

        return dev;
    }
    /// Close the fd and leave this `Device` closed. Calling `close` again on
    /// the same value is a no-op. See the type-level ownership notes.
    pub fn close(self: *Device) void {
        if (self.fd >= 0) {
            _ = linux.close(self.fd);
            self.fd = -1;
            self.event_start = 0;
            self.event_end = 0;
        }
    }

    /// Alias for `close`, for generic cleanup code.
    pub fn deinit(self: *Device) void {
        self.close();
    }

    /// True while this handle still owns an fd. Note that a closed `Device`
    /// value can still be copied; `isOpen` only describes this value.
    pub fn isOpen(self: *const Device) bool {
        return self.fd >= 0;
    }

    /// Explicitly move the whole `Device` handle, including any buffered
    /// events, into the returned value and leave `self` closed. Use this
    /// instead of assigning/copying a `Device`. Do not move a `Device` after
    /// child objects have captured its address.
    pub fn move(self: *Device) Device {
        const moved = self.*;
        self.fd = -1;
        self.event_start = 0;
        self.event_end = 0;
        return moved;
    }

    /// Give up ownership of the fd and leave this `Device` closed. The caller
    /// becomes responsible for closing the returned fd. Any events already
    /// buffered in this `Device` are discarded. Returns `error.DeviceClosed`
    /// when this handle has already been closed or its fd was taken.
    pub fn takeFd(self: *Device) Error!posix.fd_t {
        if (self.fd < 0) return error.DeviceClosed;

        const fd = self.fd;
        self.fd = -1;
        self.event_start = 0;
        self.event_end = 0;
        return fd;
    }

    /// Duplicate the device fd into a new independent `Device` handle.
    ///
    /// The duplicate shares the underlying open file description with the
    /// original, so DRM master state and the kernel event queue are shared;
    /// two readers will compete for the same events. The clone starts with an
    /// empty user-space event buffer, so events already read into the
    /// original's `event_buffer` are not visible through the clone. Normally a
    /// `Device` should have a single owner, so prefer `takeFd` for ownership
    /// transfer.
    pub fn clone(self: *const Device) Error!Device {
        if (self.fd < 0) return error.DeviceClosed;

        while (true) {
            const rc = linux.fcntl(self.fd, linux.F.DUPFD_CLOEXEC, 0);
            switch (linux.errno(rc)) {
                .SUCCESS => return .{ .fd = @intCast(rc) },
                .INTR => continue,
                .BADF => return error.DeviceClosed,
                .MFILE, .NFILE, .NOMEM => return error.OutOfMemory,
                else => return error.IoctlFailed,
            }
        }
    }

    /// Issue a DRM ioctl. `arg` must point to the UAPI argument struct.
    /// Returns `error.DeviceClosed` without issuing a syscall when this handle
    /// has been closed or its fd was taken. `EINTR` is retried internally and
    /// is never returned to the caller. The raw kernel errno from the last
    /// call is available in `last_errno`.
    pub fn ioctl(self: *Device, request: u32, arg: anytype) Error!void {
        if (self.fd < 0) return error.DeviceClosed;

        const arg_ptr: usize = @intFromPtr(arg);
        while (true) {
            const rc = linux.ioctl(self.fd, request, arg_ptr);
            self.last_errno = linux.errno(rc);
            switch (self.last_errno) {
                .SUCCESS => return,
                .INTR => continue,
                .ACCES, .PERM => return error.AccessDenied,
                .NOENT, .NODEV, .NXIO => return error.DeviceNotFound,
                .BUSY => return error.Busy,
                .INVAL => return error.InvalidArgument,
                .NOSYS, .OPNOTSUPP => return error.NotSupported,
                .NOMEM => return error.OutOfMemory,
                .TIME => return error.Timeout,
                .NOSPC => return error.NoSpace,
                .AGAIN => return error.WouldBlock,
                else => return error.IoctlFailed,
            }
        }
    }

    pub fn getVersion(self: *Device) Error!Version {
        var name_buf: [64]u8 = undefined;
        var date_buf: [64]u8 = undefined;
        var desc_buf: [128]u8 = undefined;

        var v: uapi.struct_drm_version = .{};
        v.name = @ptrCast(&name_buf);
        v.name_len = name_buf.len;
        v.date = @ptrCast(&date_buf);
        v.date_len = date_buf.len;
        v.desc = @ptrCast(&desc_buf);
        v.desc_len = desc_buf.len;

        try self.ioctl(uapi.DRM_IOCTL_VERSION, &v);

        return .{
            .major = @intCast(@max(v.version_major, 0)),
            .minor = @intCast(@max(v.version_minor, 0)),
            .patchlevel = @intCast(@max(v.version_patchlevel, 0)),
            .name_buf = name_buf,
            .name_len = @min(@as(usize, @intCast(v.name_len)), name_buf.len),
            .date_buf = date_buf,
            .date_len = @min(@as(usize, @intCast(v.date_len)), date_buf.len),
            .desc_buf = desc_buf,
            .desc_len = @min(@as(usize, @intCast(v.desc_len)), desc_buf.len),
        };
    }

    pub fn getCap(self: *Device, capability: Capability) Error!u64 {
        var cap: uapi.struct_drm_get_cap = .{
            .capability = @backingInt(capability),
        };
        try self.ioctl(uapi.DRM_IOCTL_GET_CAP, &cap);
        return cap.value;
    }

    pub const ClientInfo = struct {
        index: u32,
        authenticated: bool,
        pid: u64,
        uid: u64,
        magic: u64,
        ioctls: u64,
    };

    /// Read the driver's unique id (`GET_UNIQUE`). The caller owns the
    /// returned slice. This is legacy; on modern DRM drivers it may be empty.
    /// For PCI topology use sysfs instead.
    pub fn getBusId(self: *Device, allocator: std.mem.Allocator) ![]u8 {
        var unique: uapi.struct_drm_unique = .{};
        try self.ioctl(uapi.DRM_IOCTL_GET_UNIQUE, &unique);

        if (unique.unique_len == 0) return allocator.alloc(u8, 0);

        const data = try allocator.alloc(u8, @intCast(unique.unique_len));
        defer allocator.free(data);

        unique.unique = data.ptr;
        unique.unique_len = data.len;
        try self.ioctl(uapi.DRM_IOCTL_GET_UNIQUE, &unique);

        if (unique.unique_len > data.len) return error.ResourceChanged;

        const out = try allocator.alloc(u8, unique.unique_len);
        errdefer allocator.free(out);
        @memcpy(out, data[0..unique.unique_len]);

        // The kernel string is normally NUL-terminated; keep the useful part.
        const len = std.mem.indexOfScalar(u8, out, 0) orelse out.len;
        if (len != out.len) {
            const exact = try allocator.alloc(u8, len);
            errdefer allocator.free(exact);
            @memcpy(exact, out[0..len]);
            allocator.free(out);
            return exact;
        }
        return out;
    }

    pub fn getMagic(self: *Device) Error!u32 {
        var auth: uapi.struct_drm_auth = .{};
        try self.ioctl(uapi.DRM_IOCTL_GET_MAGIC, &auth);
        return auth.magic;
    }

    pub fn authMagic(self: *Device, magic: u32) Error!void {
        var auth: uapi.struct_drm_auth = .{ .magic = magic };
        try self.ioctl(uapi.DRM_IOCTL_AUTH_MAGIC, &auth);
    }

    /// Returns true when this fd currently owns the DRM master role.
    pub fn isMaster(self: *Device) Error!bool {
        self.authMagic(0) catch |err| switch (err) {
            error.AccessDenied => return false,
            error.InvalidArgument => return true,
            else => return err,
        };
        return true;
    }

    pub fn getClient(self: *Device, index: u32) Error!ClientInfo {
        var client: uapi.struct_drm_client = .{
            .idx = std.math.cast(c_int, index) orelse return error.InvalidArgument,
        };
        try self.ioctl(uapi.DRM_IOCTL_GET_CLIENT, &client);
        return .{
            .index = index,
            .authenticated = client.auth != 0,
            .pid = client.pid,
            .uid = client.uid,
            .magic = client.magic,
            .ioctls = client.iocs,
        };
    }

    /// Returns true when this client is authenticated to the DRM master.
    /// Mirrors libdrm's `drmGetClient`-based authentication check.
    pub fn authenticated(self: *Device) Error!bool {
        const client = try self.getClient(0);
        return client.authenticated;
    }

    /// Query sysfs for the node type, bus type, PCI ids and companion nodes.
    pub fn getDeviceInfo(
        self: *Device,
        allocator: std.mem.Allocator,
    ) !node_mod.DeviceInfo {
        if (self.fd < 0) return error.DeviceClosed;

        var buffer: [64]u8 = undefined;
        const proc_path = std.fmt.bufPrint(
            &buffer,
            "/proc/self/fd/{d}",
            .{self.fd},
        ) catch return error.NameTooLong;

        const link = try node_mod.readLinkAlloc(proc_path, allocator);
        defer allocator.free(link);

        const deleted_suffix = " (deleted)";
        const path = if (std.mem.endsWith(u8, link, deleted_suffix))
            link[0 .. link.len - deleted_suffix.len]
        else
            link;

        return node_mod.query(path, allocator);
    }

    pub fn setClientCap(self: *Device, capability: ClientCapability, value: bool) Error!void {
        var cap: uapi.struct_drm_set_client_cap = .{
            .capability = @backingInt(capability),
            .value = @intFromBool(value),
        };
        try self.ioctl(uapi.DRM_IOCTL_SET_CLIENT_CAP, &cap);
    }

    /// Become the DRM master for this device. Compositors normally do this
    /// through libseat/logind after taking over a session; this is exposed for
    /// simple standalone tests.
    pub fn setMaster(self: *Device) Error!void {
        var unused: u32 = 0;
        try self.ioctl(uapi.DRM_IOCTL_SET_MASTER, &unused);
    }

    pub fn dropMaster(self: *Device) Error!void {
        var unused: u32 = 0;
        try self.ioctl(uapi.DRM_IOCTL_DROP_MASTER, &unused);
    }

    /// Create a property blob from a byte slice. The caller owns the returned
    /// blob id and must destroy it with `destroyPropertyBlob`.
    pub fn createPropertyBlob(self: *Device, data: []const u8) Error!handles.BlobId {
        var blob: uapi.struct_drm_mode_create_blob = .{
            .data = if (data.len == 0) 0 else @intFromPtr(data.ptr),
            .length = std.math.cast(u32, data.len) orelse return error.InvalidArgument,
        };
        try self.ioctl(uapi.DRM_IOCTL_MODE_CREATEPROPBLOB, &blob);
        return handles.BlobId.from(blob.blob_id);
    }

    pub fn destroyPropertyBlob(self: *Device, blob_id: handles.BlobId) Error!void {
        var blob: uapi.struct_drm_mode_destroy_blob = .{ .blob_id = blob_id.value() };
        try self.ioctl(uapi.DRM_IOCTL_MODE_DESTROYPROPBLOB, &blob);
    }

    /// Read a property blob. The caller owns the returned slice.
    pub fn getPropertyBlob(
        self: *Device,
        blob_id: handles.BlobId,
        allocator: std.mem.Allocator,
    ) ![]u8 {
        var blob: uapi.struct_drm_mode_get_blob = .{ .blob_id = blob_id.value() };
        try self.ioctl(uapi.DRM_IOCTL_MODE_GETPROPBLOB, &blob);

        if (blob.length == 0) return allocator.alloc(u8, 0);

        const data = try allocator.alloc(u8, blob.length);
        defer allocator.free(data);

        blob.data = @intFromPtr(data.ptr);
        try self.ioctl(uapi.DRM_IOCTL_MODE_GETPROPBLOB, &blob);

        if (blob.length > data.len) return error.ResourceChanged;

        const result = try allocator.alloc(u8, blob.length);
        errdefer allocator.free(result);
        @memcpy(result, data[0..blob.length]);
        return result;
    }

    /// Add a framebuffer for a buffer object. For dumb buffers, `modifier`
    /// should be `null`; otherwise `DRM_MODE_FB_MODIFIERS` is set. The GEM
    /// handle remains owned by the caller.
    pub fn addFramebuffer(
        self: *Device,
        width: u32,
        height: u32,
        pixel_format: u32,
        handle: u32,
        pitch: u32,
        offset: u32,
        modifier: ?u64,
    ) Error!handles.FramebufferId {
        var fb: uapi.struct_drm_mode_fb_cmd2 = .{
            .width = width,
            .height = height,
            .pixel_format = pixel_format,
            .handles = .{ handle, 0, 0, 0 },
            .pitches = .{ pitch, 0, 0, 0 },
            .offsets = .{ offset, 0, 0, 0 },
        };
        if (modifier) |mod| {
            fb.flags = uapi.DRM_MODE_FB_MODIFIERS;
            fb.modifier = .{ mod, 0, 0, 0 };
        }
        try self.ioctl(uapi.DRM_IOCTL_MODE_ADDFB2, &fb);
        return handles.FramebufferId.from(fb.fb_id);
    }

    pub fn removeFramebuffer(self: *Device, fb_id: handles.FramebufferId) Error!void {
        var id = fb_id.value();
        try self.ioctl(uapi.DRM_IOCTL_MODE_RMFB, &id);
    }

    pub const FramebufferInfo = struct {
        id: handles.FramebufferId,
        width: u32,
        height: u32,
        pixel_format: u32,
        flags: u32,
        handles: [4]u32,
        pitches: [4]u32,
        offsets: [4]u32,
        modifiers: [4]u64,
    };

    /// Inspect a framebuffer, including the backing GEM handles and format
    /// modifiers. Useful when importing DMA-BUFs from another device.
    ///
    /// The returned GEM handles are owned by the caller and must be released
    /// with `closeGemHandle` when they are no longer needed.
    pub fn getFramebuffer(self: *Device, fb_id: handles.FramebufferId) Error!FramebufferInfo {
        var fb: uapi.struct_drm_mode_fb_cmd2 = .{ .fb_id = fb_id.value() };
        try self.ioctl(uapi.DRM_IOCTL_MODE_GETFB2, &fb);
        return .{
            .id = handles.FramebufferId.from(fb.fb_id),
            .width = fb.width,
            .height = fb.height,
            .pixel_format = fb.pixel_format,
            .flags = fb.flags,
            .handles = fb.handles,
            .pitches = fb.pitches,
            .offsets = fb.offsets,
            .modifiers = fb.modifier,
        };
    }

    /// Import a DMA-BUF fd as a GEM handle on this device. The returned GEM
    /// handle is owned by the caller and must be released with
    /// `closeGemHandle`; the fd is not closed.
    pub fn primeFdToHandle(self: *Device, fd: posix.fd_t, flags: u32) Error!u32 {
        var prime: uapi.struct_drm_prime_handle = .{
            .fd = fd,
            .flags = flags,
        };
        try self.ioctl(uapi.DRM_IOCTL_PRIME_FD_TO_HANDLE, &prime);
        return prime.handle;
    }

    /// Export a GEM handle as a DMA-BUF fd. The returned fd is owned by the
    /// caller and should be closed with `std.os.linux.close`.
    pub fn primeHandleToFd(self: *Device, handle: u32, flags: u32) Error!posix.fd_t {
        var prime: uapi.struct_drm_prime_handle = .{
            .handle = handle,
            .flags = flags,
        };
        try self.ioctl(uapi.DRM_IOCTL_PRIME_HANDLE_TO_FD, &prime);
        return prime.fd;
    }

    /// Give a GEM handle a global name (legacy GEM flink).
    pub fn flink(self: *Device, handle: u32) Error!u32 {
        var args: uapi.struct_drm_gem_flink = .{ .handle = handle };
        try self.ioctl(uapi.DRM_IOCTL_GEM_FLINK, &args);
        return args.name;
    }

    /// Open a GEM handle by its global flink name.
    pub fn openGem(self: *Device, name: u32) Error!u32 {
        var args: uapi.struct_drm_gem_open = .{ .name = name };
        try self.ioctl(uapi.DRM_IOCTL_GEM_OPEN, &args);
        return args.handle;
    }

    /// Drop a GEM handle returned by `primeFdToHandle` or another GEM ioctl.
    pub fn closeGemHandle(self: *Device, handle: u32) Error!void {
        var gem: uapi.struct_drm_gem_close = .{ .handle = handle };
        try self.ioctl(uapi.DRM_IOCTL_GEM_CLOSE, &gem);
    }

    pub fn dirtyFramebuffer(
        self: *Device,
        fb_id: handles.FramebufferId,
        clips: []const uapi.struct_drm_clip_rect,
    ) Error!void {
        var dirty: uapi.struct_drm_mode_fb_dirty_cmd = .{
            .fb_id = fb_id.value(),
            .num_clips = std.math.cast(u32, clips.len) orelse
                return error.InvalidArgument,
            .clips_ptr = if (clips.len == 0) 0 else @intFromPtr(clips.ptr),
        };
        try self.ioctl(uapi.DRM_IOCTL_MODE_DIRTYFB, &dirty);
    }

    /// Legacy cursor upload. Pass `handle = 0` to hide the cursor.
    pub fn setCursor(
        self: *Device,
        crtc_id: handles.CrtcId,
        handle: u32,
        width: u32,
        height: u32,
    ) Error!void {
        var cursor: uapi.struct_drm_mode_cursor = .{
            .flags = uapi.DRM_MODE_CURSOR_BO,
            .crtc_id = crtc_id.value(),
            .width = width,
            .height = height,
            .handle = handle,
        };
        try self.ioctl(uapi.DRM_IOCTL_MODE_CURSOR, &cursor);
    }

    /// Cursor upload with a hotspot, using the legacy CURSOR2 ioctl.
    pub fn setCursor2(
        self: *Device,
        crtc_id: handles.CrtcId,
        handle: u32,
        width: u32,
        height: u32,
        hot_x: i32,
        hot_y: i32,
    ) Error!void {
        var cursor: uapi.struct_drm_mode_cursor2 = .{
            .flags = uapi.DRM_MODE_CURSOR_BO,
            .crtc_id = crtc_id.value(),
            .width = width,
            .height = height,
            .handle = handle,
            .hot_x = hot_x,
            .hot_y = hot_y,
        };
        try self.ioctl(uapi.DRM_IOCTL_MODE_CURSOR2, &cursor);
    }

    pub fn moveCursor(self: *Device, crtc_id: handles.CrtcId, x: i32, y: i32) Error!void {
        var cursor: uapi.struct_drm_mode_cursor = .{
            .flags = uapi.DRM_MODE_CURSOR_MOVE,
            .crtc_id = crtc_id.value(),
            .x = x,
            .y = y,
        };
        try self.ioctl(uapi.DRM_IOCTL_MODE_CURSOR, &cursor);
    }

    pub const LegacyFramebufferInfo = struct {
        id: handles.FramebufferId,
        width: u32,
        height: u32,
        pitch: u32,
        bpp: u32,
        depth: u32,
        handle: u32,
    };

    /// Legacy ADDFB (depth/bpp) for single-planar buffers.
    pub fn addFramebufferLegacy(
        self: *Device,
        width: u32,
        height: u32,
        pitch: u32,
        bpp: u32,
        depth: u32,
        handle: u32,
    ) Error!handles.FramebufferId {
        var fb: uapi.struct_drm_mode_fb_cmd = .{
            .width = width,
            .height = height,
            .pitch = pitch,
            .bpp = bpp,
            .depth = depth,
            .handle = handle,
        };
        try self.ioctl(uapi.DRM_IOCTL_MODE_ADDFB, &fb);
        return handles.FramebufferId.from(fb.fb_id);
    }

    /// Legacy GETFB, returning the framebuffer metadata. The returned GEM
    /// handle is owned by the caller and must be released with
    /// `closeGemHandle`.
    pub fn getFramebufferLegacy(
        self: *Device,
        fb_id: handles.FramebufferId,
    ) Error!LegacyFramebufferInfo {
        var fb: uapi.struct_drm_mode_fb_cmd = .{ .fb_id = fb_id.value() };
        try self.ioctl(uapi.DRM_IOCTL_MODE_GETFB, &fb);
        return .{
            .id = handles.FramebufferId.from(fb.fb_id),
            .width = fb.width,
            .height = fb.height,
            .pitch = fb.pitch,
            .bpp = fb.bpp,
            .depth = fb.depth,
            .handle = fb.handle,
        };
    }

    /// Close a framebuffer without destroying its underlying GEM handles.
    /// This is useful with PRIME/imported buffers. Requires a recent kernel.
    pub fn closeFramebuffer(self: *Device, fb_id: handles.FramebufferId) Error!void {
        var args: uapi.struct_drm_mode_closefb = .{ .fb_id = fb_id.value() };
        try self.ioctl(uapi.DRM_IOCTL_MODE_CLOSEFB, &args);
    }
};

/// Options accepted by `Device.openWithOptions` / `Device.fromFdWithOptions`.
pub const OpenOptions = Device.OpenOptions;
