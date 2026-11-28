//! High-level DRM device enumeration.
//!
//! [`node.list`] reports every node under `/dev/dri` (card, render and
//! control nodes). Most callers instead want one entry per GPU, so this
//! module probes only primary (`cardN`) nodes and attaches their sysfs
//! metadata.

const std = @import("std");
const node = @import("./node.zig");

/// Enumerate the primary DRM nodes under `/dev/dri` and return their sysfs
/// metadata, sorted by node name.
///
/// Only entries whose name classifies as a primary node (`cardN`) are
/// considered. Duplicate names or paths are ignored defensively.
///
/// The returned slice and every `DeviceInfo` in it are owned by the caller
/// and must be released with [`freeDevices`]. On error, all partially
/// collected devices are cleaned up before returning.
pub fn listDevices(io: std.Io, allocator: std.mem.Allocator) ![]node.DeviceInfo {
    var dir = try std.Io.Dir.openDirAbsolute(io, "/dev/dri", .{ .iterate = true });
    defer dir.close(io);

    var devices: std.ArrayList(node.DeviceInfo) = .empty;
    errdefer {
        for (devices.items) |*device| device.deinit(allocator);
        devices.deinit(allocator);
    }

    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (node.typeFromName(entry.name) != .primary) continue;

        const path = try std.fmt.allocPrint(allocator, "/dev/dri/{s}", .{entry.name});
        defer allocator.free(path);

        if (isDuplicate(devices.items, entry.name, path)) continue;

        var info = try node.query(path, allocator);
        errdefer info.deinit(allocator);

        try devices.append(allocator, info);
    }

    std.mem.sort(node.DeviceInfo, devices.items, {}, struct {
        fn lessThan(_: void, a: node.DeviceInfo, b: node.DeviceInfo) bool {
            return std.mem.lessThan(u8, a.node_name, b.node_name);
        }
    }.lessThan);

    return try devices.toOwnedSlice(allocator);
}

/// Release a slice returned by [`listDevices`], including every path and
/// string owned by its entries.
pub fn freeDevices(devices: []node.DeviceInfo, allocator: std.mem.Allocator) void {
    for (devices) |*device| device.deinit(allocator);
    allocator.free(devices);
}

fn isDuplicate(
    devices: []const node.DeviceInfo,
    name: []const u8,
    path: []const u8,
) bool {
    for (devices) |device| {
        if (std.mem.eql(u8, device.node_name, name) or
            std.mem.eql(u8, device.node_path, path))
        {
            return true;
        }
    }
    return false;
}
