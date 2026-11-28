//! KMS resource enumeration (`DRM_IOCTL_MODE_GETRESOURCES`).

const std = @import("std");
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const handles = @import("../handles.zig");

/// A bitmask selecting CRTCs by their index in `Resources.crtcs`.
///
/// This matches the `possible_crtcs` masks reported by the kernel for
/// connectors and encoders: bit `n` refers to `resources.crtcs[n]`, not to a
/// raw CRTC object id.
pub const CrtcListFilter = struct {
    mask: u32,

    /// Test whether the CRTC at `index` in a resource list is selected.
    /// Indices outside the 32-bit mask are never selected.
    pub fn containsIndex(self: CrtcListFilter, index: usize) bool {
        if (index >= 32) return false;
        const shift: u5 = @intCast(index);
        return (self.mask & (@as(u32, 1) << shift)) != 0;
    }

    /// Test whether `crtc_id` is selected, using its position in
    /// `resources.crtcs` as the bit index. Unknown ids are not selected.
    pub fn contains(
        self: CrtcListFilter,
        crtc_id: handles.CrtcId,
        resources: *const Resources,
    ) bool {
        for (resources.crtcs, 0..) |id, index| {
            if (id == crtc_id) return self.containsIndex(index);
        }
        return false;
    }

    /// Return the CRTC ids selected by this filter, in resource-list order.
    /// The returned slice is allocated with `allocator` and owned by the
    /// caller. Shorthand for `resources.filterCrtcs(self, allocator)`.
    pub fn crtcs(
        self: CrtcListFilter,
        resources: *const Resources,
        allocator: std.mem.Allocator,
    ) ![]handles.CrtcId {
        return resources.filterCrtcs(self, allocator);
    }
};

pub const Resources = struct {
    fbs: []handles.FramebufferId,
    crtcs: []handles.CrtcId,
    connectors: []handles.ConnectorId,
    encoders: []handles.EncoderId,
    min_width: u32,
    max_width: u32,
    min_height: u32,
    max_height: u32,

    pub fn deinit(self: *Resources, allocator: std.mem.Allocator) void {
        allocator.free(self.fbs);
        allocator.free(self.crtcs);
        allocator.free(self.connectors);
        allocator.free(self.encoders);
        self.* = undefined;
    }

    /// Return the CRTC ids selected by `filter`, in resource-list order.
    ///
    /// The returned slice is allocated with `allocator` and owned by the
    /// caller. This does not issue any ioctls.
    pub fn filterCrtcs(
        self: *const Resources,
        filter: CrtcListFilter,
        allocator: std.mem.Allocator,
    ) ![]handles.CrtcId {
        var count: usize = 0;
        for (self.crtcs, 0..) |_, index| {
            if (filter.containsIndex(index)) count += 1;
        }

        const out = try allocator.alloc(handles.CrtcId, count);
        var write: usize = 0;
        for (self.crtcs, 0..) |id, index| {
            if (!filter.containsIndex(index)) continue;
            out[write] = id;
            write += 1;
        }
        return out;
    }
};

/// Enumerate plane object ids. Plane ids are not included in
/// `DRM_IOCTL_MODE_GETRESOURCES`; they have a separate ioctl.
pub fn planeIds(device: *Device, allocator: std.mem.Allocator) ![]handles.PlaneId {
    var res: uapi.struct_drm_mode_get_plane_res = .{};
    try device.ioctl(uapi.DRM_IOCTL_MODE_GETPLANERESOURCES, &res);

    const ids = try allocator.alloc(u32, res.count_planes);
    defer allocator.free(ids);

    res.plane_id_ptr = if (ids.len == 0) 0 else @intFromPtr(ids.ptr);
    res.count_planes = @intCast(ids.len);
    try device.ioctl(uapi.DRM_IOCTL_MODE_GETPLANERESOURCES, &res);

    if (res.count_planes > ids.len) return error.ResourceChanged;

    const out = try allocator.alloc(handles.PlaneId, res.count_planes);
    for (ids[0..res.count_planes], 0..) |id, i| {
        out[i] = handles.PlaneId.from(id);
    }
    return out;
}

pub fn get(device: *Device, allocator: std.mem.Allocator) !Resources {
    var res: uapi.struct_drm_mode_card_res = .{};
    try device.ioctl(uapi.DRM_IOCTL_MODE_GETRESOURCES, &res);

    const fbs = try allocator.alloc(u32, res.count_fbs);
    defer allocator.free(fbs);
    const crtcs = try allocator.alloc(u32, res.count_crtcs);
    defer allocator.free(crtcs);
    const connectors = try allocator.alloc(u32, res.count_connectors);
    defer allocator.free(connectors);
    const encoders = try allocator.alloc(u32, res.count_encoders);
    defer allocator.free(encoders);

    res.fb_id_ptr = if (fbs.len == 0) 0 else @intFromPtr(fbs.ptr);
    res.crtc_id_ptr = if (crtcs.len == 0) 0 else @intFromPtr(crtcs.ptr);
    res.connector_id_ptr = if (connectors.len == 0) 0 else @intFromPtr(connectors.ptr);
    res.encoder_id_ptr = if (encoders.len == 0) 0 else @intFromPtr(encoders.ptr);
    res.count_fbs = @intCast(fbs.len);
    res.count_crtcs = @intCast(crtcs.len);
    res.count_connectors = @intCast(connectors.len);
    res.count_encoders = @intCast(encoders.len);

    try device.ioctl(uapi.DRM_IOCTL_MODE_GETRESOURCES, &res);

    if (res.count_fbs > fbs.len or
        res.count_crtcs > crtcs.len or
        res.count_connectors > connectors.len or
        res.count_encoders > encoders.len)
    {
        return error.ResourceChanged;
    }

    const out_fbs = try allocator.alloc(handles.FramebufferId, res.count_fbs);
    errdefer allocator.free(out_fbs);
    const out_crtcs = try allocator.alloc(handles.CrtcId, res.count_crtcs);
    errdefer allocator.free(out_crtcs);
    const out_connectors = try allocator.alloc(handles.ConnectorId, res.count_connectors);
    errdefer allocator.free(out_connectors);
    const out_encoders = try allocator.alloc(handles.EncoderId, res.count_encoders);
    errdefer allocator.free(out_encoders);

    for (fbs[0..res.count_fbs], 0..) |id, i| out_fbs[i] = handles.FramebufferId.from(id);
    for (crtcs[0..res.count_crtcs], 0..) |id, i| out_crtcs[i] = handles.CrtcId.from(id);
    for (connectors[0..res.count_connectors], 0..) |id, i| out_connectors[i] = handles.ConnectorId.from(id);
    for (encoders[0..res.count_encoders], 0..) |id, i| out_encoders[i] = handles.EncoderId.from(id);

    return .{
        .fbs = out_fbs,
        .crtcs = out_crtcs,
        .connectors = out_connectors,
        .encoders = out_encoders,
        .min_width = res.min_width,
        .max_width = res.max_width,
        .min_height = res.min_height,
        .max_height = res.max_height,
    };
}
