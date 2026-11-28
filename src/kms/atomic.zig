//! Atomic modesetting request builder (`DRM_IOCTL_MODE_ATOMIC`).

const std = @import("std");
const posix = std.posix;
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const handles = @import("../handles.zig");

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

    /// Drop all properties while retaining the value array's capacity.
    pub fn clearRetainingCapacity(self: *Object) void {
        self.values.clearRetainingCapacity();
    }

    pub fn deinit(self: *Object, allocator: std.mem.Allocator) void {
        self.values.deinit(allocator);
        self.* = undefined;
    }
};

pub const Request = struct {
    allocator: std.mem.Allocator,
    objects: std.ArrayList(Object) = .empty,

    // Objects cleared from `objects`, with their property-array capacity kept
    // for the next frame. `set` reuses these before allocating a new object.
    pooled_objects: std.ArrayList(Object) = .empty,

    // Staging arrays for `commit`. They are owned by the request and reused
    // across commits, so the page-flip hot path performs no allocations once
    // their capacity has grown to cover the request.
    commit_objects: std.ArrayList(u32) = .empty,
    commit_counts: std.ArrayList(u32) = .empty,
    commit_props: std.ArrayList(u32) = .empty,
    commit_values: std.ArrayList(u64) = .empty,

    pub fn init(allocator: std.mem.Allocator) Request {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Request) void {
        for (self.objects.items) |*obj| obj.deinit(self.allocator);
        for (self.pooled_objects.items) |*obj| obj.deinit(self.allocator);
        self.objects.deinit(self.allocator);
        self.pooled_objects.deinit(self.allocator);
        self.commit_objects.deinit(self.allocator);
        self.commit_counts.deinit(self.allocator);
        self.commit_props.deinit(self.allocator);
        self.commit_values.deinit(self.allocator);
        self.* = undefined;
    }

    /// Remove every object and property from the request while retaining
    /// allocated capacity. Cleared objects are kept in an internal pool with
    /// their property arrays intact, so a clear + rebuild cycle with the same
    /// or smaller shape performs no allocations after the first cycle.
    /// Commit staging buffers are retained as well.
    pub fn clear(self: *Request) void {
        const active_count = self.objects.items.len;
        if (active_count != 0) {
            self.pooled_objects.ensureUnusedCapacity(self.allocator, active_count) catch {
                // Retention failed; release the active objects instead. The
                // request remains usable and the next set will allocate again.
                for (self.objects.items) |*obj| obj.deinit(self.allocator);
                self.objects.clearRetainingCapacity();
                self.clearCommitStaging();
                return;
            };

            for (self.objects.items) |*obj| {
                obj.clearRetainingCapacity();
                self.pooled_objects.appendAssumeCapacity(obj.*);
            }
            self.objects.clearRetainingCapacity();
        }

        self.clearCommitStaging();
    }

    fn clearCommitStaging(self: *Request) void {
        self.commit_objects.clearRetainingCapacity();
        self.commit_counts.clearRetainingCapacity();
        self.commit_props.clearRetainingCapacity();
        self.commit_values.clearRetainingCapacity();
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

        var obj: Object = if (self.pooled_objects.pop()) |pooled| blk: {
            var reused = pooled;
            reused.id = object_id;
            reused.clearRetainingCapacity();
            break :blk reused;
        } else .{ .id = object_id };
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

    /// Submit the request. The u32/u64 staging arrays are kept in the request
    /// and reused, so repeated commits avoid per-frame allocations after the
    /// first commit with the same (or smaller) object/property counts.
    ///
    /// Returns `error.NoSpace` when the kernel rejects the configuration for
    /// lack of bandwidth or plane resources.
    pub fn commit(self: *Request, device: *Device, flags: Flags, user_data: u64) !void {
        const object_count = self.objects.items.len;
        if (object_count == 0) return error.EmptyRequest;

        if (std.math.cast(u32, object_count) == null) return error.TooManyObjects;

        var prop_count: usize = 0;
        for (self.objects.items) |obj| {
            _ = std.math.cast(u32, obj.values.items.len) orelse
                return error.TooManyProperties;
            prop_count += obj.values.items.len;
        }

        self.commit_objects.clearRetainingCapacity();
        self.commit_counts.clearRetainingCapacity();
        self.commit_props.clearRetainingCapacity();
        self.commit_values.clearRetainingCapacity();

        const objs = try self.commit_objects.addManyAsSlice(self.allocator, object_count);
        const counts = try self.commit_counts.addManyAsSlice(self.allocator, object_count);
        const props = try self.commit_props.addManyAsSlice(self.allocator, prop_count);
        const values = try self.commit_values.addManyAsSlice(self.allocator, prop_count);

        var index: usize = 0;
        for (self.objects.items, 0..) |obj, i| {
            objs[i] = obj.id.value();
            counts[i] = @intCast(obj.values.items.len);
            for (obj.values.items) |pv| {
                props[index] = pv.id.value();
                values[index] = pv.value;
                index += 1;
            }
        }

        var atomic: uapi.struct_drm_mode_atomic = .{
            .flags = @bitCast(flags),
            .count_objs = @intCast(object_count),
            .objs_ptr = @intFromPtr(objs.ptr),
            .count_props_ptr = @intFromPtr(counts.ptr),
            .props_ptr = if (prop_count == 0) 0 else @intFromPtr(props.ptr),
            .prop_values_ptr = if (prop_count == 0) 0 else @intFromPtr(values.ptr),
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
