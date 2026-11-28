//! KMS connectors and their modes.

const std = @import("std");
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const Encoder = @import("./encoder.zig").Encoder;
const PropertySet = @import("./property.zig").PropertySet;
const Resources = @import("./resources.zig").Resources;
const CrtcListFilter = @import("./resources.zig").CrtcListFilter;
const Mode = @import("./mode.zig").Mode;
const types = @import("../types.zig");
const handles = @import("../handles.zig");

pub const Connector = struct {
    id: handles.ConnectorId,
    encoder_id: ?handles.EncoderId,
    connector_type: types.ConnectorType,
    connector_type_id: u32,
    connection: types.Connection,
    mm_width: u32,
    mm_height: u32,
    subpixel: types.SubPixel,
    modes: []Mode,
    encoders: []handles.EncoderId,
    props: PropertySet,

    pub fn deinit(self: *Connector, allocator: std.mem.Allocator) void {
        allocator.free(self.modes);
        allocator.free(self.encoders);
        self.props.deinit(allocator);
        self.* = undefined;
    }

    /// Options for `getWithOptions`.
    pub const GetOptions = struct {
        /// If true, allow the kernel to force-probe the connector (requires
        /// DRM master). A probe refreshes the connector status and mode list,
        /// but may be slow and can block. When false, only the currently known
        /// state is queried.
        force_probe: bool = true,
    };

    /// Get a connector, allowing the kernel to force-probe it.
    ///
    /// This is equivalent to `getWithOptions` with the default options; the
    /// kernel only performs the probe when the caller is DRM master. Use
    /// `getCurrent` to query without allowing a probe.
    pub fn get(device: *Device, id: handles.ConnectorId, allocator: std.mem.Allocator) !Connector {
        return getWithOptions(device, id, allocator, .{});
    }

    /// Get a connector's currently known state without allowing the kernel to
    /// force-probe it.
    ///
    /// This is safe for non-master clients and does not refresh the connector
    /// status or mode list. Use `get` when the latest probed state is wanted.
    pub fn getCurrent(device: *Device, id: handles.ConnectorId, allocator: std.mem.Allocator) !Connector {
        return getWithOptions(device, id, allocator, .{ .force_probe = false });
    }

    /// Get a connector's state, optionally allowing the kernel to force-probe
    /// it. See `GetOptions.force_probe`.
    pub fn getWithOptions(
        device: *Device,
        id: handles.ConnectorId,
        allocator: std.mem.Allocator,
        options: GetOptions,
    ) !Connector {
        var probe_guard_mode: uapi.struct_drm_mode_modeinfo = .{};
        var conn: uapi.struct_drm_mode_get_connector = .{ .connector_id = id.value() };

        // The kernel force-probes whenever count_modes is zero. Supplying a
        // one-element buffer asks it to return the cached mode count instead.
        if (!options.force_probe) {
            conn.count_modes = 1;
            conn.modes_ptr = @intFromPtr(&probe_guard_mode);
        }

        try device.ioctl(uapi.DRM_IOCTL_MODE_GETCONNECTOR, &conn);

        const raw_modes = try allocator.alloc(uapi.struct_drm_mode_modeinfo, conn.count_modes);
        defer allocator.free(raw_modes);
        const prop_ids = try allocator.alloc(u32, conn.count_props);
        defer allocator.free(prop_ids);
        const prop_values = try allocator.alloc(u64, conn.count_props);
        defer allocator.free(prop_values);
        const enc_ids = try allocator.alloc(u32, conn.count_encoders);
        defer allocator.free(enc_ids);

        if (!options.force_probe and raw_modes.len == 0) {
            // Keep count_modes non-zero so this second call cannot trigger a
            // probe either (for example on a disconnected connector). The
            // kernel will not write the unused buffer when there are no modes.
            conn.modes_ptr = @intFromPtr(&probe_guard_mode);
            conn.count_modes = 1;
        } else {
            conn.modes_ptr = if (raw_modes.len == 0) 0 else @intFromPtr(raw_modes.ptr);
            conn.count_modes = @intCast(raw_modes.len);
        }
        conn.props_ptr = if (prop_ids.len == 0) 0 else @intFromPtr(prop_ids.ptr);
        conn.prop_values_ptr = if (prop_values.len == 0) 0 else @intFromPtr(prop_values.ptr);
        conn.encoders_ptr = if (enc_ids.len == 0) 0 else @intFromPtr(enc_ids.ptr);
        conn.count_props = @intCast(prop_ids.len);
        conn.count_encoders = @intCast(enc_ids.len);

        try device.ioctl(uapi.DRM_IOCTL_MODE_GETCONNECTOR, &conn);

        if (conn.count_modes > raw_modes.len or
            conn.count_props > prop_ids.len or
            conn.count_encoders > enc_ids.len)
        {
            return error.ResourceChanged;
        }

        const modes = try allocator.alloc(Mode, conn.count_modes);
        errdefer allocator.free(modes);
        for (raw_modes[0..conn.count_modes], 0..) |info, i| {
            modes[i] = .{ .info = info };
        }

        const encoders = try allocator.alloc(handles.EncoderId, conn.count_encoders);
        errdefer allocator.free(encoders);
        for (enc_ids[0..conn.count_encoders], 0..) |encoder_id, i| {
            encoders[i] = handles.EncoderId.from(encoder_id);
        }

        var props = try PropertySet.fetch(device, .{ .connector = id }, allocator);
        errdefer props.deinit(allocator);

        return .{
            .id = id,
            .encoder_id = if (conn.encoder_id == 0)
                null
            else
                handles.EncoderId.from(conn.encoder_id),
            .connector_type = @fromBackingInt(@intCast(conn.connector_type)),
            .connector_type_id = conn.connector_type_id,
            .connection = @fromBackingInt(@intCast(conn.connection)),
            .mm_width = conn.mm_width,
            .mm_height = conn.mm_height,
            .subpixel = @fromBackingInt(@intCast(conn.subpixel)),
            .modes = modes,
            .encoders = encoders,
            .props = props,
        };
    }

    /// OR together the `possible_crtcs` masks of every encoder attached to
    /// this connector, mirroring `drmModeConnectorGetPossibleCrtcs`.
    ///
    /// Returns `null` when the connector has no encoders. A non-null mask of
    /// zero means encoders exist but none of them can drive a CRTC. Ioctl
    /// errors are propagated to the caller.
    pub fn possibleCrtcs(self: *const Connector, device: *Device) !?u32 {
        if (self.encoders.len == 0) return null;

        var mask: u32 = 0;
        for (self.encoders) |encoder_id| {
            const encoder = try Encoder.get(device, encoder_id);
            mask |= encoder.possible_crtcs;
        }
        return mask;
    }

    /// Resolve the connector's possible-CRTC mask against a resource list.
    ///
    /// Returns an empty slice when the connector has no encoders or when the
    /// encoders' mask is zero. The returned slice is owned by the caller.
    pub fn possibleCrtcIds(
        self: *const Connector,
        device: *Device,
        resources: *const Resources,
        allocator: std.mem.Allocator,
    ) ![]handles.CrtcId {
        const mask = try self.possibleCrtcs(device) orelse
            return allocator.alloc(handles.CrtcId, 0);

        return (CrtcListFilter{ .mask = mask }).crtcs(resources, allocator);
    }

    pub fn typeName(self: Connector) []const u8 {
        return self.connector_type.label();
    }

    pub fn preferredMode(self: *const Connector) ?Mode {
        for (self.modes) |mode| {
            if (mode.preferred()) return mode;
        }
        return if (self.modes.len > 0) self.modes[0] else null;
    }

    pub fn edid(
        self: *const Connector,
        device: *Device,
        allocator: std.mem.Allocator,
    ) !?[]u8 {
        return self.props.getBlob(device, "EDID", allocator);
    }
};
