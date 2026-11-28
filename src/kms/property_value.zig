//! A typed, allocation-free view over a KMS property's current value.
//!
//! `Property.value` is always a raw `u64` on the wire; the property flags say
//! how that integer should be interpreted. `fromProperty` applies the DRM type
//! flags in priority order and returns a tagged `Value`.
//!
//! Slices in the result borrow from the `Property` that was inspected:
//! `Value.enumerated.name` points into the property's `enums` storage.

const std = @import("std");
const Property = @import("./property.zig").Property;
const handles = @import("../handles.zig");

pub const EnumValue = struct {
    value: u64,
    /// Symbolic name from the property's enum table, or `null` when the
    /// current value has no matching entry. Borrowed from the `Property`.
    name: ?[]const u8,
};

pub const Value = union(enum) {
    /// Unrecognized or untyped property; the raw wire value.
    raw: u64,
    /// Kernel boolean convention (a 0..1 range or an untyped flag-only
    /// property).
    boolean: bool,
    /// Unsigned range property.
    unsigned: u64,
    /// Signed range property.
    signed: i64,
    /// Enumerated property and its optional symbolic name.
    enumerated: EnumValue,
    /// Bitmask property.
    bitmask: u64,
    /// Blob property id.
    blob: handles.BlobId,
    /// Object id. The object type is not encoded in the property value.
    object: u32,
};

/// Convert a property's current value into a typed view.
///
/// Type flags are checked in this order:
///
/// 1. `blob`
/// 2. `object`
/// 3. `signed_range`
/// 4. `range`
/// 5. `bitmask`
/// 6. `enumerated`
/// 7. booleans
/// 8. raw fallback
///
/// The kernel has no dedicated boolean property flag. A boolean is normally
/// represented as a `range` property with bounds `{0, 1}`, or as an untyped
/// property whose only flags are `immutable`, `pending` or `atomic`. Those
/// become `.boolean`; all other ranges become `.unsigned`. Anything that still
/// has no recognizable type remains `.raw` so the wire value is never lost.
///
/// This function does not allocate and the returned enum name is only valid
/// while the source property's enum storage is alive.
pub fn fromProperty(prop: *const Property) Value {
    const flags = prop.flags;

    if (flags.blob) return .{ .blob = prop.asBlobId() };
    if (flags.object) return .{ .object = prop.asObjectId() };
    if (flags.signed_range) return .{ .signed = prop.asI64() };

    if (flags.range) {
        // DRM encodes booleans as a range of exactly 0..1.
        if (prop.values.len >= 2 and prop.values[0] == 0 and prop.values[1] == 1) {
            return .{ .boolean = prop.asBool() };
        }
        return .{ .unsigned = prop.asU64() };
    }

    if (flags.bitmask) return .{ .bitmask = prop.asU64() };

    if (flags.enumerated) {
        return .{ .enumerated = .{
            .value = prop.value,
            .name = prop.asEnumName(),
        } };
    }

    // No explicit type flag: immutable/pending/atomic-only properties are the
    // other way the kernel represents simple on/off switches.
    if (flags.immutable or flags.pending or flags.atomic) {
        return .{ .boolean = prop.asBool() };
    }

    return .{ .raw = prop.value };
}

/// Truthiness of a scalar property value.
///
/// Returns `null` for blob and object handles, which have no boolean meaning.
pub fn asBool(v: Value) ?bool {
    return switch (v) {
        .boolean => |b| b,
        .raw => |raw| raw != 0,
        .unsigned => |u| u != 0,
        .signed => |s| s != 0,
        .enumerated => |e| e.value != 0,
        .bitmask => |m| m != 0,
        .blob, .object => null,
    };
}

/// Numeric value as an unsigned integer.
///
/// Booleans become 0 or 1, object/blob handles yield their raw ids, and a
/// negative signed value returns `null` because it cannot be represented.
pub fn asU64(v: Value) ?u64 {
    return switch (v) {
        .raw => |raw| raw,
        .boolean => |b| @intFromBool(b),
        .unsigned => |u| u,
        .signed => |s| if (s < 0) null else @intCast(s),
        .enumerated => |e| e.value,
        .bitmask => |m| m,
        .blob => |b| b.value(),
        .object => |o| o,
    };
}

/// Numeric value as a signed integer.
///
/// Booleans become 0 or 1, object/blob handles yield their raw ids, and an
/// unsigned value that does not fit in `i64` returns `null`.
pub fn asI64(v: Value) ?i64 {
    return switch (v) {
        .raw => |raw| std.math.cast(i64, raw),
        .boolean => |b| @intFromBool(b),
        .unsigned => |u| std.math.cast(i64, u),
        .signed => |s| s,
        .enumerated => |e| std.math.cast(i64, e.value),
        .bitmask => |m| std.math.cast(i64, m),
        .blob => |b| @as(i64, b.value()),
        .object => |o| @as(i64, o),
    };
}
