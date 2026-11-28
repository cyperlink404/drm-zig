//! KMS property metadata and per-object property sets.

const std = @import("std");
const uapi = @import("../uapi.zig");
const Device = @import("../core/device.zig").Device;
const handles = @import("../handles.zig");

pub const Flags = packed struct(u32) {
    pending: bool = false,
    range: bool = false,
    immutable: bool = false,
    enumerated: bool = false,
    blob: bool = false,
    bitmask: bool = false,
    object: bool = false,
    signed_range: bool = false,
    _: u23 = 0,
    atomic: bool = false,

    pub fn isBlob(self: Flags) bool {
        return self.blob;
    }

    pub fn isEnum(self: Flags) bool {
        return self.enumerated;
    }

    pub fn isObject(self: Flags) bool {
        return self.object;
    }
};

pub const EnumValue = struct {
    value: u64,
    name_buf: [32]u8,
    name_len: u8,

    pub fn name(self: *const EnumValue) []const u8 {
        return self.name_buf[0..@min(@as(usize, self.name_len), self.name_buf.len)];
    }
};

pub const Property = struct {
    id: handles.PropertyId,
    flags: Flags,
    value: u64,
    name_buf: [32]u8,
    name_len: u8,
    values: []u64,
    enums: []EnumValue,

    pub fn name(self: *const Property) []const u8 {
        return self.name_buf[0..@min(@as(usize, self.name_len), self.name_buf.len)];
    }

    /// High-level property type derived from the UAPI flags and values.
    pub const Kind = enum {
        raw,
        boolean,
        unsigned_range,
        signed_range,
        enum_value,
        bitmask,
        blob,
        object,
    };

    /// Classify the property from its flags.
    ///
    /// A range property whose values are exactly `{ 0, 1 }` is a boolean;
    /// all other range properties are unsigned ranges.
    pub fn kind(self: *const Property) Kind {
        if (self.flags.blob) return .blob;
        if (self.flags.object) return .object;
        if (self.flags.signed_range) return .signed_range;
        if (self.flags.range) {
            if (self.values.len == 2 and self.values[0] == 0 and self.values[1] == 1) {
                return .boolean;
            }
            return .unsigned_range;
        }
        if (self.flags.bitmask) return .bitmask;
        if (self.flags.enumerated) return .enum_value;
        return .raw;
    }

    /// Lowercase, stable name for `kind`, suitable for logging and config.
    pub fn kindName(self: *const Property) []const u8 {
        return switch (self.kind()) {
            .raw => "raw",
            .boolean => "boolean",
            .unsigned_range => "unsigned-range",
            .signed_range => "signed-range",
            .enum_value => "enum",
            .bitmask => "bitmask",
            .blob => "blob",
            .object => "object",
        };
    }

    pub fn asBool(self: Property) bool {
        return self.value != 0;
    }

    pub fn asU64(self: Property) u64 {
        return self.value;
    }

    pub fn asI64(self: Property) i64 {
        return @bitCast(self.value);
    }

    pub fn asObjectId(self: Property) u32 {
        return @intCast(self.value);
    }

    pub fn asBlobId(self: Property) handles.BlobId {
        return handles.BlobId.from(@intCast(self.value));
    }

    pub fn asEnumName(self: *const Property) ?[]const u8 {
        return self.enumName(self.value);
    }

    pub const Range = struct { min: u64, max: u64 };

    pub fn range(self: *const Property) ?Range {
        if (!self.flags.range or self.values.len < 2) return null;
        return .{ .min = self.values[0], .max = self.values[1] };
    }

    /// Look up the symbolic name for an enum/bitmask value.
    ///
    /// The returned slice borrows the property's enum table; it remains valid
    /// while the `Property` is alive.
    pub fn enumName(self: *const Property, value: u64) ?[]const u8 {
        // Iterate by pointer: taking the address of a by-value loop capture
        // would return a slice into a dead stack temporary in optimized
        // builds.
        for (self.enums) |*enum_value| {
            if (enum_value.value == value) return enum_value.name();
        }
        return null;
    }

    pub fn deinit(self: *Property, allocator: std.mem.Allocator) void {
        allocator.free(self.values);
        allocator.free(self.enums);
        self.* = undefined;
    }

    pub fn get(
        device: *Device,
        id: handles.PropertyId,
        current_value: u64,
        allocator: std.mem.Allocator,
    ) !Property {
        var prop: uapi.struct_drm_mode_get_property = .{ .prop_id = id.value() };
        try device.ioctl(uapi.DRM_IOCTL_MODE_GETPROPERTY, &prop);

        const value_count: usize = @intCast(prop.count_values);
        const enum_count: usize = @intCast(prop.count_enum_blobs);

        const raw_values = try allocator.alloc(u64, value_count);
        defer allocator.free(raw_values);
        const raw_enums = try allocator.alloc(uapi.struct_drm_mode_property_enum, enum_count);
        defer allocator.free(raw_enums);

        prop.values_ptr = if (raw_values.len == 0) 0 else @intFromPtr(raw_values.ptr);
        prop.enum_blob_ptr = if (raw_enums.len == 0) 0 else @intFromPtr(raw_enums.ptr);
        prop.count_values = @intCast(raw_values.len);
        prop.count_enum_blobs = @intCast(raw_enums.len);

        try device.ioctl(uapi.DRM_IOCTL_MODE_GETPROPERTY, &prop);

        if (prop.count_values > raw_values.len or prop.count_enum_blobs > raw_enums.len) {
            return error.ResourceChanged;
        }

        const values = try allocator.alloc(u64, prop.count_values);
        errdefer allocator.free(values);
        @memcpy(values, raw_values[0..prop.count_values]);

        const enums = try allocator.alloc(EnumValue, prop.count_enum_blobs);
        errdefer allocator.free(enums);
        for (raw_enums[0..prop.count_enum_blobs], 0..) |raw, i| {
            const len = std.mem.indexOfScalar(u8, raw.name[0..], 0) orelse raw.name.len;
            enums[i] = .{
                .value = raw.value,
                .name_buf = raw.name,
                .name_len = @intCast(len),
            };
        }

        const name_len = std.mem.indexOfScalar(u8, prop.name[0..], 0) orelse prop.name.len;

        return .{
            .id = id,
            .flags = @bitCast(prop.flags),
            .value = current_value,
            .name_buf = prop.name,
            .name_len = @intCast(name_len),
            .values = values,
            .enums = enums,
        };
    }
};

pub const PropertySet = struct {
    props: []Property,

    pub const empty: PropertySet = .{ .props = &.{} };

    pub fn count(self: *const PropertySet) usize {
        return self.props.len;
    }

    pub const Iterator = struct {
        set: *const PropertySet,
        index: usize = 0,

        /// Return the next property, or `null` when the set is exhausted.
        pub fn next(self: *Iterator) ?*const Property {
            if (self.index >= self.set.props.len) return null;
            defer self.index += 1;
            return &self.set.props[self.index];
        }
    };

    pub fn iterator(self: *const PropertySet) Iterator {
        return .{ .set = self };
    }

    pub fn deinit(self: *PropertySet, allocator: std.mem.Allocator) void {
        if (self.props.len == 0) {
            self.* = empty;
            return;
        }
        for (self.props) |*prop| prop.deinit(allocator);
        allocator.free(self.props);
        self.* = empty;
    }

    pub fn get(self: *const PropertySet, name: []const u8) ?*const Property {
        for (self.props) |*prop| {
            if (std.mem.eql(u8, prop.name(), name)) return prop;
        }
        return null;
    }

    /// Return the property with `name`, or `error.MissingProperty`.
    pub fn require(
        self: *const PropertySet,
        name: []const u8,
    ) error{MissingProperty}!*const Property {
        return self.get(name) orelse error.MissingProperty;
    }

    pub fn getValue(self: *const PropertySet, name: []const u8) ?u64 {
        const prop = self.get(name) orelse return null;
        return prop.value;
    }

    /// Build a name-to-id lookup table for this set.
    ///
    /// The keys are borrowed property-name slices and are not duplicated, so
    /// the map is only valid while `self` (and its properties) remain alive.
    /// The caller must `deinit(allocator)` the returned map, but must not free
    /// the keys separately.
    pub fn indexByName(
        self: *const PropertySet,
        allocator: std.mem.Allocator,
    ) !std.StringHashMapUnmanaged(handles.PropertyId) {
        var index: std.StringHashMapUnmanaged(handles.PropertyId) = .empty;
        errdefer index.deinit(allocator);

        try index.ensureTotalCapacity(allocator, @intCast(self.props.len));
        for (self.props) |*prop| {
            index.putAssumeCapacity(prop.name(), prop.id);
        }
        return index;
    }

    pub fn fetch(
        device: *Device,
        object: handles.ObjectId,
        allocator: std.mem.Allocator,
    ) !PropertySet {
        var query: uapi.struct_drm_mode_obj_get_properties = .{
            .obj_id = object.value(),
            .obj_type = object.objectType(),
        };
        try device.ioctl(uapi.DRM_IOCTL_MODE_OBJ_GETPROPERTIES, &query);

        const prop_count = query.count_props;
        if (prop_count == 0) return empty;

        const ids = try allocator.alloc(u32, prop_count);
        defer allocator.free(ids);
        const values = try allocator.alloc(u64, prop_count);
        defer allocator.free(values);

        query.props_ptr = @intFromPtr(ids.ptr);
        query.prop_values_ptr = @intFromPtr(values.ptr);
        query.count_props = prop_count;
        try device.ioctl(uapi.DRM_IOCTL_MODE_OBJ_GETPROPERTIES, &query);

        if (query.count_props > prop_count) return error.ResourceChanged;

        const props = try allocator.alloc(Property, query.count_props);
        errdefer allocator.free(props);

        var initialized: usize = 0;
        errdefer {
            for (props[0..initialized]) |*prop| prop.deinit(allocator);
        }

        for (ids[0..query.count_props], values[0..query.count_props], 0..) |id, value, i| {
            props[i] = try Property.get(device, handles.PropertyId.from(id), value, allocator);
            initialized += 1;
        }

        return .{ .props = props };
    }

    /// Fetch the contents of a BLOB property such as `EDID` or `PATH`.
    /// Returns `null` if the property does not exist or is not a blob.
    pub fn getBlob(
        self: *const PropertySet,
        device: *Device,
        name: []const u8,
        allocator: std.mem.Allocator,
    ) !?[]u8 {
        const prop = self.get(name) orelse return null;
        if (!prop.flags.isBlob()) return null;
        return try device.getPropertyBlob(prop.asBlobId(), allocator);
    }
};
