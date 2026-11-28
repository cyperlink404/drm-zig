const std = @import("std");
const drm = @import("drm");

test "parse page flip event" {
    var raw = std.mem.zeroes(drm.uapi.struct_drm_event_vblank);
    raw.base.type = drm.event.EVENT_FLIP_COMPLETE;
    raw.base.length = @sizeOf(drm.uapi.struct_drm_event_vblank);
    raw.user_data = 0x1234;
    raw.tv_sec = 10;
    raw.tv_usec = 20;
    raw.sequence = 30;
    raw.crtc_id = 40;

    const event = try drm.event.parseEvent(std.mem.asBytes(&raw));
    switch (event) {
        .page_flip => |flip| {
            try std.testing.expectEqual(@as(u64, 0x1234), flip.user_data);
            try std.testing.expectEqual(@as(u32, 10), flip.tv_sec);
            try std.testing.expectEqual(@as(u32, 20), flip.tv_usec);
            try std.testing.expectEqual(@as(u32, 30), flip.sequence);
            try std.testing.expectEqual(@as(u32, 40), flip.crtc_id.value());
        },
        else => return error.UnexpectedEvent,
    }
}

test "parse unknown event" {
    var raw = std.mem.zeroes(drm.uapi.struct_drm_event);
    raw.type = 0xdead_beef;
    raw.length = @sizeOf(drm.uapi.struct_drm_event);

    const event = try drm.event.parseEvent(std.mem.asBytes(&raw));
    switch (event) {
        .unknown => |unknown| {
            try std.testing.expectEqual(@as(u32, 0xdead_beef), unknown.event_type);
            try std.testing.expectEqual(
                @as(u32, @sizeOf(drm.uapi.struct_drm_event)),
                unknown.length,
            );
        },
        else => return error.UnexpectedEvent,
    }
}

test "reject truncated event" {
    var raw = std.mem.zeroes(drm.uapi.struct_drm_event);
    raw.type = drm.event.EVENT_VBLANK;
    raw.length = @sizeOf(drm.uapi.struct_drm_event_vblank);

    try std.testing.expectError(
        error.InvalidEvent,
        drm.event.parseEvent(std.mem.asBytes(&raw)),
    );
}

test "buffered read returns multiple events" {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.os.linux.pipe(&fds) != 0) return error.PipeFailed;
    defer _ = std.os.linux.close(fds[0]);
    defer _ = std.os.linux.close(fds[1]);

    var events: [2]drm.uapi.struct_drm_event_vblank = undefined;
    events[0] = std.mem.zeroes(drm.uapi.struct_drm_event_vblank);
    events[0].base.type = drm.event.EVENT_FLIP_COMPLETE;
    events[0].base.length = @sizeOf(drm.uapi.struct_drm_event_vblank);
    events[0].sequence = 11;

    events[1] = std.mem.zeroes(drm.uapi.struct_drm_event_vblank);
    events[1].base.type = drm.event.EVENT_VBLANK;
    events[1].base.length = @sizeOf(drm.uapi.struct_drm_event_vblank);
    events[1].sequence = 22;

    const written = std.os.linux.write(
        fds[1],
        @ptrCast(&events),
        @sizeOf(@TypeOf(events)),
    );
    try std.testing.expectEqual(@as(usize, @sizeOf(@TypeOf(events))), written);

    var dev = drm.Device{ .fd = fds[0] };

    switch (try drm.event.readEvent(&dev)) {
        .page_flip => |flip| try std.testing.expectEqual(@as(u32, 11), flip.sequence),
        else => return error.UnexpectedEvent,
    }
    switch (try drm.event.readEvent(&dev)) {
        .vblank => |vblank| try std.testing.expectEqual(@as(u32, 22), vblank.sequence),
        else => return error.UnexpectedEvent,
    }
}

test "event reader drain returns one event and then null" {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.os.linux.pipe(&fds) != 0) return error.PipeFailed;
    defer _ = std.os.linux.close(fds[0]);
    defer _ = std.os.linux.close(fds[1]);

    var raw = std.mem.zeroes(drm.uapi.struct_drm_event_vblank);
    raw.base.type = drm.event.EVENT_FLIP_COMPLETE;
    raw.base.length = @sizeOf(drm.uapi.struct_drm_event_vblank);
    raw.sequence = 33;

    const written = std.os.linux.write(fds[1], @ptrCast(&raw), @sizeOf(@TypeOf(raw)));
    try std.testing.expectEqual(@as(usize, @sizeOf(@TypeOf(raw))), written);

    var dev = drm.Device{ .fd = fds[0] };
    var reader = drm.EventReader.init(&dev);

    const event = (try reader.drain()) orelse return error.MissingEvent;
    switch (event) {
        .page_flip => |flip| try std.testing.expectEqual(@as(u32, 33), flip.sequence),
        else => return error.UnexpectedEvent,
    }

    try std.testing.expect((try reader.drain()) == null);
}

test "event reader pop only consumes buffered events" {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.os.linux.pipe(&fds) != 0) return error.PipeFailed;
    defer _ = std.os.linux.close(fds[0]);
    defer _ = std.os.linux.close(fds[1]);

    var events: [2]drm.uapi.struct_drm_event_vblank = undefined;
    events[0] = std.mem.zeroes(drm.uapi.struct_drm_event_vblank);
    events[0].base.type = drm.event.EVENT_FLIP_COMPLETE;
    events[0].base.length = @sizeOf(drm.uapi.struct_drm_event_vblank);
    events[0].sequence = 44;

    events[1] = std.mem.zeroes(drm.uapi.struct_drm_event_vblank);
    events[1].base.type = drm.event.EVENT_VBLANK;
    events[1].base.length = @sizeOf(drm.uapi.struct_drm_event_vblank);
    events[1].sequence = 55;

    const written = std.os.linux.write(
        fds[1],
        @ptrCast(&events),
        @sizeOf(@TypeOf(events)),
    );
    try std.testing.expectEqual(@as(usize, @sizeOf(@TypeOf(events))), written);

    var dev = drm.Device{ .fd = fds[0] };
    var reader = drm.EventReader.init(&dev);

    // The first read fills the buffer with both events and returns one.
    switch (try drm.event.readEvent(&dev)) {
        .page_flip => |flip| try std.testing.expectEqual(@as(u32, 44), flip.sequence),
        else => return error.UnexpectedEvent,
    }

    // pop consumes the second buffered event without polling the fd.
    switch ((try reader.pop()) orelse return error.MissingEvent) {
        .vblank => |vblank| try std.testing.expectEqual(@as(u32, 55), vblank.sequence),
        else => return error.UnexpectedEvent,
    }
    try std.testing.expect((try reader.pop()) == null);

    // New fd data is only read by readEvent/nextReady, not by pop.
    var event = std.mem.zeroes(drm.uapi.struct_drm_event_vblank);
    event.base.type = drm.event.EVENT_FLIP_COMPLETE;
    event.base.length = @sizeOf(drm.uapi.struct_drm_event_vblank);
    event.sequence = 66;
    const written_again = std.os.linux.write(fds[1], @ptrCast(&event), @sizeOf(@TypeOf(event)));
    try std.testing.expectEqual(@as(usize, @sizeOf(@TypeOf(event))), written_again);

    try std.testing.expect((try reader.pop()) == null);
    const ready = (try reader.nextReady()) orelse return error.MissingEvent;
    switch (ready) {
        .page_flip => |flip| try std.testing.expectEqual(@as(u32, 66), flip.sequence),
        else => return error.UnexpectedEvent,
    }
}
