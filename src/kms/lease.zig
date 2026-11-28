//! DRM mode-object leases.

const std = @import("std");
const posix = std.posix;
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const handles = @import("../handles.zig");
const resources_mod = @import("./resources.zig");

pub const Lease = struct {
    lessee_id: handles.LesseeId,
    fd: posix.fd_t,

    pub fn close(self: *Lease) void {
        if (self.fd >= 0) {
            _ = std.os.linux.close(self.fd);
            self.fd = -1;
        }
    }

    /// Alias for `close`, for generic cleanup code.
    pub fn deinit(self: *Lease) void {
        self.close();
    }
};

/// Typed mode objects included in a lease.
///
/// Every slice is allocated with the allocator passed to `getResources` and
/// owned by the caller. `deinit` releases all three.
pub const Resources = struct {
    crtcs: []handles.CrtcId,
    connectors: []handles.ConnectorId,
    planes: []handles.PlaneId,

    pub fn deinit(self: *Resources, allocator: std.mem.Allocator) void {
        allocator.free(self.crtcs);
        allocator.free(self.connectors);
        allocator.free(self.planes);
        self.* = undefined;
    }
};

/// Flags accepted by `create`. The kernel passes these to the new fd.
pub const CLOEXEC: u32 = @bitCast(posix.O{ .CLOEXEC = true });

/// Create a lease for the given object ids. The caller owns the returned fd
/// and must close it with `Lease.close`.
pub fn create(device: *Device, objects: []const u32, flags: u32) !Lease {
    var args: uapi.struct_drm_mode_create_lease = .{
        .object_ids = if (objects.len == 0) 0 else @intFromPtr(objects.ptr),
        .object_count = std.math.cast(u32, objects.len) orelse return error.InvalidArgument,
        .flags = flags,
    };
    try device.ioctl(uapi.DRM_IOCTL_MODE_CREATE_LEASE, &args);
    return .{
        .lessee_id = handles.LesseeId.from(args.lessee_id),
        .fd = @intCast(args.fd),
    };
}

/// List active lessee ids of the current master.
pub fn list(device: *Device, allocator: std.mem.Allocator) ![]handles.LesseeId {
    var args: uapi.struct_drm_mode_list_lessees = .{};
    try device.ioctl(uapi.DRM_IOCTL_MODE_LIST_LESSEES, &args);

    if (args.count_lessees == 0) return allocator.alloc(handles.LesseeId, 0);

    const data = try allocator.alloc(u32, args.count_lessees);
    defer allocator.free(data);

    args.lessees_ptr = @intFromPtr(data.ptr);
    args.count_lessees = @intCast(data.len);
    try device.ioctl(uapi.DRM_IOCTL_MODE_LIST_LESSEES, &args);

    if (args.count_lessees > data.len) return error.ResourceChanged;

    const out = try allocator.alloc(handles.LesseeId, args.count_lessees);
    for (data[0..args.count_lessees], 0..) |id, i| {
        out[i] = handles.LesseeId.from(id);
    }
    return out;
}

/// Query the object ids included in the lease associated with `device`.
pub fn get(device: *Device, allocator: std.mem.Allocator) ![]u32 {
    var args: uapi.struct_drm_mode_get_lease = .{};
    try device.ioctl(uapi.DRM_IOCTL_MODE_GET_LEASE, &args);

    if (args.count_objects == 0) return allocator.alloc(u32, 0);

    const data = try allocator.alloc(u32, args.count_objects);
    defer allocator.free(data);

    args.objects_ptr = @intFromPtr(data.ptr);
    args.count_objects = @intCast(data.len);
    try device.ioctl(uapi.DRM_IOCTL_MODE_GET_LEASE, &args);

    if (args.count_objects > data.len) return error.ResourceChanged;

    const out = try allocator.alloc(u32, args.count_objects);
    @memcpy(out, data[0..args.count_objects]);
    return out;
}

/// Query the typed mode objects included in the lease associated with
/// `device`.
///
/// The kernel's lease object list is matched against the resources reported
/// by the device, so objects that are not part of the lease are omitted.
/// The caller owns the result and must call `Resources.deinit`.
pub fn getResources(device: *Device, allocator: std.mem.Allocator) !Resources {
    const objects = try get(device, allocator);
    defer allocator.free(objects);

    var all = try resources_mod.get(device, allocator);
    defer all.deinit(allocator);

    const all_planes = try resources_mod.planeIds(device, allocator);
    defer allocator.free(all_planes);

    const crtcs = try filterLeased(handles.CrtcId, all.crtcs, objects, allocator);
    errdefer allocator.free(crtcs);
    const connectors = try filterLeased(handles.ConnectorId, all.connectors, objects, allocator);
    errdefer allocator.free(connectors);
    const planes = try filterLeased(handles.PlaneId, all_planes, objects, allocator);
    errdefer allocator.free(planes);

    return .{ .crtcs = crtcs, .connectors = connectors, .planes = planes };
}

fn filterLeased(
    comptime Id: type,
    ids: []const Id,
    leased: []const u32,
    allocator: std.mem.Allocator,
) ![]Id {
    var count: usize = 0;
    for (ids) |id| {
        if (containsId(leased, id.value())) count += 1;
    }

    const out = try allocator.alloc(Id, count);
    var write: usize = 0;
    for (ids) |id| {
        if (!containsId(leased, id.value())) continue;
        out[write] = id;
        write += 1;
    }
    return out;
}

fn containsId(ids: []const u32, id: u32) bool {
    return std.mem.indexOfScalar(u32, ids, id) != null;
}

pub fn revoke(device: *Device, lessee_id: handles.LesseeId) !void {
    var args: uapi.struct_drm_mode_revoke_lease = .{ .lessee_id = lessee_id.value() };
    try device.ioctl(uapi.DRM_IOCTL_MODE_REVOKE_LEASE, &args);
}
