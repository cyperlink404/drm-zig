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

test "parse event from an unaligned buffer" {
    var raw = std.mem.zeroes(drm.uapi.struct_drm_event_vblank);
    raw.base.type = drm.event.EVENT_FLIP_COMPLETE;
    raw.base.length = @sizeOf(drm.uapi.struct_drm_event_vblank);
    raw.user_data = 0xfeed_face;
    raw.sequence = 77;
    raw.crtc_id = 9;

    // Force a known misalignment: the array base is 8-aligned, so byte 1 can
    // never satisfy an 8-byte struct alignment.
    var storage: [@sizeOf(drm.uapi.struct_drm_event_vblank) + 8]u8 align(8) = undefined;
    const bytes = storage[1..][0..@sizeOf(drm.uapi.struct_drm_event_vblank)];
    @memcpy(bytes, std.mem.asBytes(&raw));
    try std.testing.expect(
        @intFromPtr(bytes.ptr) % @alignOf(drm.uapi.struct_drm_event_vblank) != 0,
    );

    const event = try drm.event.parseEvent(bytes);
    switch (event) {
        .page_flip => |flip| {
            try std.testing.expectEqual(@as(u64, 0xfeed_face), flip.user_data);
            try std.testing.expectEqual(@as(u32, 77), flip.sequence);
            try std.testing.expectEqual(@as(u32, 9), flip.crtc_id.value());
        },
        else => return error.UnexpectedEvent,
    }
}

test "parse crtc sequence from an unaligned buffer" {
    var raw = std.mem.zeroes(drm.uapi.struct_drm_event_crtc_sequence);
    raw.base.type = drm.event.EVENT_CRTC_SEQUENCE;
    raw.base.length = @sizeOf(drm.uapi.struct_drm_event_crtc_sequence);
    raw.user_data = 0xabc;
    raw.time_ns = -1234;
    raw.sequence = 88;

    var storage: [@sizeOf(drm.uapi.struct_drm_event_crtc_sequence) + 8]u8 align(8) = undefined;
    const bytes = storage[1..][0..@sizeOf(drm.uapi.struct_drm_event_crtc_sequence)];
    @memcpy(bytes, std.mem.asBytes(&raw));
    try std.testing.expect(
        @intFromPtr(bytes.ptr) % @alignOf(drm.uapi.struct_drm_event_crtc_sequence) != 0,
    );

    const event = try drm.event.parseEvent(bytes);
    switch (event) {
        .crtc_sequence => |seq| {
            try std.testing.expectEqual(@as(u64, 0xabc), seq.user_data);
            try std.testing.expectEqual(@as(i64, -1234), seq.time_ns);
            try std.testing.expectEqual(@as(u64, 88), seq.sequence);
        },
        else => return error.UnexpectedEvent,
    }
}

test "reject an incomplete event header" {
    var bytes = [_]u8{ 0, 0, 0 };
    try std.testing.expectError(
        error.InvalidEvent,
        drm.event.parseEvent(&bytes),
    );
}

test "reject an event with a length before the header" {
    var raw = std.mem.zeroes(drm.uapi.struct_drm_event);
    raw.type = drm.event.EVENT_VBLANK;
    raw.length = 4;
    try std.testing.expectError(
        error.InvalidEvent,
        drm.event.parseEvent(std.mem.asBytes(&raw)),
    );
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

test "pop discards a malformed buffered event instead of getting stuck" {
    var raw = std.mem.zeroes(drm.uapi.struct_drm_event);
    raw.type = drm.event.EVENT_VBLANK;
    raw.length = @sizeOf(drm.uapi.struct_drm_event); // too short for the payload

    var dev = drm.Device{ .fd = -1 };
    @memcpy(dev.event_buffer[0..@sizeOf(drm.uapi.struct_drm_event)], std.mem.asBytes(&raw));
    dev.event_end = @sizeOf(drm.uapi.struct_drm_event);

    var reader = drm.EventReader.init(&dev);
    try std.testing.expectError(error.InvalidEvent, reader.pop());
    try std.testing.expect((try reader.pop()) == null);
}

test "deadline helpers handle timeout boundaries" {
    const event = drm.event;

    try std.testing.expect(event.deadlineFromTimeout(123, -1) == null);
    try std.testing.expect(event.deadlineFromTimeout(123, 0) == null);
    try std.testing.expectEqual(
        @as(?u64, 1_000_123),
        event.deadlineFromTimeout(123, 1),
    );
    try std.testing.expectEqual(
        @as(?u64, std.math.maxInt(u64)),
        event.deadlineFromTimeout(std.math.maxInt(u64) - 1, 1),
    );
    try std.testing.expectEqual(
        @as(?u64, @as(u64, std.math.maxInt(i32)) * 1_000_000),
        event.deadlineFromTimeout(0, std.math.maxInt(i32)),
    );

    try std.testing.expect(event.pollTimeoutFromDeadline(100, 100) == null);
    try std.testing.expect(event.pollTimeoutFromDeadline(101, 100) == null);
    try std.testing.expectEqual(
        @as(?i32, 1),
        event.pollTimeoutFromDeadline(0, 1),
    );
    try std.testing.expectEqual(
        @as(?i32, 1),
        event.pollTimeoutFromDeadline(0, 999_999),
    );
    try std.testing.expectEqual(
        @as(?i32, 1),
        event.pollTimeoutFromDeadline(0, 1_000_000),
    );
    try std.testing.expectEqual(
        @as(?i32, 2),
        event.pollTimeoutFromDeadline(0, 1_000_001),
    );
    try std.testing.expectEqual(
        @as(?i32, 3),
        event.pollTimeoutFromDeadline(0, 2_500_000),
    );
    try std.testing.expectEqual(
        @as(?i32, std.math.maxInt(i32)),
        event.pollTimeoutFromDeadline(0, std.math.maxInt(u64)),
    );
}

test "event reader reports a closed device" {
    var dev = drm.Device{};
    try std.testing.expectError(error.DeviceClosed, drm.event.readEvent(&dev));
    try std.testing.expectError(error.DeviceClosed, drm.event.waitEvent(&dev, 0));

    var reader = drm.EventReader.init(&dev);
    try std.testing.expectError(error.DeviceClosed, reader.next());
    try std.testing.expectError(error.DeviceClosed, reader.wait(0));
    try std.testing.expectError(error.DeviceClosed, reader.nextReady());
    try std.testing.expect((try reader.pop()) == null);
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

test "non-blocking reader reports an empty queue" {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.os.linux.pipe(&fds) != 0) return error.PipeFailed;
    defer _ = std.os.linux.close(fds[0]);
    defer _ = std.os.linux.close(fds[1]);

    const flags = std.os.linux.fcntl(fds[0], std.os.linux.F.GETFL, 0);
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(flags));
    const nonblock: usize = @as(u32, @bitCast(std.posix.O{ .NONBLOCK = true }));
    const set_result = std.os.linux.fcntl(
        fds[0],
        std.os.linux.F.SETFL,
        flags | nonblock,
    );
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(set_result));

    var dev = drm.Device{ .fd = fds[0] };
    var reader = drm.EventReader.init(&dev);

    try std.testing.expectError(error.WouldBlock, drm.event.readEvent(&dev));
    try std.testing.expect((try reader.next()) == null);
    try std.testing.expect((try reader.nextReady()) == null);
    try std.testing.expect((try reader.wait(0)) == null);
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
