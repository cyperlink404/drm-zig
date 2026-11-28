//! Opt-in KMS integration test. Run against a free DRM device, usually vkms:
//!
//!   sudo modprobe vkms
//!   zig build test-kms -- /dev/dri/card1
//!
//! The test requests DRM master, performs a modeset, waits for a page-flip
//! event, exercises the cursor plane when available, imports a DMA-BUF and
//! restores the previous connector/CRTC/plane state on exit.

const std = @import("std");
const drm = @import("drm");

const page_flip_user_data: u64 = 0x5eed_1234;

const Output = struct {
    connector: drm.Connector,
    crtc_id: drm.CrtcId,
};

const PlaneState = struct {
    crtc_id: ?u64,
    fb_id: ?u64,
    src_x: ?u64,
    src_y: ?u64,
    src_w: ?u64,
    src_h: ?u64,
    crtc_x: ?u64,
    crtc_y: ?u64,
    crtc_w: ?u64,
    crtc_h: ?u64,
    hotspot_x: ?u64,
    hotspot_y: ?u64,
};

const SavedState = struct {
    connector_crtc_id: ?u64,
    crtc_mode_id: ?u64,
    crtc_active: ?u64,
    primary: PlaneState,
    cursor: ?PlaneState,
};

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);

    var device_path: ?[]const u8 = null;
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            printUsage();
            return;
        }
        if (std.mem.startsWith(u8, arg, "-")) {
            std.debug.print("unknown option: {s}\n", .{arg});
            printUsage();
            return error.InvalidArgument;
        }
        if (device_path != null) {
            printUsage();
            return error.InvalidArgument;
        }
        device_path = arg;
    }

    const path = device_path orelse {
        printUsage();
        return error.MissingDevicePath;
    };

    var dev = try drm.Device.open(path);
    defer dev.close();

    const version = try dev.getVersion();
    std.debug.print("device: {s}, driver: {s} {d}.{d}.{d}\n", .{
        path,
        version.name(),
        version.major,
        version.minor,
        version.patchlevel,
    });

    const was_master = try dev.isMaster();
    if (!was_master) {
        try dev.setMaster();
        std.debug.print("acquired DRM master\n", .{});
    }
    defer if (!was_master) dev.dropMaster() catch {};

    var res = try drm.resources.get(&dev, allocator);
    defer res.deinit(allocator);

    var output = try pickOutput(&dev, &res, allocator);
    defer output.connector.deinit(allocator);

    const connector = &output.connector;
    const mode = connector.preferredMode() orelse return error.NoMode;
    std.debug.print("output: {s}-{d}, mode {s} {d}x{d}\n", .{
        connector.typeName(),
        connector.connector_type_id,
        mode.name(),
        mode.width(),
        mode.height(),
    });

    var crtc = try drm.Crtc.get(&dev, output.crtc_id, allocator);
    defer crtc.deinit(allocator);

    const crtc_index = for (res.crtcs, 0..) |id, index| {
        if (id == crtc.id) break index;
    } else return error.CrtcNotInResources;

    const primary_formats = [_]u32{drm.fourcc.XRGB8888};
    var primary = (try pickPlane(
        &dev,
        allocator,
        crtc_index,
        .primary,
        &primary_formats,
    )) orelse return error.NoPrimaryPlane;
    defer primary.deinit(allocator);

    const cursor_formats = [_]u32{ drm.fourcc.ARGB8888, drm.fourcc.XRGB8888 };
    var maybe_cursor = try pickPlane(
        &dev,
        allocator,
        crtc_index,
        .cursor,
        &cursor_formats,
    );
    defer if (maybe_cursor) |*cursor| cursor.deinit(allocator);

    var primary_buffer = try drm.ScanoutBuffer.create(
        &dev,
        mode.width(),
        mode.height(),
        32,
        drm.fourcc.XRGB8888,
    );
    defer primary_buffer.deinit();
    primary_buffer.dumb.fill(0x00204080);
    std.debug.print("dumb buffer + framebuffer: ok\n", .{});

    var cursor_buffer: ?drm.ScanoutBuffer = null;
    if (maybe_cursor != null) {
        cursor_buffer = drm.ScanoutBuffer.create(
            &dev,
            64,
            64,
            32,
            drm.fourcc.ARGB8888,
        ) catch |err| blk: {
            std.debug.print("cursor buffer skipped: {s}\n", .{@errorName(err)});
            break :blk null;
        };
        if (cursor_buffer) |*buffer| buffer.dumb.fill(0x80ff00ff);
    }
    defer if (cursor_buffer) |*buffer| buffer.deinit();

    const saved = saveState(connector, &crtc, &primary, if (maybe_cursor) |*cursor| cursor else null);
    defer restoreState(&dev, allocator, connector, &crtc, &primary, if (maybe_cursor) |*cursor| cursor else null, saved) catch |err| {
        std.debug.print("warning: failed to restore KMS state: {s}\n", .{@errorName(err)});
    };

    const mode_blob = try dev.createPropertyBlob(std.mem.asBytes(&mode.info));
    defer dev.destroyPropertyBlob(mode_blob) catch {};

    var request = drm.AtomicRequest.init(allocator);
    defer request.deinit();

    try request.set(.{ .connector = connector.id }, (try connector.props.require("CRTC_ID")).id, crtc.id.value());
    try request.set(.{ .crtc = crtc.id }, (try crtc.props.require("MODE_ID")).id, mode_blob.value());
    try request.set(.{ .crtc = crtc.id }, (try crtc.props.require("ACTIVE")).id, 1);
    try setPlaneBuffer(&request, &primary, &crtc, primary_buffer.framebuffer.id, mode.width(), mode.height());

    request.validate(&dev) catch |err| {
        std.debug.print("atomic TEST_ONLY failed: {s}", .{@errorName(err)});
        if (err == error.NoSpace) {
            std.debug.print(" (NoSpace: bandwidth or plane resources are insufficient)", .{});
        }
        std.debug.print("\n", .{});
        return err;
    };
    std.debug.print("atomic TEST_ONLY: ok\n", .{});

    try request.commit(&dev, .{
        .page_flip_event = true,
        .allow_modeset = true,
    }, page_flip_user_data);
    std.debug.print("initial modeset submitted, waiting for page flip...\n", .{});

    const event = (try drm.event.waitEvent(&dev, 5000)) orelse return error.PageFlipTimeout;
    switch (event) {
        .page_flip => |flip| {
            if (flip.crtc_id != crtc.id) return error.UnexpectedCrtc;
            if (flip.user_data != page_flip_user_data) return error.UnexpectedUserData;
            std.debug.print("page flip: crtc={d} seq={d} user_data=0x{x}\n", .{
                flip.crtc_id.value(),
                flip.sequence,
                flip.user_data,
            });
        },
        else => return error.UnexpectedEvent,
    }

    if (maybe_cursor) |*cursor| {
        if (cursor_buffer) |*buffer| {
            try testCursor(&dev, allocator, cursor, &crtc, buffer);
        } else {
            std.debug.print("cursor plane test skipped: no cursor buffer\n", .{});
        }
    } else {
        std.debug.print("cursor plane test skipped: no matching plane\n", .{});
    }

    try testDmaBufImport(&dev, path, 64, 64);
    std.debug.print("DMA-BUF import: ok\n", .{});

    std.debug.print("KMS integration test passed\n", .{});
}

fn printUsage() void {
    std.debug.print(
        "usage: drm-kms-test <device> [--help]\n" ++
            "example: zig build test-kms -- /dev/dri/card1\n" ++
            "note: this test takes DRM master, changes modes and restores state on exit\n",
        .{},
    );
}

fn pickOutput(
    dev: *drm.Device,
    res: *const drm.Resources,
    allocator: std.mem.Allocator,
) !Output {
    for (res.connectors) |id| {
        var connector = drm.Connector.get(dev, id, allocator) catch |err| {
            std.debug.print("connector {d}: skipped ({s})\n", .{ id.value(), @errorName(err) });
            continue;
        };

        if (connector.connection != .connected or connector.modes.len == 0) {
            connector.deinit(allocator);
            continue;
        }

        const crtc_id = pickCrtc(dev, &connector, res, allocator) catch |err| {
            std.debug.print("connector {d}: no usable CRTC ({s})\n", .{
                connector.id.value(),
                @errorName(err),
            });
            connector.deinit(allocator);
            continue;
        };

        return .{ .connector = connector, .crtc_id = crtc_id };
    }
    return error.NoConnectedOutput;
}

fn pickCrtc(
    dev: *drm.Device,
    connector: *const drm.Connector,
    res: *const drm.Resources,
    allocator: std.mem.Allocator,
) !drm.CrtcId {
    if (connector.encoder_id) |encoder_id| {
        const encoder = try drm.Encoder.get(dev, encoder_id);
        if (encoder.crtc_id) |crtc_id| return crtc_id;
    }

    const mask = try connector.possibleCrtcs(dev) orelse return error.NoEncoder;
    if (mask == 0) return error.EmptyPossibleCrtcs;

    const ids = try (drm.CrtcListFilter{ .mask = mask }).crtcs(res, allocator);
    defer allocator.free(ids);
    if (ids.len == 0) return error.NoCrtc;
    return ids[0];
}

fn pickPlane(
    dev: *drm.Device,
    allocator: std.mem.Allocator,
    crtc_index: usize,
    plane_type: drm.PlaneType,
    formats: []const u32,
) !?drm.Plane {
    const plane_ids = try drm.resources.planeIds(dev, allocator);
    defer allocator.free(plane_ids);

    for (plane_ids) |id| {
        var plane = drm.Plane.get(dev, id, allocator) catch continue;
        const kind = plane.planeType() orelse .overlay;
        if (kind != plane_type or
            !plane.supportsCrtcIndex(crtc_index) or
            !supportsAnyFormat(plane.formats, formats))
        {
            plane.deinit(allocator);
            continue;
        }
        return plane;
    }
    return null;
}

fn supportsAnyFormat(available: []const u32, wanted: []const u32) bool {
    for (wanted) |format| {
        if (std.mem.indexOfScalar(u32, available, format) != null) return true;
    }
    return false;
}

fn setPlaneBuffer(
    request: *drm.AtomicRequest,
    plane: *const drm.Plane,
    crtc: *const drm.Crtc,
    fb_id: drm.FramebufferId,
    width: u32,
    height: u32,
) !void {
    try request.set(.{ .plane = plane.id }, (try plane.props.require("CRTC_ID")).id, crtc.id.value());
    try request.set(.{ .plane = plane.id }, (try plane.props.require("FB_ID")).id, fb_id.value());
    try request.set(.{ .plane = plane.id }, (try plane.props.require("SRC_X")).id, 0);
    try request.set(.{ .plane = plane.id }, (try plane.props.require("SRC_Y")).id, 0);
    try request.set(.{ .plane = plane.id }, (try plane.props.require("SRC_W")).id, @as(u64, width) << 16);
    try request.set(.{ .plane = plane.id }, (try plane.props.require("SRC_H")).id, @as(u64, height) << 16);
    try request.set(.{ .plane = plane.id }, (try plane.props.require("CRTC_X")).id, 0);
    try request.set(.{ .plane = plane.id }, (try plane.props.require("CRTC_Y")).id, 0);
    try request.set(.{ .plane = plane.id }, (try plane.props.require("CRTC_W")).id, width);
    try request.set(.{ .plane = plane.id }, (try plane.props.require("CRTC_H")).id, height);
}

fn testCursor(
    dev: *drm.Device,
    allocator: std.mem.Allocator,
    cursor: *const drm.Plane,
    crtc: *const drm.Crtc,
    buffer: *const drm.ScanoutBuffer,
) !void {
    var request = drm.AtomicRequest.init(allocator);
    defer request.deinit();

    try setPlaneBuffer(&request, cursor, crtc, buffer.framebuffer.id, 64, 64);
    if (cursor.props.get("HOTSPOT_X")) |prop| {
        try request.set(.{ .plane = cursor.id }, prop.id, 0);
    }
    if (cursor.props.get("HOTSPOT_Y")) |prop| {
        try request.set(.{ .plane = cursor.id }, prop.id, 0);
    }

    try request.commit(dev, .{ .allow_modeset = false }, 0);
    std.debug.print("cursor plane: ok\n", .{});
}

fn testDmaBufImport(dev: *drm.Device, path: []const u8, width: u32, height: u32) !void {
    var dumb = try drm.DumbBuffer.create(dev, width, height, 32);
    defer dumb.deinit();

    const fd = try dev.primeHandleToFd(
        dumb.handle,
        drm.PrimeFlag.cloexec() | drm.PrimeFlag.readWrite(),
    );
    defer _ = std.os.linux.close(fd);

    // Import through a second DRM file description. Reopening or dup'ing the
    // original fd would share the per-file PRIME handle table: FD_TO_HANDLE
    // would return `dumb.handle` itself, and importFramebuffer's temporary
    // handle cleanup would close the source buffer.
    var peer = try drm.Device.open(path);
    defer peer.close();

    const planes = [_]drm.DmaBufPlane{.{
        .fd = fd,
        .pitch = dumb.pitch,
    }};
    var framebuffer = try drm.importFramebuffer(&peer, .{
        .width = width,
        .height = height,
        .format = drm.fourcc.XRGB8888,
        .planes = &planes,
    });
    defer framebuffer.deinit();

    // The source GEM handle must still be alive after the peer's temporary
    // import handle has been closed.
    var source_fb = try dumb.createFramebuffer(drm.fourcc.XRGB8888);
    try source_fb.destroy();
}

fn saveState(
    connector: *const drm.Connector,
    crtc: *const drm.Crtc,
    primary: *const drm.Plane,
    cursor: ?*const drm.Plane,
) SavedState {
    return .{
        .connector_crtc_id = connector.props.getValue("CRTC_ID"),
        .crtc_mode_id = crtc.props.getValue("MODE_ID"),
        .crtc_active = crtc.props.getValue("ACTIVE"),
        .primary = savePlaneState(primary),
        .cursor = if (cursor) |plane| savePlaneState(plane) else null,
    };
}

fn savePlaneState(plane: *const drm.Plane) PlaneState {
    return .{
        .crtc_id = plane.props.getValue("CRTC_ID"),
        .fb_id = plane.props.getValue("FB_ID"),
        .src_x = plane.props.getValue("SRC_X"),
        .src_y = plane.props.getValue("SRC_Y"),
        .src_w = plane.props.getValue("SRC_W"),
        .src_h = plane.props.getValue("SRC_H"),
        .crtc_x = plane.props.getValue("CRTC_X"),
        .crtc_y = plane.props.getValue("CRTC_Y"),
        .crtc_w = plane.props.getValue("CRTC_W"),
        .crtc_h = plane.props.getValue("CRTC_H"),
        .hotspot_x = plane.props.getValue("HOTSPOT_X"),
        .hotspot_y = plane.props.getValue("HOTSPOT_Y"),
    };
}

fn restoreState(
    dev: *drm.Device,
    allocator: std.mem.Allocator,
    connector: *const drm.Connector,
    crtc: *const drm.Crtc,
    primary: *const drm.Plane,
    cursor: ?*const drm.Plane,
    saved: SavedState,
) !void {
    var request = drm.AtomicRequest.init(allocator);
    defer request.deinit();

    try setPropertyIfPresent(&request, .{ .connector = connector.id }, &connector.props, "CRTC_ID", saved.connector_crtc_id);
    try setPropertyIfPresent(&request, .{ .crtc = crtc.id }, &crtc.props, "MODE_ID", saved.crtc_mode_id);
    try setPropertyIfPresent(&request, .{ .crtc = crtc.id }, &crtc.props, "ACTIVE", saved.crtc_active);
    try restorePlaneState(&request, primary, saved.primary);
    if (cursor) |plane| {
        if (saved.cursor) |state| try restorePlaneState(&request, plane, state);
    }

    request.commit(dev, .{ .allow_modeset = true }, 0) catch |err| switch (err) {
        error.EmptyRequest => return,
        else => return err,
    };
}

fn restorePlaneState(request: *drm.AtomicRequest, plane: *const drm.Plane, state: PlaneState) !void {
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "CRTC_ID", state.crtc_id);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "FB_ID", state.fb_id);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "SRC_X", state.src_x);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "SRC_Y", state.src_y);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "SRC_W", state.src_w);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "SRC_H", state.src_h);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "CRTC_X", state.crtc_x);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "CRTC_Y", state.crtc_y);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "CRTC_W", state.crtc_w);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "CRTC_H", state.crtc_h);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "HOTSPOT_X", state.hotspot_x);
    try setPropertyIfPresent(request, .{ .plane = plane.id }, &plane.props, "HOTSPOT_Y", state.hotspot_y);
}

fn setPropertyIfPresent(
    request: *drm.AtomicRequest,
    object_id: drm.ObjectId,
    props: *const drm.PropertySet,
    name: []const u8,
    value: ?u64,
) !void {
    const actual = value orelse return;
    const prop = props.get(name) orelse return;
    try request.set(object_id, prop.id, actual);
}
