//! DRM event parsing (page flips, vblanks, CRTC sequences).

const std = @import("std");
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

/// Parse exactly one event from a buffer. The buffer may contain additional
/// events after the first; only the first is consumed. This is useful for
/// callers that read from their own event buffer.
pub fn parseEvent(bytes: []const u8) !Event {
    if (bytes.len < @sizeOf(uapi.struct_drm_event)) return error.InvalidEvent;

    const header: *const uapi.struct_drm_event = @ptrCast(@alignCast(bytes.ptr));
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
    if (bytes.len < @sizeOf(uapi.struct_drm_event_vblank)) return error.InvalidEvent;
    const ev: *const uapi.struct_drm_event_vblank = @ptrCast(@alignCast(bytes.ptr));
    return .{ .vblank = .{
        .user_data = ev.user_data,
        .tv_sec = ev.tv_sec,
        .tv_usec = ev.tv_usec,
        .sequence = ev.sequence,
        .crtc_id = handles.CrtcId.from(ev.crtc_id),
    } };
}

fn parsePageFlip(bytes: []const u8) !Event {
    if (bytes.len < @sizeOf(uapi.struct_drm_event_vblank)) return error.InvalidEvent;
    const ev: *const uapi.struct_drm_event_vblank = @ptrCast(@alignCast(bytes.ptr));
    return .{ .page_flip = .{
        .user_data = ev.user_data,
        .tv_sec = ev.tv_sec,
        .tv_usec = ev.tv_usec,
        .sequence = ev.sequence,
        .crtc_id = handles.CrtcId.from(ev.crtc_id),
    } };
}

fn parseCrtcSequence(bytes: []const u8) !Event {
    if (bytes.len < @sizeOf(uapi.struct_drm_event_crtc_sequence)) return error.InvalidEvent;
    const ev: *const uapi.struct_drm_event_crtc_sequence = @ptrCast(@alignCast(bytes.ptr));
    return .{ .crtc_sequence = .{
        .user_data = ev.user_data,
        .time_ns = ev.time_ns,
        .sequence = ev.sequence,
    } };
}

/// Consume one event that is already buffered in `Device.event_buffer`.
/// Returns `null` without touching the fd when no buffered event is available.
fn popBufferedEvent(device: *Device) !?Event {
    if (device.event_start == device.event_end) return null;

    const available = device.event_buffer[device.event_start..device.event_end];
    if (available.len < @sizeOf(uapi.struct_drm_event)) return error.InvalidEvent;

    const header: *const uapi.struct_drm_event = @ptrCast(@alignCast(available.ptr));
    if (header.length < @sizeOf(uapi.struct_drm_event) or header.length > available.len) {
        return error.InvalidEvent;
    }

    const event = try parseEvent(available[0..header.length]);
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
/// The kernel may return several complete events from one `read(2)`. Those
/// extra events are kept in `Device.event_buffer` and returned by subsequent
/// calls instead of being dropped.
pub fn readEvent(device: *Device) !Event {
    while (true) {
        if (try popBufferedEvent(device)) |event| return event;

        const len = try posix.read(device.fd, &device.event_buffer);
        if (len == 0) return error.InvalidEvent;
        device.event_start = 0;
        device.event_end = len;
    }
}

/// Wait up to `timeout_ms` for an event and read it. Returns `null` on
/// timeout. A negative timeout blocks indefinitely.
pub fn waitEvent(device: *Device, timeout_ms: i32) !?Event {
    if (device.event_start != device.event_end) return try readEvent(device);

    var fds = [_]posix.pollfd{.{
        .fd = device.fd,
        .events = @intCast(posix.POLL.IN),
        .revents = 0,
    }};

    const ready = try posix.poll(&fds, timeout_ms);
    if (ready == 0) return null;

    if ((fds[0].revents & @as(i16, @intCast(posix.POLL.ERR | posix.POLL.HUP | posix.POLL.NVAL))) != 0) {
        return error.DeviceError;
    }

    return try readEvent(device);
}

/// A small event iterator. It is a thin wrapper around the device's buffered
/// event queue and is convenient in a compositor event loop.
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

    /// Wait for an event, returning `null` on timeout.
    pub fn wait(self: *Reader, timeout_ms: i32) !?Event {
        return waitEvent(self.device, timeout_ms);
    }

    /// Return one ready event without blocking. Checks the buffered queue and
    /// then polls the fd with timeout zero. Returns `null` when nothing is
    /// ready. This is useful after an external poll has marked the fd ready.
    pub fn nextReady(self: *Reader) !?Event {
        return waitEvent(self.device, 0);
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
