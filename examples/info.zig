//! Enumerate DRM devices, connectors, CRTCs, encoders and planes.
//!
//! Usage:
//!   zig build run-info
//!   zig build run-info -- /dev/dri/card0

const std = @import("std");
const drm = @import("drm");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);

    if (args.len > 1 and
        (std.mem.eql(u8, args[1], "--help") or std.mem.eql(u8, args[1], "-h")))
    {
        std.debug.print("usage: drm-info [device]\n", .{});
        return;
    }

    if (args.len > 1) {
        try printDevice(allocator, args[1]);
        return;
    }

    const devices = try drm.listDevices(init.io, allocator);
    defer drm.enumerate.freeDevices(devices, allocator);

    if (devices.len == 0) {
        std.debug.print("no DRM devices found under /dev/dri\n", .{});
        return;
    }

    for (devices) |device| {
        std.debug.print("== {s} ({s}) ==\n", .{
            device.node_path,
            device.node_name,
        });
        printDevice(allocator, device.node_path) catch |err| {
            std.debug.print("  error: {s}\n", .{@errorName(err)});
        };
    }
}

fn printDevice(allocator: std.mem.Allocator, path: []const u8) !void {
    var dev = try drm.Device.open(path);
    defer dev.close();

    const version = try dev.getVersion();
    std.debug.print("driver: {s} {d}.{d}.{d} ({s})\n", .{
        version.name(),
        version.major,
        version.minor,
        version.patchlevel,
        version.date(),
    });

    const bus_id = try dev.getBusId(allocator);
    defer allocator.free(bus_id);
    std.debug.print("unique: {s}, master: {}\n", .{
        bus_id,
        dev.isMaster() catch false,
    });

    var device_info = try dev.getDeviceInfo(allocator);
    defer device_info.deinit(allocator);
    std.debug.print(
        "node: {s} ({s}), bus={s}, driver={s}, ids={x}:{x}, dev={d}:{d}, rev=0x{x}\n",
        .{
            device_info.node_name,
            @tagName(device_info.node_type),
            @tagName(device_info.bus_type),
            device_info.driver orelse "-",
            device_info.vendor_id orelse 0,
            device_info.device_id orelse 0,
            device_info.dev_major,
            device_info.dev_minor,
            device_info.revision orelse 0,
        },
    );
    std.debug.print("nodes: card={s} control={s} render={s}\n", .{
        device_info.primary_path orelse "-",
        device_info.control_path orelse "-",
        device_info.render_path orelse "-",
    });

    std.debug.print("caps: dumb={} prime={} addfb2_modifiers={} syncobj={} async_flip={}\n", .{
        cap(&dev, .dumb_buffer),
        cap(&dev, .prime),
        cap(&dev, .addfb2_modifiers),
        cap(&dev, .syncobj),
        cap(&dev, .async_page_flip),
    });

    var res = try drm.resources.get(&dev, allocator);
    defer res.deinit(allocator);

    std.debug.print("resources: {d} connectors, {d} crtcs, {d} encoders, {d} fbs\n", .{
        res.connectors.len,
        res.crtcs.len,
        res.encoders.len,
        res.fbs.len,
    });

    for (res.connectors) |id| {
        printConnector(&dev, id, allocator) catch |err| {
            std.debug.print("  connector {d}: error: {s}\n", .{ id.value(), @errorName(err) });
        };
    }

    for (res.crtcs) |id| {
        printCrtc(&dev, id, allocator) catch |err| {
            std.debug.print("  crtc {d}: error: {s}\n", .{ id.value(), @errorName(err) });
        };
    }

    for (res.encoders) |id| {
        const enc = drm.Encoder.get(&dev, id) catch |err| {
            std.debug.print("  encoder {d}: error: {s}\n", .{ id.value(), @errorName(err) });
            continue;
        };
        std.debug.print("  encoder {d}: {s}, crtc={d}, possible_crtcs=0x{x}\n", .{
            enc.id.value(),
            enc.typeName(),
            if (enc.crtc_id) |crtc_id| crtc_id.value() else 0,
            enc.possible_crtcs,
        });
    }

    const plane_ids = try drm.resources.planeIds(&dev, allocator);
    defer allocator.free(plane_ids);

    for (plane_ids) |id| {
        printPlane(&dev, id, allocator) catch |err| {
            std.debug.print("  plane {d}: error: {s}\n", .{ id.value(), @errorName(err) });
        };
    }
}

fn printConnector(dev: *drm.Device, id: drm.ConnectorId, allocator: std.mem.Allocator) !void {
    var conn = try drm.Connector.getCurrent(dev, id, allocator);
    defer conn.deinit(allocator);

    std.debug.print("  connector {d}: {s}-{d} [{s}], {d} modes\n", .{
        conn.id.value(),
        conn.typeName(),
        conn.connector_type_id,
        conn.connection.label(),
        conn.modes.len,
    });

    if (conn.preferredMode()) |preferred| {
        std.debug.print("    preferred: {s} {d}x{d} @ {d:.2} Hz\n", .{
            preferred.name(),
            preferred.width(),
            preferred.height(),
            preferred.refreshHz(),
        });
    }

    for (conn.modes, 0..) |mode, i| {
        if (i >= 6) {
            std.debug.print("    ... ({d} more modes)\n", .{conn.modes.len - i});
            break;
        }
        std.debug.print("    {s} {d}x{d} @ {d:.2} Hz\n", .{
            mode.name(),
            mode.width(),
            mode.height(),
            mode.refreshHz(),
        });
    }
}

fn printCrtc(dev: *drm.Device, id: drm.CrtcId, allocator: std.mem.Allocator) !void {
    var crtc = try drm.Crtc.get(dev, id, allocator);
    defer crtc.deinit(allocator);

    if (crtc.mode) |mode| {
        std.debug.print("  crtc {d}: {s} {d}x{d} @ {d:.2} Hz, fb={d}, active={}, gamma={d}\n", .{
            crtc.id.value(),
            mode.name(),
            mode.width(),
            mode.height(),
            mode.refreshHz(),
            if (crtc.fb_id) |fb| fb.value() else 0,
            crtc.active(),
            crtc.gamma_size,
        });
    } else {
        std.debug.print("  crtc {d}: disabled, fb={d}, gamma={d}\n", .{
            crtc.id.value(),
            if (crtc.fb_id) |fb| fb.value() else 0,
            crtc.gamma_size,
        });
    }
}

fn printPlane(dev: *drm.Device, id: drm.PlaneId, allocator: std.mem.Allocator) !void {
    var plane = try drm.Plane.get(dev, id, allocator);
    defer plane.deinit(allocator);

    const in_formats = plane.getInFormats(dev, allocator) catch null;
    defer if (in_formats) |formats| allocator.free(formats);

    const plane_type = plane.planeType();
    std.debug.print("  plane {d}: {s}, crtc={d}, fb={d}, {d} formats, {d} format/modifier pairs\n", .{
        plane.id.value(),
        if (plane_type) |t| t.label() else "unknown",
        if (plane.crtc_id) |crtc_id| crtc_id.value() else 0,
        if (plane.fb_id) |fb_id| fb_id.value() else 0,
        plane.formats.len,
        if (in_formats) |formats| formats.len else 0,
    });
}

fn cap(dev: *drm.Device, capability: drm.Capability) u64 {
    return dev.getCap(capability) catch 0;
}
