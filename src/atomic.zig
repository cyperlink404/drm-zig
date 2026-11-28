//! Atomic modesetting request builder (`DRM_IOCTL_MODE_ATOMIC`).

const std = @import("std");
const posix = std.posix;
const uapi = @import("uapi.zig");
const Device = @import("device.zig").Device;
const handles = @import("handles.zig");

/// Encode a file descriptor for the atomic `IN_FENCE_FD` property.
/// Pass `-1` for "no fence".
pub fn inFenceFd(fd: posix.fd_t) u64 {
    return @bitCast(@as(i64, fd));
}

/// Encode the output pointer for the atomic `OUT_FENCE_PTR` property.
pub fn outFencePtr(fd: *i32) u64 {
    return @intFromPtr(fd);
}

pub const Flags = packed struct(u32) {
    page_flip_event: bool = false,
    page_flip_async: bool = false,
    _2: u6 = 0,
    test_only: bool = false,
    nonblock: bool = false,
    allow_modeset: bool = false,
    _: u21 = 0,
};

pub const PropValue = struct {
    id: handles.PropertyId,
    value: u64,
};

pub const Object = struct {
    id: handles.ObjectId,
    values: std.ArrayList(PropValue) = .empty,

    pub fn deinit(self: *Object, allocator: std.mem.Allocator) void {
        self.values.deinit(allocator);
        self.* = undefined;
    }
};

pub const Request = struct {
    allocator: std.mem.Allocator,
    objects: std.ArrayList(Object) = .empty,

    pub fn init(allocator: std.mem.Allocator) Request {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Request) void {
        for (self.objects.items) |*obj| obj.deinit(self.allocator);
        self.objects.deinit(self.allocator);
        self.* = undefined;
    }

    /// Set a property for an object. Setting the same property twice keeps the
    /// last value instead of submitting a duplicate.
    pub fn set(
        self: *Request,
        object_id: handles.ObjectId,
        prop_id: handles.PropertyId,
        value: u64,
    ) !void {
        for (self.objects.items) |*obj| {
            if (!handles.ObjectId.eql(obj.id, object_id)) continue;
            for (obj.values.items) |*pv| {
                if (pv.id == prop_id) {
                    pv.value = value;
                    return;
                }
            }
            return obj.values.append(self.allocator, .{ .id = prop_id, .value = value });
        }

        var obj: Object = .{ .id = object_id };
        errdefer obj.deinit(self.allocator);
        try obj.values.append(self.allocator, .{ .id = prop_id, .value = value });
        try self.objects.append(self.allocator, obj);
    }

    pub fn setConnector(
        self: *Request,
        object_id: handles.ConnectorId,
        prop_id: handles.PropertyId,
        value: u64,
    ) !void {
        return self.set(.{ .connector = object_id }, prop_id, value);
    }

    pub fn setCrtc(
        self: *Request,
        object_id: handles.CrtcId,
        prop_id: handles.PropertyId,
        value: u64,
    ) !void {
        return self.set(.{ .crtc = object_id }, prop_id, value);
    }

    pub fn setPlane(
        self: *Request,
        object_id: handles.PlaneId,
        prop_id: handles.PropertyId,
        value: u64,
    ) !void {
        return self.set(.{ .plane = object_id }, prop_id, value);
    }

    pub fn get(
        self: *const Request,
        object_id: handles.ObjectId,
        prop_id: handles.PropertyId,
    ) ?u64 {
        for (self.objects.items) |obj| {
            if (!handles.ObjectId.eql(obj.id, object_id)) continue;
            for (obj.values.items) |pv| {
                if (pv.id == prop_id) return pv.value;
            }
        }
        return null;
    }

    pub fn dump(self: *const Request) void {
        for (self.objects.items) |obj| {
            std.debug.print("atomic object {d} (type 0x{x})\n", .{
                obj.id.value(),
                obj.id.objectType(),
            });
            for (obj.values.items) |pv| {
                std.debug.print("  prop {d} = {d} (0x{x})\n", .{
                    pv.id.value(),
                    pv.value,
                    pv.value,
                });
            }
        }
    }

    pub fn commit(self: *Request, device: *Device, flags: Flags, user_data: u64) !void {
        const object_count = self.objects.items.len;
        if (object_count == 0) return error.EmptyRequest;

        var prop_count: usize = 0;
        for (self.objects.items) |obj| prop_count += obj.values.items.len;

        const objs = try self.allocator.alloc(u32, object_count);
        defer self.allocator.free(objs);
        const counts = try self.allocator.alloc(u32, object_count);
        defer self.allocator.free(counts);
        const props = try self.allocator.alloc(u32, prop_count);
        defer self.allocator.free(props);
        const values = try self.allocator.alloc(u64, prop_count);
        defer self.allocator.free(values);

        var index: usize = 0;
        for (self.objects.items, 0..) |obj, i| {
            objs[i] = obj.id.value();
            counts[i] = std.math.cast(u32, obj.values.items.len) orelse return error.TooManyProperties;
            for (obj.values.items) |pv| {
                props[index] = pv.id.value();
                values[index] = pv.value;
                index += 1;
            }
        }

        var atomic: uapi.struct_drm_mode_atomic = .{
            .flags = @bitCast(flags),
            .count_objs = std.math.cast(u32, object_count) orelse return error.TooManyObjects,
            .objs_ptr = @intFromPtr(objs.ptr),
            .count_props_ptr = @intFromPtr(counts.ptr),
            .props_ptr = @intFromPtr(props.ptr),
            .prop_values_ptr = @intFromPtr(values.ptr),
            .user_data = user_data,
        };

        try device.ioctl(uapi.DRM_IOCTL_MODE_ATOMIC, &atomic);
    }

    /// Validate the request without changing hardware state.
    pub fn validate(self: *Request, device: *Device) !void {
        try self.commit(device, .{
            .test_only = true,
            .allow_modeset = true,
        }, 0);
    }
};
