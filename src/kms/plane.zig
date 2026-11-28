//! KMS planes.

const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const atomic = @import("./atomic.zig");
const PropertySet = @import("./property.zig").PropertySet;
const types = @import("../types.zig");
const handles = @import("../handles.zig");

/// One `(format, modifier)` pair advertised by a plane's IN_FORMATS blob.
pub const FormatModifier = struct {
    format: u32,
    modifier: u64,
};

/// Parse the `IN_FORMATS` property blob into a flat list of supported
/// `(format, modifier)` pairs.
pub fn parseInFormats(blob: []const u8, allocator: std.mem.Allocator) ![]FormatModifier {
    const Header = uapi.struct_drm_format_modifier_blob;
    const Modifier = uapi.struct_drm_format_modifier;

    if (blob.len < @sizeOf(Header)) return error.InvalidFormatsBlob;

    var header: Header = undefined;
    @memcpy(std.mem.asBytes(&header), blob[0..@sizeOf(Header)]);

    if (header.version != uapi.FORMAT_BLOB_CURRENT) return error.UnsupportedFormatsBlob;

    const formats_offset: usize = header.formats_offset;
    if (formats_offset > blob.len or
        header.count_formats > (blob.len - formats_offset) / @sizeOf(u32))
    {
        return error.InvalidFormatsBlob;
    }

    const modifiers_offset: usize = header.modifiers_offset;
    if (modifiers_offset > blob.len or
        header.count_modifiers > (blob.len - modifiers_offset) / @sizeOf(Modifier))
    {
        return error.InvalidFormatsBlob;
    }

    var list: std.ArrayList(FormatModifier) = .empty;
    errdefer list.deinit(allocator);

    var modifier_index: usize = 0;
    while (modifier_index < header.count_modifiers) : (modifier_index += 1) {
        const offset = modifiers_offset + modifier_index * @sizeOf(Modifier);
        var modifier: Modifier = undefined;
        @memcpy(std.mem.asBytes(&modifier), blob[offset..][0..@sizeOf(Modifier)]);

        var bit: u7 = 0;
        while (bit < 64) : (bit += 1) {
            const shift: u6 = @intCast(bit);
            if ((modifier.formats & (@as(u64, 1) << shift)) == 0) continue;

            const format_index = @as(usize, modifier.offset) + @as(usize, bit);
            if (format_index >= header.count_formats) continue;

            const format_offset = formats_offset + format_index * @sizeOf(u32);
            const format = std.mem.readInt(
                u32,
                blob[format_offset..][0..@sizeOf(u32)],
                builtin.cpu.arch.endian(),
            );
            try list.append(allocator, .{
                .format = format,
                .modifier = modifier.modifier,
            });
        }
    }

    return list.toOwnedSlice(allocator);
}

pub fn supportsFormatModifier(
    formats: []const FormatModifier,
    format: u32,
    modifier: u64,
) bool {
    for (formats) |entry| {
        if (entry.format == format and entry.modifier == modifier) return true;
    }
    return false;
}

pub const Plane = struct {
    id: handles.PlaneId,
    crtc_id: ?handles.CrtcId,
    fb_id: ?handles.FramebufferId,
    possible_crtcs: u32,
    formats: []u32,
    props: PropertySet,

    pub fn deinit(self: *Plane, allocator: std.mem.Allocator) void {
        allocator.free(self.formats);
        self.props.deinit(allocator);
        self.* = undefined;
    }

    pub fn get(device: *Device, id: handles.PlaneId, allocator: std.mem.Allocator) !Plane {
        var plane: uapi.struct_drm_mode_get_plane = .{ .plane_id = id.value() };
        try device.ioctl(uapi.DRM_IOCTL_MODE_GETPLANE, &plane);

        const formats = try allocator.alloc(u32, plane.count_format_types);
        defer allocator.free(formats);

        plane.format_type_ptr = if (formats.len == 0) 0 else @intFromPtr(formats.ptr);
        plane.count_format_types = @intCast(formats.len);
        try device.ioctl(uapi.DRM_IOCTL_MODE_GETPLANE, &plane);

        if (plane.count_format_types > formats.len) return error.ResourceChanged;

        const out_formats = try allocator.alloc(u32, plane.count_format_types);
        errdefer allocator.free(out_formats);
        @memcpy(out_formats, formats[0..plane.count_format_types]);

        var props = try PropertySet.fetch(device, .{ .plane = id }, allocator);
        errdefer props.deinit(allocator);

        return .{
            .id = id,
            .crtc_id = if (plane.crtc_id == 0)
                null
            else
                handles.CrtcId.from(plane.crtc_id),
            .fb_id = if (plane.fb_id == 0)
                null
            else
                handles.FramebufferId.from(plane.fb_id),
            .possible_crtcs = plane.possible_crtcs,
            .formats = out_formats,
            .props = props,
        };
    }

    pub fn planeType(self: *const Plane) ?types.PlaneType {
        const prop = self.props.get("type") orelse return null;
        return @fromBackingInt(@intCast(prop.value));
    }

    pub fn supportsCrtcIndex(self: Plane, index: usize) bool {
        if (index >= 32) return false;
        return (self.possible_crtcs & (@as(u32, 1) << @intCast(index))) != 0;
    }

    pub fn supportsFormat(self: Plane, format: u32) bool {
        for (self.formats) |f| {
            if (f == format) return true;
        }
        return false;
    }

    /// Set this plane's `IN_FENCE_FD` property on an atomic request. The fd is
    /// borrowed and remains owned by the caller.
    pub fn setInFence(
        self: *const Plane,
        request: *atomic.Request,
        fd: posix.fd_t,
    ) !void {
        const prop = try self.props.require("IN_FENCE_FD");
        try request.set(.{ .plane = self.id }, prop.id, atomic.inFenceFd(fd));
    }

    /// Fetch and parse the plane's `IN_FORMATS` property. Returns an empty
    /// list if the plane does not expose the property.
    ///
    /// The caller owns the returned slice.
    pub fn getInFormats(
        self: *const Plane,
        device: *Device,
        allocator: std.mem.Allocator,
    ) ![]FormatModifier {
        const blob = try self.props.getBlob(device, "IN_FORMATS", allocator) orelse {
            return allocator.alloc(FormatModifier, 0);
        };
        defer allocator.free(blob);
        return parseInFormats(blob, allocator);
    }
};
