//! DRM sync objects and timeline fences.

const std = @import("std");
const posix = std.posix;
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;

pub const Handle = u32;

pub const CreateFlags = packed struct(u32) {
    signaled: bool = false,
    _: u31 = 0,
};

pub const WaitFlags = packed struct(u32) {
    wait_all: bool = false,
    wait_for_submit: bool = false,
    wait_available: bool = false,
    _: u29 = 0,
};

pub const HandleToFdFlags = packed struct(u32) {
    export_sync_file: bool = false,
    timeline: bool = false,
    _: u30 = 0,
};

pub const FdToHandleFlags = packed struct(u32) {
    import_sync_file: bool = false,
    timeline: bool = false,
    _: u30 = 0,
};

pub const QueryFlags = packed struct(u32) {
    last_submitted: bool = false,
    _: u31 = 0,
};

pub fn create(device: *Device, flags: CreateFlags) !Handle {
    var args: uapi.struct_drm_syncobj_create = .{
        .flags = @bitCast(flags),
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_CREATE, &args);
    return args.handle;
}

pub fn destroy(device: *Device, handle: Handle) !void {
    var args: uapi.struct_drm_syncobj_destroy = .{ .handle = handle };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_DESTROY, &args);
}

/// Export a syncobj (or timeline point) as a file descriptor. The returned fd
/// is owned by the caller.
pub fn handleToFd(
    device: *Device,
    handle: Handle,
    flags: HandleToFdFlags,
    point: u64,
) !posix.fd_t {
    var args: uapi.struct_drm_syncobj_handle = .{
        .handle = handle,
        .flags = @bitCast(flags),
        .point = point,
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_HANDLE_TO_FD, &args);
    return args.fd;
}

/// Import a sync file fd as a syncobj handle. The fd remains owned by the
/// caller; the returned handle is owned by the caller and must be released
/// with `destroy`.
pub fn fdToHandle(
    device: *Device,
    fd: posix.fd_t,
    flags: FdToHandleFlags,
    point: u64,
) !Handle {
    var args: uapi.struct_drm_syncobj_handle = .{
        .fd = fd,
        .flags = @bitCast(flags),
        .point = point,
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_FD_TO_HANDLE, &args);
    return args.handle;
}

/// Wait on binary sync objects. Returns the index of the first signaled
/// object. `timeout_ns` is a relative timeout; use -1 to wait forever.
/// A finite timeout that expires returns `error.Timeout`.
pub fn wait(
    device: *Device,
    handles: []const Handle,
    timeout_ns: i64,
    flags: WaitFlags,
) !u32 {
    if (handles.len == 0) return error.InvalidArgument;

    var args: uapi.struct_drm_syncobj_wait = .{
        .handles = @intFromPtr(handles.ptr),
        .timeout_nsec = timeout_ns,
        .count_handles = std.math.cast(u32, handles.len) orelse return error.InvalidArgument,
        .flags = @bitCast(flags),
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_WAIT, &args);
    return args.first_signaled;
}

pub fn reset(device: *Device, handles: []const Handle) !void {
    if (handles.len == 0) return error.InvalidArgument;
    var args: uapi.struct_drm_syncobj_array = .{
        .handles = @intFromPtr(handles.ptr),
        .count_handles = std.math.cast(u32, handles.len) orelse return error.InvalidArgument,
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_RESET, &args);
}

pub fn signal(device: *Device, handles: []const Handle) !void {
    if (handles.len == 0) return error.InvalidArgument;
    var args: uapi.struct_drm_syncobj_array = .{
        .handles = @intFromPtr(handles.ptr),
        .count_handles = std.math.cast(u32, handles.len) orelse return error.InvalidArgument,
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_SIGNAL, &args);
}

/// Wait on timeline sync objects. `points` must have the same length as
/// `handles`. Returns the index of the first signaled object.
/// A finite timeout that expires returns `error.Timeout`.
pub fn timelineWait(
    device: *Device,
    handles: []const Handle,
    points: []const u64,
    timeout_ns: i64,
    flags: WaitFlags,
) !u32 {
    if (handles.len == 0 or handles.len != points.len) return error.InvalidArgument;

    var args: uapi.struct_drm_syncobj_timeline_wait = .{
        .handles = @intFromPtr(handles.ptr),
        .points = @intFromPtr(points.ptr),
        .timeout_nsec = timeout_ns,
        .count_handles = std.math.cast(u32, handles.len) orelse return error.InvalidArgument,
        .flags = @bitCast(flags),
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_TIMELINE_WAIT, &args);
    return args.first_signaled;
}

pub fn timelineSignal(
    device: *Device,
    handles: []const Handle,
    points: []const u64,
) !void {
    if (handles.len == 0 or handles.len != points.len) return error.InvalidArgument;

    var args: uapi.struct_drm_syncobj_timeline_array = .{
        .handles = @intFromPtr(handles.ptr),
        .points = @intFromPtr(points.ptr),
        .count_handles = std.math.cast(u32, handles.len) orelse return error.InvalidArgument,
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_TIMELINE_SIGNAL, &args);
}

/// Query the current timeline point of each sync object into `points`.
pub fn timelineQuery(
    device: *Device,
    handles: []const Handle,
    points: []u64,
    flags: QueryFlags,
) !void {
    if (handles.len == 0 or handles.len != points.len) return error.InvalidArgument;

    var args: uapi.struct_drm_syncobj_timeline_array = .{
        .handles = @intFromPtr(handles.ptr),
        .points = @intFromPtr(points.ptr),
        .count_handles = std.math.cast(u32, handles.len) orelse return error.InvalidArgument,
        .flags = @bitCast(flags),
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_QUERY, &args);
}

pub fn transfer(
    device: *Device,
    src_handle: Handle,
    dst_handle: Handle,
    src_point: u64,
    dst_point: u64,
) !void {
    var args: uapi.struct_drm_syncobj_transfer = .{
        .src_handle = src_handle,
        .dst_handle = dst_handle,
        .src_point = src_point,
        .dst_point = dst_point,
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_TRANSFER, &args);
}

pub fn eventfd(
    device: *Device,
    handle: Handle,
    point: u64,
    fd: posix.fd_t,
) !void {
    var args: uapi.struct_drm_syncobj_eventfd = .{
        .handle = handle,
        .point = point,
        .fd = fd,
    };
    try device.ioctl(uapi.DRM_IOCTL_SYNCOBJ_EVENTFD, &args);
}
