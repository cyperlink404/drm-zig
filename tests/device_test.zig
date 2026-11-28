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

test "default device handle is closed" {
    var dev = drm.Device{};
    try std.testing.expect(!dev.isOpen());
    dev.close(); // no-op
}

test "device close is idempotent" {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.os.linux.pipe(&fds) != 0) return error.PipeFailed;
    defer _ = std.os.linux.close(fds[1]);

    var dev = drm.Device{ .fd = fds[0] };
    try std.testing.expect(dev.isOpen());
    dev.close();
    try std.testing.expect(!dev.isOpen());
    dev.close();
}

test "takeFd transfers ownership" {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.os.linux.pipe(&fds) != 0) return error.PipeFailed;
    defer _ = std.os.linux.close(fds[1]);

    var dev = drm.Device{ .fd = fds[0] };
    const fd = try dev.takeFd();
    try std.testing.expectEqual(fds[0], fd);
    try std.testing.expect(!dev.isOpen());
    try std.testing.expectError(error.DeviceClosed, dev.takeFd());
    dev.close();

    // The transferred fd is still open after the Device was closed.
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(
        std.os.linux.fcntl(fd, std.os.linux.F.GETFD, 0),
    ));
    _ = std.os.linux.close(fd);
}

test "move transfers the handle and closes the source" {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.os.linux.pipe(&fds) != 0) return error.PipeFailed;
    defer _ = std.os.linux.close(fds[1]);

    var dev = drm.Device{ .fd = fds[0] };
    var moved = dev.move();
    defer moved.close();

    try std.testing.expectEqual(fds[0], moved.fd);
    try std.testing.expect(!dev.isOpen());
    try std.testing.expect(moved.isOpen());
}

test "clone creates an independent fd" {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.os.linux.pipe(&fds) != 0) return error.PipeFailed;
    defer _ = std.os.linux.close(fds[1]);

    var dev = drm.Device{ .fd = fds[0] };
    var copy = try dev.clone();
    defer copy.close();

    try std.testing.expect(copy.fd != dev.fd);
    dev.close();
    try std.testing.expect(copy.isOpen());
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, std.os.linux.errno(
        std.os.linux.fcntl(copy.fd, std.os.linux.F.GETFD, 0),
    ));

    var closed = drm.Device{ .fd = -1 };
    try std.testing.expectError(error.DeviceClosed, closed.clone());
}

test "ioctl on a closed device does not issue a syscall" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, dev.last_errno);
    try std.testing.expectError(error.DeviceClosed, dev.getVersion());
    // DeviceClosed is detected before the ioctl, so last_errno is unchanged.
    try std.testing.expectEqual(std.os.linux.E.SUCCESS, dev.last_errno);
}

test "ioctl on a non-DRM fd records the raw errno" {
    var fds: [2]std.posix.fd_t = undefined;
    if (std.os.linux.pipe(&fds) != 0) return error.PipeFailed;
    defer _ = std.os.linux.close(fds[1]);

    var dev = drm.Device{ .fd = fds[0] };
    defer dev.close();

    try std.testing.expectEqual(std.os.linux.E.SUCCESS, dev.last_errno);
    try std.testing.expectError(error.IoctlFailed, dev.getVersion());
    try std.testing.expectEqual(std.os.linux.E.NOTTY, dev.last_errno);
}

test "ioctl wrappers report a closed device" {
    var dev = drm.Device{ .fd = -1 };
    try std.testing.expectError(error.DeviceClosed, dev.getVersion());
    try std.testing.expectError(error.DeviceClosed, dev.getCap(.dumb_buffer));
    try std.testing.expectError(error.DeviceClosed, dev.setClientCap(.atomic, true));
    try std.testing.expectError(error.DeviceClosed, dev.getFramebuffer(drm.FramebufferId.from(1)));
    try std.testing.expectError(error.DeviceClosed, dev.primeFdToHandle(-1, 0));
    try std.testing.expectError(error.DeviceClosed, dev.primeHandleToFd(1, 0));
    try std.testing.expectError(error.DeviceClosed, dev.closeGemHandle(1));
    try std.testing.expectError(error.DeviceClosed, dev.createPropertyBlob(""));
    try std.testing.expectError(error.DeviceClosed, dev.destroyPropertyBlob(drm.BlobId.from(1)));
    try std.testing.expectError(error.DeviceClosed, dev.addFramebuffer(1, 1, 0, 1, 4, 0, null));
    try std.testing.expectError(error.DeviceClosed, dev.removeFramebuffer(drm.FramebufferId.from(1)));
    try std.testing.expectError(error.DeviceClosed, dev.dirtyFramebuffer(drm.FramebufferId.from(1), &.{}));
    try std.testing.expectError(error.DeviceClosed, dev.setMaster());
    try std.testing.expectError(error.DeviceClosed, dev.dropMaster());
    try std.testing.expectError(
        error.DeviceClosed,
        dev.getPropertyBlob(drm.BlobId.from(1), std.testing.allocator),
    );
    try std.testing.expectError(error.DeviceClosed, dev.getBusId(std.testing.allocator));
    try std.testing.expectError(error.DeviceClosed, dev.getMagic());
    try std.testing.expectError(error.DeviceClosed, dev.authMagic(0));
    try std.testing.expectError(error.DeviceClosed, dev.isMaster());
    try std.testing.expectError(error.DeviceClosed, dev.getClient(0));
    try std.testing.expectError(error.DeviceClosed, dev.authenticated());
    try std.testing.expectError(error.DeviceClosed, dev.flink(1));
    try std.testing.expectError(error.DeviceClosed, dev.openGem(1));
    try std.testing.expectError(error.DeviceClosed, dev.getDeviceInfo(std.testing.allocator));
    try std.testing.expectError(error.DeviceClosed, dev.setCursor(drm.CrtcId.from(1), 1, 32, 32));
    try std.testing.expectError(error.DeviceClosed, dev.setCursor2(drm.CrtcId.from(1), 1, 32, 32, 0, 0));
    try std.testing.expectError(error.DeviceClosed, dev.moveCursor(drm.CrtcId.from(1), 0, 0));
    try std.testing.expectError(error.DeviceClosed, dev.addFramebufferLegacy(1, 1, 4, 32, 24, 1));
    try std.testing.expectError(error.DeviceClosed, dev.getFramebufferLegacy(drm.FramebufferId.from(1)));
    try std.testing.expectError(error.DeviceClosed, dev.closeFramebuffer(drm.FramebufferId.from(1)));
}
