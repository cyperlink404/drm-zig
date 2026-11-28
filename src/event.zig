//! DRM event parsing (page flips, vblanks, CRTC sequences).

const std = @import("std");
const builtin = @import("builtin");
const posix = std.posix;
const uapi = @import("uapi.zig");
const Device = @import("device.zig").Device;
const handles = @import("handles.zig");

pub const PageFlip = struct {
    user_data: u64,
    tv_sec: u32,
    tv_usec: u32,
    sequence: u32,
    crtc_id: handles.CrtcId,
};

pub const VBlank = struct {
    user_data: u64,
    tv_sec: u32,
    tv_usec: u32,
    sequence: u32,
    crtc_id: handles.CrtcId,
};

pub const CrtcSequence = struct {
    user_data: u64,
    time_ns: i64,
    sequence: u64,
};

pub const Unknown = struct {
    event_type: u32,
    length: u32,
};

pub const Event = union(enum) {
    vblank: VBlank,
    page_flip: PageFlip,
    crtc_sequence: CrtcSequence,
    unknown: Unknown,
};

pub const EVENT_VBLANK: u32 = 0x01;
pub const EVENT_FLIP_COMPLETE: u32 = 0x02;
pub const EVENT_CRTC_SEQUENCE: u32 = 0x03;

/// Read one native-endian scalar from a byte buffer without requiring the
/// buffer to satisfy the scalar's alignment.
fn readField(comptime T: type, bytes: []const u8, offset: usize) !T {
    const size = @sizeOf(T);
    if (offset > bytes.len or size > bytes.len - offset) return error.InvalidEvent;
    return std.mem.readInt(
        T,
        bytes[offset..][0..size],
        builtin.cpu.arch.endian(),
    );
}

fn readEventHeader(bytes: []const u8) !uapi.struct_drm_event {
    if (bytes.len < @sizeOf(uapi.struct_drm_event)) return error.InvalidEvent;
    return .{
        .type = try readField(
            u32,
            bytes,
            @offsetOf(uapi.struct_drm_event, "type"),
        ),
        .length = try readField(
            u32,
            bytes,
            @offsetOf(uapi.struct_drm_event, "length"),
        ),
    };
}

/// Parse exactly one event from a buffer. The buffer may contain additional
/// events after the first; only the first is consumed. This is useful for
/// callers that read from their own event buffer.
///
/// The input does not need any particular pointer alignment: fields are read
/// from the byte slice rather than by casting it to a UAPI struct pointer.
pub fn parseEvent(bytes: []const u8) !Event {
    const header = try readEventHeader(bytes);
    if (header.length < @sizeOf(uapi.struct_drm_event) or header.length > bytes.len) {
        return error.InvalidEvent;
    }

    const event_bytes = bytes[0..header.length];
    return switch (header.type) {
        EVENT_VBLANK => parseVBlank(event_bytes),
        EVENT_FLIP_COMPLETE => parsePageFlip(event_bytes),
        EVENT_CRTC_SEQUENCE => parseCrtcSequence(event_bytes),
        else => .{ .unknown = .{
            .event_type = header.type,
            .length = header.length,
        } },
    };
}

fn parseVBlank(bytes: []const u8) !Event {
    const EventStruct = uapi.struct_drm_event_vblank;
    if (bytes.len < @sizeOf(EventStruct)) return error.InvalidEvent;
    return .{ .vblank = .{
        .user_data = try readField(u64, bytes, @offsetOf(EventStruct, "user_data")),
        .tv_sec = try readField(u32, bytes, @offsetOf(EventStruct, "tv_sec")),
        .tv_usec = try readField(u32, bytes, @offsetOf(EventStruct, "tv_usec")),
        .sequence = try readField(u32, bytes, @offsetOf(EventStruct, "sequence")),
        .crtc_id = handles.CrtcId.from(
            try readField(u32, bytes, @offsetOf(EventStruct, "crtc_id")),
        ),
    } };
}

fn parsePageFlip(bytes: []const u8) !Event {
    const EventStruct = uapi.struct_drm_event_vblank;
    if (bytes.len < @sizeOf(EventStruct)) return error.InvalidEvent;
    return .{ .page_flip = .{
        .user_data = try readField(u64, bytes, @offsetOf(EventStruct, "user_data")),
        .tv_sec = try readField(u32, bytes, @offsetOf(EventStruct, "tv_sec")),
        .tv_usec = try readField(u32, bytes, @offsetOf(EventStruct, "tv_usec")),
        .sequence = try readField(u32, bytes, @offsetOf(EventStruct, "sequence")),
        .crtc_id = handles.CrtcId.from(
            try readField(u32, bytes, @offsetOf(EventStruct, "crtc_id")),
        ),
    } };
}

fn parseCrtcSequence(bytes: []const u8) !Event {
    const EventStruct = uapi.struct_drm_event_crtc_sequence;
    if (bytes.len < @sizeOf(EventStruct)) return error.InvalidEvent;
    return .{ .crtc_sequence = .{
        .user_data = try readField(u64, bytes, @offsetOf(EventStruct, "user_data")),
        .time_ns = try readField(i64, bytes, @offsetOf(EventStruct, "time_ns")),
        .sequence = try readField(u64, bytes, @offsetOf(EventStruct, "sequence")),
    } };
}

/// Consume one event that is already buffered in `Device.event_buffer`.
/// Returns `null` without touching the fd when no buffered event is available.
fn popBufferedEvent(device: *Device) !?Event {
    if (device.event_start == device.event_end) return null;

    const available = device.event_buffer[device.event_start..device.event_end];
    const header = readEventHeader(available) catch |err| {
        // A malformed event cannot be skipped reliably. Drop the buffered
        // bytes so the reader cannot get permanently stuck on them.
        device.event_start = 0;
        device.event_end = 0;
        return err;
    };
    if (header.length < @sizeOf(uapi.struct_drm_event) or header.length > available.len) {
        device.event_start = 0;
        device.event_end = 0;
        return error.InvalidEvent;
    }

    const event = parseEvent(available[0..header.length]) catch |err| {
        // A known event type with a truncated payload is malformed too; drop
        // the buffered batch rather than returning the same error forever.
        device.event_start = 0;
        device.event_end = 0;
        return err;
    };
    device.event_start += header.length;
    if (device.event_start == device.event_end) {
        device.event_start = 0;
        device.event_end = 0;
    }
    return event;
}

/// Read one event from the device's event queue. Blocks until an event is
/// available unless the fd is in non-blocking mode, in which case
/// `error.WouldBlock` is returned when the queue is empty.
///
/// `EINTR` from `read(2)` is retried internally; an interrupted syscall is
/// never surfaced as an error. A closed device returns `error.DeviceClosed`.
/// The kernel may return several complete events from one `read(2)`. Those
/// extra events are kept in `Device.event_buffer` and returned by subsequent
/// calls instead of being dropped.
pub fn readEvent(device: *Device) !Event {
    if (device.fd < 0) return error.DeviceClosed;

    while (true) {
        if (try popBufferedEvent(device)) |event| return event;

        // std.posix.read retries EINTR and maps EAGAIN to WouldBlock.
        const len = try posix.read(device.fd, &device.event_buffer);
        if (len == 0) return error.InvalidEvent;
        device.event_start = 0;
        device.event_end = len;
    }
}

/// Wait up to `timeout_ms` for an event and read it. Returns `null` on
/// timeout. A negative timeout blocks indefinitely.
///
/// `poll(2)` and the subsequent `read(2)` retry `EINTR` internally, so an
/// interrupted wait continues with the same timeout semantics rather than
/// returning `error.Interrupted`. A closed device returns
/// `error.DeviceClosed`.
pub fn waitEvent(device: *Device, timeout_ms: i32) !?Event {
    if (device.fd < 0) return error.DeviceClosed;
    if (device.event_start != device.event_end) return try readEvent(device);

    var fds = [_]posix.pollfd{.{
        .fd = device.fd,
        .events = @intCast(posix.POLL.IN),
        .revents = 0,
    }};

    // std.posix.poll retries EINTR internally.
    const ready = try posix.poll(&fds, timeout_ms);
    if (ready == 0) return null;

    if ((fds[0].revents & @as(i16, @intCast(posix.POLL.ERR | posix.POLL.HUP | posix.POLL.NVAL))) != 0) {
        return error.DeviceError;
    }

    return try readEvent(device);
}

/// A small event iterator. It is a thin wrapper around the device's buffered
/// event queue and is convenient in a compositor event loop.
///
/// The reader borrows the `Device`; keep the device alive and at the same
/// address, and drain buffered events before closing it.
///
/// Methods that enter the kernel (`next`, `wait`, `nextReady`) inherit the
/// `EINTR` policy of `readEvent`/`waitEvent`: interrupted syscalls are
/// retried internally and are not returned to the caller. `pop` only consults
/// the userspace buffer and never touches the fd.
pub const Reader = struct {
    device: *Device,

    pub fn init(device: *Device) Reader {
        return .{ .device = device };
    }

    /// Return the next buffered event, or read from the fd. Blocks unless the
    /// fd is non-blocking, in which case it returns `null` when empty.
    pub fn next(self: *Reader) !?Event {
        if (self.device.event_start == self.device.event_end) {
            return readEvent(self.device) catch |err| switch (err) {
                error.WouldBlock => null,
                else => return err,
            };
        }
        return try readEvent(self.device);
    }

    /// Wait for an event, returning `null` on timeout (or when a non-blocking
    /// fd is drained between the poll and the read).
    pub fn wait(self: *Reader, timeout_ms: i32) !?Event {
        return waitEvent(self.device, timeout_ms) catch |err| switch (err) {
            error.WouldBlock => null,
            else => return err,
        };
    }

    /// Return one ready event without blocking. Checks the buffered queue and
    /// then polls the fd with timeout zero. Returns `null` when nothing is
    /// ready. This is useful after an external poll has marked the fd ready.
    pub fn nextReady(self: *Reader) !?Event {
        return waitEvent(self.device, 0) catch |err| switch (err) {
            // The fd can become non-blocking or be drained by another reader
            // between poll and read; treat that as "nothing ready".
            error.WouldBlock => null,
            else => return err,
        };
    }

    /// Compatibility alias for `nextReady`.
    pub fn drain(self: *Reader) !?Event {
        return self.nextReady();
    }

    /// Consume one event that was already read into `Device.event_buffer`.
    /// Unlike `nextReady`, this never polls or reads the fd, so it is suitable
    /// for draining a batch after the compositor has polled the device itself.
    pub fn pop(self: *Reader) !?Event {
        return popBufferedEvent(self.device);
    }
};
