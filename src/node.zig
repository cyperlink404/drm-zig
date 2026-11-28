//! Enumerating DRM device nodes under `/dev/dri`.

const std = @import("std");
const linux = std.os.linux;
const posix = std.posix;

/// Device identity of a node, taken from `statx(2)`.
pub const NodeStat = struct {
    rdev_major: u32,
    rdev_minor: u32,
};

/// Stat a path and return the device number it refers to. Unlike the hidden
/// libc `stat` wrappers this uses `statx(2)` directly, so it works without
/// libc.
pub fn statPath(path: []const u8) !NodeStat {
    const path_z = try posix.toPosixPath(path);

    var stx: linux.Statx = undefined;
    const rc = linux.statx(
        linux.AT.FDCWD,
        &path_z,
        0,
        linux.STATX.BASIC_STATS,
        &stx,
    );
    switch (linux.errno(rc)) {
        .SUCCESS => {},
        .NOENT, .NODEV, .NXIO => return error.FileNotFound,
        .ACCES, .PERM => return error.AccessDenied,
        .NAMETOOLONG => return error.NameTooLong,
        else => return error.StatFailed,
    }

    return .{
        .rdev_major = stx.rdev_major,
        .rdev_minor = stx.rdev_minor,
    };
}

pub const NodeType = enum {
    primary,
    control,
    render,

    pub fn label(self: NodeType) []const u8 {
        return switch (self) {
            .primary => "card",
            .control => "control",
            .render => "render",
        };
    }
};

pub const BusType = enum {
    pci,
    usb,
    platform,
    virtual,
    unknown,
};

pub fn typeFromName(name: []const u8) ?NodeType {
    if (std.mem.startsWith(u8, name, "card")) return .primary;
    if (std.mem.startsWith(u8, name, "controlD")) return .control;
    if (std.mem.startsWith(u8, name, "renderD")) return .render;
    return null;
}

fn deviceIndex(name: []const u8) ?u32 {
    const node_type = typeFromName(name) orelse return null;
    const digits_start: usize = switch (node_type) {
        .primary => "card".len,
        .control => "controlD".len,
        .render => "renderD".len,
    };
    if (digits_start >= name.len) return null;
    const minor = std.fmt.parseInt(u32, name[digits_start..], 10) catch return null;
    return switch (node_type) {
        .primary => minor,
        .control => if (minor >= 64) minor - 64 else null,
        .render => if (minor >= 128) minor - 128 else null,
    };
}

pub const Node = struct {
    path: []u8,
    node_type: NodeType,
    /// Kept for callers that only care about the primary/render distinction.
    render: bool,
    dev_major: u32 = 0,
    dev_minor: u32 = 0,
};

pub fn list(io: std.Io, allocator: std.mem.Allocator) ![]Node {
    var dir = try std.Io.Dir.openDirAbsolute(io, "/dev/dri", .{ .iterate = true });
    defer dir.close(io);

    var nodes: std.ArrayList(Node) = .empty;
    errdefer {
        for (nodes.items) |node| allocator.free(node.path);
        nodes.deinit(allocator);
    }

    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        const node_type = typeFromName(entry.name) orelse continue;

        const path = try std.fmt.allocPrint(allocator, "/dev/dri/{s}", .{entry.name});
        errdefer allocator.free(path);

        const node_stat = statPath(path) catch {
            allocator.free(path);
            continue;
        };

        try nodes.append(allocator, .{
            .path = path,
            .node_type = node_type,
            .render = node_type == .render,
            .dev_major = node_stat.rdev_major,
            .dev_minor = node_stat.rdev_minor,
        });
    }

    std.mem.sort(Node, nodes.items, {}, struct {
        fn lessThan(_: void, a: Node, b: Node) bool {
            return std.mem.lessThan(u8, a.path, b.path);
        }
    }.lessThan);

    return try nodes.toOwnedSlice(allocator);
}

pub fn free(nodes: []Node, allocator: std.mem.Allocator) void {
    for (nodes) |node| allocator.free(node.path);
    allocator.free(nodes);
}

pub const Uevent = struct {
    bus_type: BusType = .unknown,
    driver: ?[]u8 = null,
    bus_id: ?[]u8 = null,
    vendor_id: ?u32 = null,
    device_id: ?u32 = null,
    subsystem_vendor_id: ?u32 = null,
    subsystem_device_id: ?u32 = null,
    /// First `OF_COMPATIBLE_0=` entry for platform (device-tree) devices.
    compatible: ?[]u8 = null,

    pub fn deinit(self: *Uevent, allocator: std.mem.Allocator) void {
        if (self.driver) |value| allocator.free(value);
        if (self.bus_id) |value| allocator.free(value);
        if (self.compatible) |value| allocator.free(value);
        self.* = undefined;
    }
};

fn parseHex(value: []const u8) ?u32 {
    var trimmed = std.mem.trim(u8, value, " \t\r\n");
    if (std.mem.startsWith(u8, trimmed, "0x") or
        std.mem.startsWith(u8, trimmed, "0X"))
    {
        trimmed = trimmed[2..];
    }
    return std.fmt.parseInt(u32, trimmed, 16) catch null;
}

pub fn parseUevent(data: []const u8, allocator: std.mem.Allocator) !Uevent {
    var result: Uevent = .{};
    errdefer result.deinit(allocator);

    var lines = std.mem.splitScalar(u8, data, '\n');
    while (lines.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0) continue;

        const equals = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        const key = line[0..equals];
        const value = line[equals + 1 ..];

        if (std.mem.eql(u8, key, "DRIVER")) {
            if (result.driver) |old| allocator.free(old);
            result.driver = try allocator.dupe(u8, value);
        } else if (std.mem.eql(u8, key, "PCI_SLOT_NAME")) {
            if (result.bus_id) |old| allocator.free(old);
            result.bus_id = try allocator.dupe(u8, value);
        } else if (std.mem.eql(u8, key, "PCI_ID")) {
            var parts = std.mem.splitScalar(u8, value, ':');
            if (parts.next()) |vendor| result.vendor_id = parseHex(vendor);
            if (parts.next()) |device| result.device_id = parseHex(device);
        } else if (std.mem.eql(u8, key, "PCI_SUBSYS_ID")) {
            var parts = std.mem.splitScalar(u8, value, ':');
            if (parts.next()) |vendor| result.subsystem_vendor_id = parseHex(vendor);
            if (parts.next()) |device| result.subsystem_device_id = parseHex(device);
        } else if (std.mem.eql(u8, key, "PRODUCT")) {
            if (result.bus_type == .unknown) result.bus_type = .usb;
        } else if (std.mem.eql(u8, key, "OF_COMPATIBLE_0")) {
            if (result.bus_type == .unknown) result.bus_type = .platform;
            if (result.compatible == null) {
                result.compatible = try allocator.dupe(u8, value);
            }
        } else if (std.mem.eql(u8, key, "OF_NAME") or
            std.mem.startsWith(u8, key, "OF_COMPATIBLE_"))
        {
            if (result.bus_type == .unknown) result.bus_type = .platform;
        }
    }

    if (result.vendor_id != null or result.device_id != null) {
        result.bus_type = .pci;
    }

    return result;
}

pub const DeviceInfo = struct {
    node_path: []u8,
    node_name: []u8,
    node_type: NodeType,
    bus_type: BusType,
    driver: ?[]u8 = null,
    bus_id: ?[]u8 = null,
    vendor_id: ?u32 = null,
    device_id: ?u32 = null,
    subsystem_vendor_id: ?u32 = null,
    subsystem_device_id: ?u32 = null,
    /// Device number of the node itself, from `statx(2)`.
    dev_major: u32 = 0,
    dev_minor: u32 = 0,
    /// PCI revision id, if the device exposes one in sysfs.
    revision: ?u32 = null,
    /// First device-tree compatible string for platform devices.
    compatible: ?[]u8 = null,
    primary_path: ?[]u8 = null,
    control_path: ?[]u8 = null,
    render_path: ?[]u8 = null,

    pub fn deinit(self: *DeviceInfo, allocator: std.mem.Allocator) void {
        allocator.free(self.node_path);
        allocator.free(self.node_name);
        if (self.driver) |value| allocator.free(value);
        if (self.bus_id) |value| allocator.free(value);
        if (self.compatible) |value| allocator.free(value);
        if (self.primary_path) |value| allocator.free(value);
        if (self.control_path) |value| allocator.free(value);
        if (self.render_path) |value| allocator.free(value);
        self.* = undefined;
    }
};

fn allocNodePath(
    allocator: std.mem.Allocator,
    prefix: []const u8,
    number: u32,
) ![]u8 {
    return std.fmt.allocPrint(allocator, "/dev/dri/{s}{d}", .{ prefix, number });
}

fn maybeNodePath(
    allocator: std.mem.Allocator,
    prefix: []const u8,
    number: u32,
) !?[]u8 {
    const path = try allocNodePath(allocator, prefix, number);
    errdefer allocator.free(path);

    const path_z = posix.toPosixPath(path) catch {
        allocator.free(path);
        return null;
    };
    if (linux.errno(linux.access(&path_z, 0)) != .SUCCESS) {
        allocator.free(path);
        return null;
    }
    return path;
}

pub fn readFileAlloc(
    path: []const u8,
    allocator: std.mem.Allocator,
) ![]u8 {
    const fd = try posix.openat(linux.AT.FDCWD, path, .{
        .ACCMODE = .RDONLY,
        .CLOEXEC = true,
    }, 0);
    defer _ = linux.close(fd);

    var data: std.ArrayList(u8) = .empty;
    errdefer data.deinit(allocator);

    var buffer: [512]u8 = undefined;
    while (true) {
        const len = try posix.read(fd, &buffer);
        if (len == 0) break;
        try data.appendSlice(allocator, buffer[0..len]);
    }
    return data.toOwnedSlice(allocator);
}

pub fn readLinkAlloc(
    path: []const u8,
    allocator: std.mem.Allocator,
) ![]u8 {
    const path_z = try posix.toPosixPath(path);
    var buffer: [posix.PATH_MAX]u8 = undefined;
    const len = linux.readlink(&path_z, &buffer, buffer.len);
    if (linux.errno(len) != .SUCCESS) return error.ReadLinkFailed;
    return allocator.dupe(u8, buffer[0..len]);
}

/// Query sysfs metadata for a DRM node such as `/dev/dri/card0`.
pub fn query(path: []const u8, allocator: std.mem.Allocator) !DeviceInfo {
    const name = std.fs.path.basename(path);
    const node_type = typeFromName(name) orelse return error.NotDrmNode;
    const base_index = deviceIndex(name) orelse return error.NotDrmNode;

    var info: DeviceInfo = .{
        .node_path = try allocator.dupe(u8, path),
        .node_name = try allocator.dupe(u8, name),
        .node_type = node_type,
        .bus_type = .unknown,
    };
    errdefer info.deinit(allocator);

    const node_stat = try statPath(path);
    info.dev_major = node_stat.rdev_major;
    info.dev_minor = node_stat.rdev_minor;

    var revision_buffer: [posix.PATH_MAX]u8 = undefined;
    const revision_path = std.fmt.bufPrint(
        &revision_buffer,
        "/sys/class/drm/{s}/device/revision",
        .{name},
    ) catch return error.NameTooLong;

    const revision_data = readFileAlloc(revision_path, allocator) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    if (revision_data) |data| {
        defer allocator.free(data);
        info.revision = parseHex(data);
    }

    var uevent_buffer: [posix.PATH_MAX]u8 = undefined;
    const uevent_path = std.fmt.bufPrint(
        &uevent_buffer,
        "/sys/class/drm/{s}/device/uevent",
        .{name},
    ) catch return error.NameTooLong;

    const uevent_data = readFileAlloc(uevent_path, allocator) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    if (uevent_data) |data| {
        defer allocator.free(data);
        var uevent = try parseUevent(data, allocator);
        defer uevent.deinit(allocator);

        info.bus_type = uevent.bus_type;
        if (uevent.driver) |value| {
            info.driver = value;
            uevent.driver = null;
        }
        if (uevent.bus_id) |value| {
            info.bus_id = value;
            uevent.bus_id = null;
        }
        if (uevent.compatible) |value| {
            info.compatible = value;
            uevent.compatible = null;
        }
        info.vendor_id = uevent.vendor_id;
        info.device_id = uevent.device_id;
        info.subsystem_vendor_id = uevent.subsystem_vendor_id;
        info.subsystem_device_id = uevent.subsystem_device_id;
    }

    info.primary_path = try maybeNodePath(allocator, "card", base_index);
    info.control_path = try maybeNodePath(allocator, "controlD", base_index + 64);
    info.render_path = try maybeNodePath(allocator, "renderD", base_index + 128);

    return info;
}
