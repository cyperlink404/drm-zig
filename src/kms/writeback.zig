//! Writeback connector helpers.
//!
//! Writeback connectors capture the composed KMS output into a framebuffer
//! instead of driving a physical output. The job is submitted through the
//! connector's atomic properties.

const std = @import("std");
const builtin = @import("builtin");
const atomic = @import("./atomic.zig");
const handles = @import("../handles.zig");

pub const Device = @import("../core/device.zig").Device;
pub const Connector = @import("./connector.zig").Connector;
pub const AtomicRequest = atomic.Request;

const pixel_formats_prop = "WRITEBACK_PIXEL_FORMATS";
const fb_id_prop = "WRITEBACK_FB_ID";
const out_fence_ptr_prop = "WRITEBACK_OUT_FENCE_PTR";

/// Enable writeback connector support on `device`.
pub fn enable(device: *Device) !void {
    try device.setClientCap(.writeback_connectors, true);
}

/// Parse a `WRITEBACK_PIXEL_FORMATS` blob into an owned list of FourCC
/// values. The blob is an array of native-endian `__u32` values.
pub fn parseFormatsBlob(blob: []const u8, allocator: std.mem.Allocator) ![]u32 {
    if (blob.len % @sizeOf(u32) != 0) return error.InvalidFormatsBlob;

    const formats_list = try allocator.alloc(u32, blob.len / @sizeOf(u32));
    errdefer allocator.free(formats_list);

    for (formats_list, 0..) |*format, i| {
        const offset = i * @sizeOf(u32);
        format.* = std.mem.readInt(
            u32,
            blob[offset..][0..@sizeOf(u32)],
            builtin.cpu.arch.endian(),
        );
    }

    return formats_list;
}

/// Read the pixel formats supported by a writeback connector. The caller owns
/// the returned slice. Returns an empty slice when the property is absent.
pub fn formats(
    connector: *const Connector,
    device: *Device,
    allocator: std.mem.Allocator,
) ![]u32 {
    const blob = (try connector.props.getBlob(device, pixel_formats_prop, allocator)) orelse
        return allocator.alloc(u32, 0);
    defer allocator.free(blob);

    return parseFormatsBlob(blob, allocator);
}

/// Prepare a writeback job on `connector`, writing `fb_id` and the output
/// fence pointer. The fence is delivered by the atomic commit.
pub fn setJob(
    request: *AtomicRequest,
    connector: *const Connector,
    fb_id: handles.FramebufferId,
    out_fence: *i32,
) !void {
    const fb_prop = connector.props.get(fb_id_prop) orelse return error.MissingProperty;
    const fence_prop = connector.props.get(out_fence_ptr_prop) orelse return error.MissingProperty;

    try request.set(.{ .connector = connector.id }, fb_prop.id, fb_id.value());
    try request.set(
        .{ .connector = connector.id },
        fence_prop.id,
        atomic.outFencePtr(out_fence),
    );
}
