//! A small, dependency-free DRM/KMS implementation for Wayland compositors.
//!
//! The public API is organized around a `Device` plus the KMS objects that a
//! compositor needs: `Resources`, `Connector`, `Encoder`, `Crtc`, `Plane`,
//! atomic requests, dumb buffers and page-flip events.
//!
//! This library speaks the Linux DRM UAPI directly; it does not link to
//! libdrm. See `uapi.zig` for the translated kernel types.
//!
//! Scope: low-level DRM/KMS binding only. Output state machines, compositors,
//! GBM/EGL interop and session management belong in higher layers.

/// Semantic version of this package. Keep in sync with `build.zig.zon`.
pub const version = "0.2.0";

pub const handles = @import("./handles.zig");
pub const ConnectorId = handles.ConnectorId;
pub const EncoderId = handles.EncoderId;
pub const CrtcId = handles.CrtcId;
pub const PlaneId = handles.PlaneId;
pub const FramebufferId = handles.FramebufferId;
pub const PropertyId = handles.PropertyId;
pub const BlobId = handles.BlobId;
pub const LesseeId = handles.LesseeId;
pub const ObjectId = handles.ObjectId;

pub const device = @import("./core/device.zig");
pub const Device = device.Device;
pub const Error = device.Error;
pub const Version = device.Version;
pub const Capability = device.Capability;
pub const ClientCapability = device.ClientCapability;
pub const PrimeFlag = device.PrimeFlag;
pub const OpenOptions = device.OpenOptions;
pub const FramebufferInfo = device.Device.FramebufferInfo;

pub const resources = @import("./kms/resources.zig");
pub const Resources = resources.Resources;
pub const CrtcListFilter = resources.CrtcListFilter;
pub const planeIds = resources.planeIds;

pub const connector = @import("./kms/connector.zig");
pub const Connector = connector.Connector;

pub const encoder = @import("./kms/encoder.zig");
pub const Encoder = encoder.Encoder;

pub const crtc = @import("./kms/crtc.zig");
pub const Crtc = crtc.Crtc;
pub const Gamma = crtc.Gamma;

pub const plane = @import("./kms/plane.zig");
pub const Plane = plane.Plane;
pub const FormatModifier = plane.FormatModifier;
pub const parseInFormats = plane.parseInFormats;

pub const mode = @import("./kms/mode.zig");
pub const Mode = mode.Mode;

pub const property = @import("./kms/property.zig");
pub const Property = property.Property;
pub const PropertySet = property.PropertySet;
pub const PropertyFlags = property.Flags;

pub const atomic = @import("./kms/atomic.zig");
pub const AtomicRequest = atomic.Request;
pub const AtomicFlags = atomic.Flags;

pub const legacy = @import("./kms/legacy.zig");
pub const LegacyPageFlipFlags = legacy.PageFlipFlags;
pub const LegacyPageFlipTarget = legacy.PageFlipTarget;

pub const dumb = @import("./memory/dumb.zig");
pub const DumbBuffer = dumb.DumbBuffer;
pub const ScanoutBuffer = dumb.ScanoutBuffer;

pub const framebuffer = @import("./memory/framebuffer.zig");
pub const Framebuffer = framebuffer.Framebuffer;
pub const FramebufferDesc = framebuffer.Desc;
pub const FramebufferPlane = framebuffer.Plane;
pub const DmaBufDesc = framebuffer.DmaBufDesc;
pub const DmaBufPlane = framebuffer.DmaBufPlane;
pub const importFramebuffer = framebuffer.importFramebuffer;

pub const event = @import("./event/reader.zig");
pub const Event = event.Event;
pub const EventReader = event.Reader;
pub const PageFlip = event.PageFlip;
pub const VBlank = event.VBlank;
pub const CrtcSequence = event.CrtcSequence;

pub const syncobj = @import("./sync/syncobj.zig");
pub const SyncobjHandle = syncobj.Handle;

pub const lease = @import("./kms/lease.zig");
pub const Lease = lease.Lease;
pub const LeaseResources = lease.Resources;

pub const writeback = @import("./kms/writeback.zig");

pub const vblank = @import("./kms/vblank.zig");
pub const waitVblank = vblank.wait;

pub const node = @import("./core/node.zig");
pub const Node = node.Node;
pub const NodeType = node.NodeType;
pub const NodeStat = node.NodeStat;
pub const DeviceInfo = node.DeviceInfo;
pub const BusType = node.BusType;
pub const enumerate = @import("./core/enumerate.zig");
pub const listDevices = enumerate.listDevices;

pub const fourcc = @import("./fourcc.zig");
pub const format_names = @import("./format_names.zig");
pub const FormatName = format_names.FormatName;
pub const property_value = @import("./kms/property_value.zig");
pub const PropertyValue = property_value.Value;
pub const PropertyEnumValue = property_value.EnumValue;
pub const types = @import("./types.zig");
pub const ObjectType = types.ObjectType;
pub const Connection = types.Connection;
pub const SubPixel = types.SubPixel;
pub const PlaneType = types.PlaneType;
pub const ConnectorType = types.ConnectorType;
pub const uapi = @import("./uapi.zig");
