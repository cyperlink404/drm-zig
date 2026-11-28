//! Test root. Keep test-only code out of `src/`.

test {
    _ = @import("atomic_test.zig");
    _ = @import("connector_test.zig");
    _ = @import("crtc_test.zig");
    _ = @import("device_test.zig");
    _ = @import("dumb_test.zig");
    _ = @import("enumerate_test.zig");
    _ = @import("event_test.zig");
    _ = @import("format_names_test.zig");
    _ = @import("fourcc_test.zig");
    _ = @import("framebuffer_test.zig");
    _ = @import("handles_test.zig");
    _ = @import("kms_helpers_test.zig");
    _ = @import("lease_test.zig");
    _ = @import("legacy_test.zig");
    _ = @import("mode_test.zig");
    _ = @import("node_test.zig");
    _ = @import("plane_test.zig");
    _ = @import("property_test.zig");
    _ = @import("property_value_test.zig");
    _ = @import("syncobj_test.zig");
    _ = @import("uapi_test.zig");
    _ = @import("vblank_test.zig");
    _ = @import("writeback_test.zig");
}
