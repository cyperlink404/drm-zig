//! ABI checks for the generated Linux DRM UAPI declarations.
//!
//! These are compile-time-independent assertions: they catch accidental field
//! reordering, width changes or lost padding in `src/uapi.zig`.

const std = @import("std");
const drm = @import("drm");

const uapi = drm.uapi;

// i386 SysV aligns `__u64` to 4 bytes (unlike x86_64, aarch64, etc.). The DRM
// UAPI ioctl numbers encode the resulting struct size, so a few layouts and
// numbers legitimately differ on i386. Everything else is deliberately
// identical across architectures because the UAPI uses fixed-width `__u64`
// instead of `unsigned long`.
const u64_align: usize = @alignOf(u64);
const u64_tail_pad: usize = u64_align - 4;

fn expectLayout(comptime T: type, comptime size: usize, comptime alignment: usize) !void {
    comptime {
        if (@sizeOf(T) != size) {
            @compileError(std.fmt.comptimePrint(
                "{s}: expected size {d}, found {d}",
                .{ @typeName(T), size, @sizeOf(T) },
            ));
        }
        if (@alignOf(T) != alignment) {
            @compileError(std.fmt.comptimePrint(
                "{s}: expected alignment {d}, found {d}",
                .{ @typeName(T), alignment, @alignOf(T) },
            ));
        }
    }
}

fn expectOffset(comptime T: type, comptime field: []const u8, comptime offset: usize) !void {
    comptime {
        if (@offsetOf(T, field) != offset) {
            @compileError(std.fmt.comptimePrint(
                "{s}.{s}: expected offset {d}, found {d}",
                .{ @typeName(T), field, offset, @offsetOf(T, field) },
            ));
        }
    }
}

fn expectIoctl(comptime actual: u32, comptime expected: u32) void {
    comptime {
        if (actual != expected) {
            @compileError(std.fmt.comptimePrint(
                "ioctl number: expected 0x{x:0>8}, found 0x{x:0>8}",
                .{ expected, actual },
            ));
        }
    }
}

test "DRM event ABI" {
    try expectLayout(uapi.struct_drm_event, 8, 4);
    try expectOffset(uapi.struct_drm_event, "type", 0);
    try expectOffset(uapi.struct_drm_event, "length", 4);

    const VBlank = uapi.struct_drm_event_vblank;
    try expectLayout(VBlank, 32, @alignOf(u64));
    try expectOffset(VBlank, "base", 0);
    try expectOffset(VBlank, "user_data", 8);
    try expectOffset(VBlank, "tv_sec", 16);
    try expectOffset(VBlank, "tv_usec", 20);
    try expectOffset(VBlank, "sequence", 24);
    try expectOffset(VBlank, "crtc_id", 28);

    const Sequence = uapi.struct_drm_event_crtc_sequence;
    try expectLayout(Sequence, 32, @alignOf(u64));
    try expectOffset(Sequence, "base", 0);
    try expectOffset(Sequence, "user_data", 8);
    try expectOffset(Sequence, "time_ns", 16);
    try expectOffset(Sequence, "sequence", 24);
}

test "atomic and framebuffer ABI" {
    const Atomic = uapi.struct_drm_mode_atomic;
    try expectLayout(Atomic, 56, @alignOf(u64));
    try expectOffset(Atomic, "flags", 0);
    try expectOffset(Atomic, "count_objs", 4);
    try expectOffset(Atomic, "objs_ptr", 8);
    try expectOffset(Atomic, "count_props_ptr", 16);
    try expectOffset(Atomic, "props_ptr", 24);
    try expectOffset(Atomic, "prop_values_ptr", 32);
    try expectOffset(Atomic, "reserved", 40);
    try expectOffset(Atomic, "user_data", 48);

    const Fb2 = uapi.struct_drm_mode_fb_cmd2;
    try expectLayout(Fb2, 100 + u64_tail_pad, u64_align);
    try expectOffset(Fb2, "fb_id", 0);
    try expectOffset(Fb2, "width", 4);
    try expectOffset(Fb2, "height", 8);
    try expectOffset(Fb2, "pixel_format", 12);
    try expectOffset(Fb2, "flags", 16);
    try expectOffset(Fb2, "handles", 20);
    try expectOffset(Fb2, "pitches", 36);
    try expectOffset(Fb2, "offsets", 52);
    try expectOffset(Fb2, "modifier", 68 + u64_tail_pad);

    const Fb = uapi.struct_drm_mode_fb_cmd;
    try expectLayout(Fb, 28, 4);
    try expectOffset(Fb, "handle", 24);

    const Dirty = uapi.struct_drm_mode_fb_dirty_cmd;
    try expectLayout(Dirty, 24, @alignOf(u64));
    try expectOffset(Dirty, "fb_id", 0);
    try expectOffset(Dirty, "num_clips", 12);
    try expectOffset(Dirty, "clips_ptr", 16);
}

test "dumb buffer ABI" {
    const Create = uapi.struct_drm_mode_create_dumb;
    try expectLayout(Create, 32, @alignOf(u64));
    try expectOffset(Create, "height", 0);
    try expectOffset(Create, "width", 4);
    try expectOffset(Create, "bpp", 8);
    try expectOffset(Create, "flags", 12);
    try expectOffset(Create, "handle", 16);
    try expectOffset(Create, "pitch", 20);
    try expectOffset(Create, "size", 24);

    const Map = uapi.struct_drm_mode_map_dumb;
    try expectLayout(Map, 16, @alignOf(u64));
    try expectOffset(Map, "handle", 0);
    try expectOffset(Map, "pad", 4);
    try expectOffset(Map, "offset", 8);

    const Destroy = uapi.struct_drm_mode_destroy_dumb;
    try expectLayout(Destroy, 4, 4);
    try expectOffset(Destroy, "handle", 0);
}

test "resource and connector ABI" {
    const CardRes = uapi.struct_drm_mode_card_res;
    try expectLayout(CardRes, 64, @alignOf(u64));
    try expectOffset(CardRes, "fb_id_ptr", 0);
    try expectOffset(CardRes, "crtc_id_ptr", 8);
    try expectOffset(CardRes, "connector_id_ptr", 16);
    try expectOffset(CardRes, "encoder_id_ptr", 24);
    try expectOffset(CardRes, "count_fbs", 32);
    try expectOffset(CardRes, "count_crtcs", 36);
    try expectOffset(CardRes, "count_connectors", 40);
    try expectOffset(CardRes, "count_encoders", 44);
    try expectOffset(CardRes, "min_width", 48);
    try expectOffset(CardRes, "max_width", 52);
    try expectOffset(CardRes, "min_height", 56);
    try expectOffset(CardRes, "max_height", 60);

    const Connector = uapi.struct_drm_mode_get_connector;
    try expectLayout(Connector, 80, @alignOf(u64));
    try expectOffset(Connector, "encoders_ptr", 0);
    try expectOffset(Connector, "modes_ptr", 8);
    try expectOffset(Connector, "props_ptr", 16);
    try expectOffset(Connector, "prop_values_ptr", 24);
    try expectOffset(Connector, "count_modes", 32);
    try expectOffset(Connector, "count_props", 36);
    try expectOffset(Connector, "count_encoders", 40);
    try expectOffset(Connector, "encoder_id", 44);
    try expectOffset(Connector, "connector_id", 48);
    try expectOffset(Connector, "connector_type", 52);
    try expectOffset(Connector, "connector_type_id", 56);
    try expectOffset(Connector, "connection", 60);
    try expectOffset(Connector, "mm_width", 64);
    try expectOffset(Connector, "mm_height", 68);
    try expectOffset(Connector, "subpixel", 72);
    try expectOffset(Connector, "pad", 76);

    const Encoder = uapi.struct_drm_mode_get_encoder;
    try expectLayout(Encoder, 20, 4);
    try expectOffset(Encoder, "encoder_id", 0);
    try expectOffset(Encoder, "encoder_type", 4);
    try expectOffset(Encoder, "crtc_id", 8);
    try expectOffset(Encoder, "possible_crtcs", 12);
    try expectOffset(Encoder, "possible_clones", 16);
}

test "CRTC and plane ABI" {
    const Crtc = uapi.struct_drm_mode_crtc;
    try expectLayout(Crtc, 104, @alignOf(u64));
    try expectOffset(Crtc, "set_connectors_ptr", 0);
    try expectOffset(Crtc, "count_connectors", 8);
    try expectOffset(Crtc, "crtc_id", 12);
    try expectOffset(Crtc, "fb_id", 16);
    try expectOffset(Crtc, "x", 20);
    try expectOffset(Crtc, "y", 24);
    try expectOffset(Crtc, "gamma_size", 28);
    try expectOffset(Crtc, "mode_valid", 32);
    try expectOffset(Crtc, "mode", 36);

    const Plane = uapi.struct_drm_mode_get_plane;
    try expectLayout(Plane, 32, @alignOf(u64));
    try expectOffset(Plane, "plane_id", 0);
    try expectOffset(Plane, "crtc_id", 4);
    try expectOffset(Plane, "fb_id", 8);
    try expectOffset(Plane, "possible_crtcs", 12);
    try expectOffset(Plane, "gamma_size", 16);
    try expectOffset(Plane, "count_format_types", 20);
    try expectOffset(Plane, "format_type_ptr", 24);

    const PlaneRes = uapi.struct_drm_mode_get_plane_res;
    try expectLayout(PlaneRes, 12 + u64_tail_pad, u64_align);
    try expectOffset(PlaneRes, "plane_id_ptr", 0);
    try expectOffset(PlaneRes, "count_planes", 8);

    const ModeInfo = uapi.struct_drm_mode_modeinfo;
    try expectLayout(ModeInfo, 68, 4);
    try expectOffset(ModeInfo, "clock", 0);
    try expectOffset(ModeInfo, "hdisplay", 4);
    try expectOffset(ModeInfo, "vrefresh", 24);
    try expectOffset(ModeInfo, "flags", 28);
    try expectOffset(ModeInfo, "type", 32);
    try expectOffset(ModeInfo, "name", 36);

    const CrtcLut = uapi.struct_drm_mode_crtc_lut;
    try expectLayout(CrtcLut, 32, @alignOf(u64));
    try expectOffset(CrtcLut, "crtc_id", 0);
    try expectOffset(CrtcLut, "gamma_size", 4);
    try expectOffset(CrtcLut, "red", 8);
    try expectOffset(CrtcLut, "green", 16);
    try expectOffset(CrtcLut, "blue", 24);
}

test "property ABI" {
    const Property = uapi.struct_drm_mode_get_property;
    try expectLayout(Property, 64, @alignOf(u64));
    try expectOffset(Property, "values_ptr", 0);
    try expectOffset(Property, "enum_blob_ptr", 8);
    try expectOffset(Property, "prop_id", 16);
    try expectOffset(Property, "flags", 20);
    try expectOffset(Property, "name", 24);
    try expectOffset(Property, "count_values", 56);
    try expectOffset(Property, "count_enum_blobs", 60);

    const ObjProps = uapi.struct_drm_mode_obj_get_properties;
    try expectLayout(ObjProps, 28 + u64_tail_pad, u64_align);
    try expectOffset(ObjProps, "props_ptr", 0);
    try expectOffset(ObjProps, "prop_values_ptr", 8);
    try expectOffset(ObjProps, "count_props", 16);
    try expectOffset(ObjProps, "obj_id", 20);
    try expectOffset(ObjProps, "obj_type", 24);

    const ObjSet = uapi.struct_drm_mode_obj_set_property;
    try expectLayout(ObjSet, 20 + u64_tail_pad, u64_align);
    try expectOffset(ObjSet, "value", 0);
    try expectOffset(ObjSet, "prop_id", 8);
    try expectOffset(ObjSet, "obj_id", 12);
    try expectOffset(ObjSet, "obj_type", 16);

    const Blob = uapi.struct_drm_mode_get_blob;
    try expectLayout(Blob, 16, @alignOf(u64));
    try expectOffset(Blob, "blob_id", 0);
    try expectOffset(Blob, "length", 4);
    try expectOffset(Blob, "data", 8);

    const CreateBlob = uapi.struct_drm_mode_create_blob;
    try expectLayout(CreateBlob, 16, @alignOf(u64));
    try expectOffset(CreateBlob, "data", 0);
    try expectOffset(CreateBlob, "length", 8);
    try expectOffset(CreateBlob, "blob_id", 12);
}

test "format modifier ABI" {
    const Header = uapi.struct_drm_format_modifier_blob;
    try expectLayout(Header, 24, 4);
    try expectOffset(Header, "version", 0);
    try expectOffset(Header, "flags", 4);
    try expectOffset(Header, "count_formats", 8);
    try expectOffset(Header, "formats_offset", 12);
    try expectOffset(Header, "count_modifiers", 16);
    try expectOffset(Header, "modifiers_offset", 20);

    const Modifier = uapi.struct_drm_format_modifier;
    try expectLayout(Modifier, 24, @alignOf(u64));
    try expectOffset(Modifier, "formats", 0);
    try expectOffset(Modifier, "offset", 8);
    try expectOffset(Modifier, "pad", 12);
    try expectOffset(Modifier, "modifier", 16);
}

test "syncobj ABI" {
    const Wait = uapi.struct_drm_syncobj_wait;
    try expectLayout(Wait, 40, @alignOf(u64));
    try expectOffset(Wait, "handles", 0);
    try expectOffset(Wait, "timeout_nsec", 8);
    try expectOffset(Wait, "count_handles", 16);
    try expectOffset(Wait, "flags", 20);
    try expectOffset(Wait, "first_signaled", 24);
    try expectOffset(Wait, "pad", 28);
    try expectOffset(Wait, "deadline_nsec", 32);

    const TimelineWait = uapi.struct_drm_syncobj_timeline_wait;
    try expectLayout(TimelineWait, 48, @alignOf(u64));
    try expectOffset(TimelineWait, "handles", 0);
    try expectOffset(TimelineWait, "points", 8);
    try expectOffset(TimelineWait, "timeout_nsec", 16);
    try expectOffset(TimelineWait, "count_handles", 24);
    try expectOffset(TimelineWait, "flags", 28);
    try expectOffset(TimelineWait, "first_signaled", 32);
    try expectOffset(TimelineWait, "pad", 36);
    try expectOffset(TimelineWait, "deadline_nsec", 40);

    const Array = uapi.struct_drm_syncobj_array;
    try expectLayout(Array, 16, @alignOf(u64));
    try expectOffset(Array, "handles", 0);
    try expectOffset(Array, "count_handles", 8);
    try expectOffset(Array, "pad", 12);

    const TimelineArray = uapi.struct_drm_syncobj_timeline_array;
    try expectLayout(TimelineArray, 24, @alignOf(u64));
    try expectOffset(TimelineArray, "handles", 0);
    try expectOffset(TimelineArray, "points", 8);
    try expectOffset(TimelineArray, "count_handles", 16);
    try expectOffset(TimelineArray, "flags", 20);
}

test "plane, cursor and legacy ABI" {
    const SetPlane = uapi.struct_drm_mode_set_plane;
    try expectLayout(SetPlane, 48, 4);
    try expectOffset(SetPlane, "plane_id", 0);
    try expectOffset(SetPlane, "crtc_id", 4);
    try expectOffset(SetPlane, "fb_id", 8);
    try expectOffset(SetPlane, "flags", 12);
    try expectOffset(SetPlane, "crtc_x", 16);
    try expectOffset(SetPlane, "crtc_y", 20);
    try expectOffset(SetPlane, "crtc_w", 24);
    try expectOffset(SetPlane, "crtc_h", 28);
    try expectOffset(SetPlane, "src_x", 32);
    try expectOffset(SetPlane, "src_y", 36);
    try expectOffset(SetPlane, "src_h", 40);
    try expectOffset(SetPlane, "src_w", 44);

    const Cursor = uapi.struct_drm_mode_cursor;
    try expectLayout(Cursor, 28, 4);
    try expectOffset(Cursor, "flags", 0);
    try expectOffset(Cursor, "crtc_id", 4);
    try expectOffset(Cursor, "x", 8);
    try expectOffset(Cursor, "y", 12);
    try expectOffset(Cursor, "width", 16);
    try expectOffset(Cursor, "height", 20);
    try expectOffset(Cursor, "handle", 24);

    const Cursor2 = uapi.struct_drm_mode_cursor2;
    try expectLayout(Cursor2, 36, 4);
    try expectOffset(Cursor2, "handle", 24);
    try expectOffset(Cursor2, "hot_x", 28);
    try expectOffset(Cursor2, "hot_y", 32);

    const CloseFb = uapi.struct_drm_mode_closefb;
    try expectLayout(CloseFb, 8, 4);
    try expectOffset(CloseFb, "fb_id", 0);
    try expectOffset(CloseFb, "pad", 4);
}

test "lease and sequence ABI" {
    const CreateLease = uapi.struct_drm_mode_create_lease;
    try expectLayout(CreateLease, 24, @alignOf(u64));
    try expectOffset(CreateLease, "object_ids", 0);
    try expectOffset(CreateLease, "object_count", 8);
    try expectOffset(CreateLease, "flags", 12);
    try expectOffset(CreateLease, "lessee_id", 16);
    try expectOffset(CreateLease, "fd", 20);

    const ListLessees = uapi.struct_drm_mode_list_lessees;
    try expectLayout(ListLessees, 16, @alignOf(u64));
    try expectOffset(ListLessees, "count_lessees", 0);
    try expectOffset(ListLessees, "pad", 4);
    try expectOffset(ListLessees, "lessees_ptr", 8);

    const GetLease = uapi.struct_drm_mode_get_lease;
    try expectLayout(GetLease, 16, @alignOf(u64));
    try expectOffset(GetLease, "count_objects", 0);
    try expectOffset(GetLease, "pad", 4);
    try expectOffset(GetLease, "objects_ptr", 8);

    const Revoke = uapi.struct_drm_mode_revoke_lease;
    try expectLayout(Revoke, 4, 4);
    try expectOffset(Revoke, "lessee_id", 0);

    const GetSequence = uapi.struct_drm_crtc_get_sequence;
    try expectLayout(GetSequence, 24, @alignOf(u64));
    try expectOffset(GetSequence, "crtc_id", 0);
    try expectOffset(GetSequence, "active", 4);
    try expectOffset(GetSequence, "sequence", 8);
    try expectOffset(GetSequence, "sequence_ns", 16);

    const QueueSequence = uapi.struct_drm_crtc_queue_sequence;
    try expectLayout(QueueSequence, 24, @alignOf(u64));
    try expectOffset(QueueSequence, "crtc_id", 0);
    try expectOffset(QueueSequence, "flags", 4);
    try expectOffset(QueueSequence, "sequence", 8);
    try expectOffset(QueueSequence, "user_data", 16);
}

test "syncobj create, transfer and eventfd ABI" {
    const Create = uapi.struct_drm_syncobj_create;
    try expectLayout(Create, 8, 4);
    try expectOffset(Create, "handle", 0);
    try expectOffset(Create, "flags", 4);

    const Destroy = uapi.struct_drm_syncobj_destroy;
    try expectLayout(Destroy, 8, 4);
    try expectOffset(Destroy, "handle", 0);
    try expectOffset(Destroy, "pad", 4);

    const Handle = uapi.struct_drm_syncobj_handle;
    try expectLayout(Handle, 24, @alignOf(u64));
    try expectOffset(Handle, "handle", 0);
    try expectOffset(Handle, "flags", 4);
    try expectOffset(Handle, "fd", 8);
    try expectOffset(Handle, "pad", 12);
    try expectOffset(Handle, "point", 16);

    const Transfer = uapi.struct_drm_syncobj_transfer;
    try expectLayout(Transfer, 32, @alignOf(u64));
    try expectOffset(Transfer, "src_handle", 0);
    try expectOffset(Transfer, "dst_handle", 4);
    try expectOffset(Transfer, "src_point", 8);
    try expectOffset(Transfer, "dst_point", 16);
    try expectOffset(Transfer, "flags", 24);
    try expectOffset(Transfer, "pad", 28);

    const EventFd = uapi.struct_drm_syncobj_eventfd;
    try expectLayout(EventFd, 24, @alignOf(u64));
    try expectOffset(EventFd, "handle", 0);
    try expectOffset(EventFd, "flags", 4);
    try expectOffset(EventFd, "point", 8);
    try expectOffset(EventFd, "fd", 16);
    try expectOffset(EventFd, "pad", 20);
}

test "prime and page flip ABI" {
    const Prime = uapi.struct_drm_prime_handle;
    try expectLayout(Prime, 12, 4);
    try expectOffset(Prime, "handle", 0);
    try expectOffset(Prime, "flags", 4);
    try expectOffset(Prime, "fd", 8);

    const Flip = uapi.struct_drm_mode_crtc_page_flip;
    try expectLayout(Flip, 24, @alignOf(u64));
    try expectOffset(Flip, "crtc_id", 0);
    try expectOffset(Flip, "fb_id", 4);
    try expectOffset(Flip, "flags", 8);
    try expectOffset(Flip, "reserved", 12);
    try expectOffset(Flip, "user_data", 16);

    const Target = uapi.struct_drm_mode_crtc_page_flip_target;
    try expectLayout(Target, 24, @alignOf(u64));
    try expectOffset(Target, "crtc_id", 0);
    try expectOffset(Target, "fb_id", 4);
    try expectOffset(Target, "flags", 8);
    try expectOffset(Target, "sequence", 12);
    try expectOffset(Target, "user_data", 16);
}

test "ioctl numbers match the Linux UAPI" {
    // The asm-generic _IOC encoding used by the architectures in CI.
    const builtin = @import("builtin");
    const asm_generic = switch (builtin.cpu.arch) {
        .x86, .x86_64, .aarch64, .arm, .riscv32, .riscv64, .loongarch64 => true,
        else => false,
    };

    if (comptime asm_generic) {
        const version_ioctl: u32 = if (@sizeOf(usize) == 8) 0xc0406400 else 0xc0246400;
        const planeres_ioctl: u32 = if (u64_tail_pad == 4) 0xc01064b5 else 0xc00c64b5;
        const objprops_ioctl: u32 = if (u64_tail_pad == 4) 0xc02064b9 else 0xc01c64b9;
        const objset_ioctl: u32 = if (u64_tail_pad == 4) 0xc01864ba else 0xc01464ba;
        const addfb2_ioctl: u32 = if (u64_tail_pad == 4) 0xc06864b8 else 0xc06464b8;

        expectIoctl(@intCast(uapi.DRM_IOCTL_VERSION), version_ioctl);
        expectIoctl(@intCast(uapi.DRM_IOCTL_GET_CAP), 0xc010640c);
        expectIoctl(@intCast(uapi.DRM_IOCTL_SET_CLIENT_CAP), 0x4010640d);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_GETRESOURCES), 0xc04064a0);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_GETCONNECTOR), 0xc05064a7);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_GETENCODER), 0xc01464a6);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_GETCRTC), 0xc06864a1);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_GETPLANE), 0xc02064b6);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_GETPLANERESOURCES), planeres_ioctl);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_GETPROPERTY), 0xc04064aa);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_OBJ_GETPROPERTIES), objprops_ioctl);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_OBJ_SETPROPERTY), objset_ioctl);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_CREATEPROPBLOB), 0xc01064bd);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_DESTROYPROPBLOB), 0xc00464be);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_GETPROPBLOB), 0xc01064ac);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_ADDFB2), addfb2_ioctl);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_RMFB), 0xc00464af);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_ATOMIC), 0xc03864bc);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_CREATE_DUMB), 0xc02064b2);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_MAP_DUMB), 0xc01064b3);
        expectIoctl(@intCast(uapi.DRM_IOCTL_MODE_DESTROY_DUMB), 0xc00464b4);
        expectIoctl(@intCast(uapi.DRM_IOCTL_GEM_CLOSE), 0x40086409);
        expectIoctl(@intCast(uapi.DRM_IOCTL_PRIME_FD_TO_HANDLE), 0xc00c642e);
        expectIoctl(@intCast(uapi.DRM_IOCTL_PRIME_HANDLE_TO_FD), 0xc00c642d);
        expectIoctl(@intCast(uapi.DRM_IOCTL_SYNCOBJ_CREATE), 0xc00864bf);
        expectIoctl(@intCast(uapi.DRM_IOCTL_SYNCOBJ_DESTROY), 0xc00864c0);
        expectIoctl(@intCast(uapi.DRM_IOCTL_SYNCOBJ_WAIT), 0xc02864c3);
    }
}
