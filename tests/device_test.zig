const std = @import("std");
const drm = @import("drm");

test "prime flags use the platform open flags" {
    try std.testing.expect(drm.PrimeFlag.cloexec() != 0);
    try std.testing.expect(drm.PrimeFlag.readWrite() != 0);
    try std.testing.expectEqual(
        @as(u32, 0),
        drm.PrimeFlag.cloexec() & drm.PrimeFlag.readWrite(),
    );
}

test "open options default to atomic and universal planes" {
    const defaults: drm.OpenOptions = .{};
    try std.testing.expect(defaults.require_atomic);
    try std.testing.expect(defaults.universal_planes);

    const legacy: drm.OpenOptions = .{
        .require_atomic = false,
        .universal_planes = false,
    };
    try std.testing.expect(!legacy.require_atomic);
    try std.testing.expect(!legacy.universal_planes);

    try std.testing.expect(drm.OpenOptions == drm.Device.OpenOptions);
}

test "ioctl records the raw errno" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, dev.last_errno);
    try std.testing.expectError(error.IoctlFailed, dev.getVersion());
    try std.testing.expectEqual(std.os.linux.E.BADF, dev.last_errno);
}

test "ioctl wrappers compile and report invalid fds" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(error.IoctlFailed, dev.getVersion());
    try std.testing.expectError(error.IoctlFailed, dev.getCap(.dumb_buffer));
    try std.testing.expectError(error.IoctlFailed, dev.setClientCap(.atomic, true));
    try std.testing.expectError(error.IoctlFailed, dev.getFramebuffer(drm.FramebufferId.from(1)));
    try std.testing.expectError(error.IoctlFailed, dev.primeFdToHandle(-1, 0));
    try std.testing.expectError(error.IoctlFailed, dev.primeHandleToFd(1, 0));
    try std.testing.expectError(error.IoctlFailed, dev.closeGemHandle(1));
    try std.testing.expectError(error.IoctlFailed, dev.createPropertyBlob(""));
    try std.testing.expectError(error.IoctlFailed, dev.destroyPropertyBlob(drm.BlobId.from(1)));
    try std.testing.expectError(error.IoctlFailed, dev.addFramebuffer(1, 1, 0, 1, 4, 0, null));
    try std.testing.expectError(error.IoctlFailed, dev.removeFramebuffer(drm.FramebufferId.from(1)));
    try std.testing.expectError(error.IoctlFailed, dev.dirtyFramebuffer(drm.FramebufferId.from(1), &.{}));
    try std.testing.expectError(error.IoctlFailed, dev.setMaster());
    try std.testing.expectError(error.IoctlFailed, dev.dropMaster());
    try std.testing.expectError(
        error.IoctlFailed,
        dev.getPropertyBlob(drm.BlobId.from(1), std.testing.allocator),
    );
    try std.testing.expectError(error.IoctlFailed, dev.getBusId(std.testing.allocator));
    try std.testing.expectError(error.IoctlFailed, dev.getMagic());
    try std.testing.expectError(error.IoctlFailed, dev.authMagic(0));
    try std.testing.expectError(error.IoctlFailed, dev.isMaster());
    try std.testing.expectError(error.IoctlFailed, dev.getClient(0));
    try std.testing.expectError(error.IoctlFailed, dev.authenticated());
    try std.testing.expectError(error.IoctlFailed, dev.flink(1));
    try std.testing.expectError(error.IoctlFailed, dev.openGem(1));
    try std.testing.expectError(error.ReadLinkFailed, dev.getDeviceInfo(std.testing.allocator));
    try std.testing.expectError(error.IoctlFailed, dev.setCursor(drm.CrtcId.from(1), 1, 32, 32));
    try std.testing.expectError(error.IoctlFailed, dev.setCursor2(drm.CrtcId.from(1), 1, 32, 32, 0, 0));
    try std.testing.expectError(error.IoctlFailed, dev.moveCursor(drm.CrtcId.from(1), 0, 0));
    try std.testing.expectError(error.IoctlFailed, dev.addFramebufferLegacy(1, 1, 4, 32, 24, 1));
    try std.testing.expectError(error.IoctlFailed, dev.getFramebufferLegacy(drm.FramebufferId.from(1)));
    try std.testing.expectError(error.IoctlFailed, dev.closeFramebuffer(drm.FramebufferId.from(1)));
}
