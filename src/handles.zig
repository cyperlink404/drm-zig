//! Strongly typed DRM object identifiers.
//!
//! The kernel uses `u32` for every mode object. These non-exhaustive enums
//! keep the wire format unchanged while preventing accidental mixing of
//! connector, CRTC, plane and framebuffer ids.

const std = @import("std");
const types = @import("./types.zig");

pub const ConnectorId = enum(u32) {
    _,

    pub fn from(raw: u32) ConnectorId {
        return @fromBackingInt(@intCast(raw));
    }

    pub fn value(self: ConnectorId) u32 {
        return @backingInt(self);
    }
};

pub const EncoderId = enum(u32) {
    _,

    pub fn from(raw: u32) EncoderId {
        return @fromBackingInt(@intCast(raw));
    }

    pub fn value(self: EncoderId) u32 {
        return @backingInt(self);
    }
};

pub const CrtcId = enum(u32) {
    _,

    pub fn from(raw: u32) CrtcId {
        return @fromBackingInt(@intCast(raw));
    }

    pub fn value(self: CrtcId) u32 {
        return @backingInt(self);
    }
};

pub const PlaneId = enum(u32) {
    _,

    pub fn from(raw: u32) PlaneId {
        return @fromBackingInt(@intCast(raw));
    }

    pub fn value(self: PlaneId) u32 {
        return @backingInt(self);
    }
};

pub const FramebufferId = enum(u32) {
    _,

    pub fn from(raw: u32) FramebufferId {
        return @fromBackingInt(@intCast(raw));
    }

    pub fn value(self: FramebufferId) u32 {
        return @backingInt(self);
    }
};

pub const PropertyId = enum(u32) {
    _,

    pub fn from(raw: u32) PropertyId {
        return @fromBackingInt(@intCast(raw));
    }

    pub fn value(self: PropertyId) u32 {
        return @backingInt(self);
    }
};

pub const BlobId = enum(u32) {
    _,

    pub fn from(raw: u32) BlobId {
        return @fromBackingInt(@intCast(raw));
    }

    pub fn value(self: BlobId) u32 {
        return @backingInt(self);
    }
};

pub const LesseeId = enum(u32) {
    _,

    pub fn from(raw: u32) LesseeId {
        return @fromBackingInt(@intCast(raw));
    }

    pub fn value(self: LesseeId) u32 {
        return @backingInt(self);
    }
};

/// A mode object of any type, used by the generic property/atomic APIs.
pub const ObjectId = union(enum) {
    crtc: CrtcId,
    connector: ConnectorId,
    encoder: EncoderId,
    plane: PlaneId,
    framebuffer: FramebufferId,
    property: PropertyId,
    blob: BlobId,

    pub fn value(self: ObjectId) u32 {
        return switch (self) {
            inline else => |id| @backingInt(id),
        };
    }

    pub fn objectType(self: ObjectId) u32 {
        return switch (self) {
            .crtc => types.ObjectType.crtc,
            .connector => types.ObjectType.connector,
            .encoder => types.ObjectType.encoder,
            .plane => types.ObjectType.plane,
            .framebuffer => types.ObjectType.fb,
            .property => types.ObjectType.property,
            .blob => types.ObjectType.blob,
        };
    }

    pub fn eql(a: ObjectId, b: ObjectId) bool {
        return std.meta.activeTag(a) == std.meta.activeTag(b) and a.value() == b.value();
    }
};
