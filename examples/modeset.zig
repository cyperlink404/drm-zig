//! Minimal atomic modeset example.
//!
//! By default this only performs a TEST_ONLY atomic commit, so it is safe to
//! run on an active display. Pass `--commit` to actually change the mode.
//!
//! Usage:
//!   zig build run-modeset -- /dev/dri/card1
//!   zig build run-modeset -- /dev/dri/card1 --commit

const std = @import("std");
const drm = @import("drm");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);

    var path: []const u8 = "/dev/dri/card0";
    var commit = false;
    var want_master = false;
    var test_prime = false;
    for (args[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--commit")) {
            commit = true;
        } else if (std.mem.eql(u8, arg, "--master")) {
            want_master = true;
        } else if (std.mem.eql(u8, arg, "--prime")) {
            test_prime = true;
        } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            std.debug.print(
                "usage: drm-modeset [device] [--commit] [--master] [--prime]\n",
                .{},
            );
            return;
        } else {
            path = arg;
        }
    }

    var dev = try drm.Device.open(path);
    defer dev.close();

    if (want_master) {
        try dev.setMaster();
        std.debug.print("became DRM master on {s}\n", .{path});
    }
    defer if (want_master) dev.dropMaster() catch {};

    const version = try dev.getVersion();
    std.debug.print("device: {s} ({s})\n", .{ path, version.name() });

    var res = try drm.resources.get(&dev, allocator);
    defer res.deinit(allocator);

    var connector = try pickConnector(&dev, &res, allocator);
    defer connector.deinit(allocator);

    const mode = connector.preferredMode() orelse return error.NoMode;

    var encoder_id = connector.encoder_id;
    if (encoder_id == null and connector.encoders.len > 0) encoder_id = connector.encoders[0];
    const encoder = try drm.Encoder.get(&dev, encoder_id orelse return error.NoEncoder);

    var crtc_id = encoder.crtc_id;
    var crtc_index: ?usize = null;
    if (crtc_id) |wanted| {
        for (res.crtcs, 0..) |id, i| {
            if (id == wanted) {
                crtc_index = i;
                break;
            }
        }
    }
    if (crtc_id == null or crtc_index == null) {
        for (res.crtcs, 0..) |id, i| {
            if (i >= 32) break;
            if ((encoder.possible_crtcs & (@as(u32, 1) << @intCast(i))) != 0) {
                crtc_id = id;
                crtc_index = i;
                break;
            }
        }
    }
    const selected_crtc_index = crtc_index orelse return error.NoCrtc;
    const selected_crtc = crtc_id orelse return error.NoCrtc;

    var crtc = try drm.Crtc.get(&dev, selected_crtc, allocator);
    defer crtc.deinit(allocator);

    var plane = try pickPrimaryPlane(&dev, allocator, selected_crtc_index);
    defer plane.deinit(allocator);

    std.debug.print("connector: {s}-{d} [{s}]\n", .{
        connector.typeName(),
        connector.connector_type_id,
        connector.connection.label(),
    });
    std.debug.print("mode: {s} {d}x{d} @ {d:.2} Hz\n", .{
        mode.name(),
        mode.width(),
        mode.height(),
        mode.refreshHz(),
    });
    std.debug.print("crtc: {d}, encoder: {d}, plane: {d}\n", .{
        crtc.id.value(),
        encoder.id.value(),
        plane.id.value(),
    });

    var dumb = try drm.DumbBuffer.create(&dev, mode.width(), mode.height(), 32);
    defer dumb.deinit();
    dumb.fill(0x00204080);

    if (test_prime) {
        const prime_fd = try dev.primeHandleToFd(
            dumb.handle,
            drm.PrimeFlag.cloexec() | drm.PrimeFlag.readWrite(),
        );
        defer _ = std.os.linux.close(prime_fd);

        const imported = try dev.primeFdToHandle(prime_fd, 0);
        // Importing a buffer that belongs to this device may return the same
        // GEM handle. Never close a handle we did not create.
        if (imported != dumb.handle) {
            defer dev.closeGemHandle(imported) catch {};
        }

        std.debug.print("PRIME round-trip: dumb_handle={d}, fd={d}, imported handle={d}\n", .{
            dumb.handle,
            prime_fd,
            imported,
        });
    }

    var fb = try dumb.createFramebuffer(drm.fourcc.XRGB8888);
    defer fb.destroy();

    const mode_blob = try dev.createPropertyBlob(std.mem.asBytes(&mode.info));
    defer dev.destroyPropertyBlob(mode_blob) catch {};

    var req = drm.AtomicRequest.init(allocator);
    defer req.deinit();

    try req.set(.{ .connector = connector.id }, try propId(&connector.props, "CRTC_ID"), crtc.id.value());
    try req.set(.{ .crtc = crtc.id }, try propId(&crtc.props, "MODE_ID"), mode_blob.value());
    try req.set(.{ .crtc = crtc.id }, try propId(&crtc.props, "ACTIVE"), 1);

    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "CRTC_ID"), crtc.id.value());
    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "FB_ID"), fb.id.value());
    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "SRC_X"), 0);
    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "SRC_Y"), 0);
    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "SRC_W"), @as(u64, mode.width()) << 16);
    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "SRC_H"), @as(u64, mode.height()) << 16);
    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "CRTC_X"), 0);
    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "CRTC_Y"), 0);
    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "CRTC_W"), mode.width());
    try req.set(.{ .plane = plane.id }, try propId(&plane.props, "CRTC_H"), mode.height());

    req.validate(&dev) catch |err| {
        std.debug.print("test-only atomic commit failed: {s}\n", .{@errorName(err)});
        if (err == error.AccessDenied) {
            std.debug.print(
                "hint: DRM atomic ioctls require DRM master; run from a compositor session " ++
                    "or with CAP_SYS_ADMIN (and use --master only on an unused device)\n",
                .{},
            );
        }
        return err;
    };
    std.debug.print("test-only atomic commit succeeded\n", .{});

    if (!commit) {
        std.debug.print("pass --commit to apply the mode\n", .{});
        return;
    }

    try req.commit(&dev, .{
        .page_flip_event = true,
        .allow_modeset = true,
    }, 0x1234);

    std.debug.print("commit submitted, waiting for page flip...\n", .{});
    if (try drm.event.waitEvent(&dev, 5000)) |event| {
        switch (event) {
            .page_flip => |flip| {
                std.debug.print("page flip complete: crtc={d} seq={d} user_data=0x{x}\n", .{
                    flip.crtc_id.value(),
                    flip.sequence,
                    flip.user_data,
                });
            },
            else => std.debug.print("unexpected event\n", .{}),
        }
    } else {
        std.debug.print("timed out waiting for page flip\n", .{});
    }

    // Leave the CRTC disabled rather than showing a stale frame from a buffer
    // that is about to be destroyed.
    var disable = drm.AtomicRequest.init(allocator);
    defer disable.deinit();
    disable.set(.{ .connector = connector.id }, try propId(&connector.props, "CRTC_ID"), 0) catch {};
    disable.set(.{ .crtc = crtc.id }, try propId(&crtc.props, "ACTIVE"), 0) catch {};
    disable.set(.{ .plane = plane.id }, try propId(&plane.props, "CRTC_ID"), 0) catch {};
    disable.set(.{ .plane = plane.id }, try propId(&plane.props, "FB_ID"), 0) catch {};
    disable.commit(&dev, .{ .allow_modeset = true }, 0) catch |err| {
        std.debug.print("failed to disable CRTC: {s}\n", .{@errorName(err)});
    };
}

fn pickConnector(
    dev: *drm.Device,
    res: *const drm.Resources,
    allocator: std.mem.Allocator,
) !drm.Connector {
    for (res.connectors) |id| {
        var candidate = drm.Connector.get(dev, id, allocator) catch continue;
        if (candidate.connection == .connected and candidate.modes.len > 0) {
            return candidate;
        }
        candidate.deinit(allocator);
    }
    return error.NoConnectedConnector;
}

fn pickPrimaryPlane(
    dev: *drm.Device,
    allocator: std.mem.Allocator,
    crtc_index: usize,
) !drm.Plane {
    const plane_ids = try drm.resources.planeIds(dev, allocator);
    defer allocator.free(plane_ids);

    for (plane_ids) |id| {
        var candidate = drm.Plane.get(dev, id, allocator) catch continue;
        const plane_type = candidate.planeType();
        if (plane_type != .primary or
            !candidate.supportsCrtcIndex(crtc_index) or
            !candidate.supportsFormat(drm.fourcc.XRGB8888))
        {
            candidate.deinit(allocator);
            continue;
        }
        return candidate;
    }
    return error.NoPrimaryPlane;
}

fn propId(props: *const drm.PropertySet, name: []const u8) !drm.PropertyId {
    const prop = props.get(name) orelse {
        std.debug.print("missing property: {s}\n", .{name});
        return error.MissingProperty;
    };
    return prop.id;
}
