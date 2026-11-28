//! KMS object types and small UAPI enums that libdrm normally provides.

pub const ObjectType = struct {
    pub const crtc: u32 = 0xcccccccc;
    pub const connector: u32 = 0xc0c0c0c0;
    pub const encoder: u32 = 0xe0e0e0e0;
    pub const mode: u32 = 0xdededede;
    pub const property: u32 = 0xb0b0b0b0;
    pub const fb: u32 = 0xfbfbfbfb;
    pub const blob: u32 = 0xbbbbbbbb;
    pub const plane: u32 = 0xeeeeeeee;
    pub const any: u32 = 0;
};

pub const Connection = enum(u32) {
    connected = 1,
    disconnected = 2,
    unknown = 3,
    _,

    pub fn label(self: Connection) []const u8 {
        return switch (self) {
            .connected => "connected",
            .disconnected => "disconnected",
            .unknown => "unknown",
            _ => "invalid",
        };
    }
};

pub const SubPixel = enum(u32) {
    unknown = 1,
    horizontal_rgb = 2,
    horizontal_bgr = 3,
    vertical_rgb = 4,
    vertical_bgr = 5,
    none = 6,
    _,

    pub fn label(self: SubPixel) []const u8 {
        return switch (self) {
            .unknown => "unknown",
            .horizontal_rgb => "horizontal-rgb",
            .horizontal_bgr => "horizontal-bgr",
            .vertical_rgb => "vertical-rgb",
            .vertical_bgr => "vertical-bgr",
            .none => "none",
            _ => "unknown",
        };
    }
};

pub const PlaneType = enum(u64) {
    overlay = 0,
    primary = 1,
    cursor = 2,
    _,

    pub fn label(self: PlaneType) []const u8 {
        return switch (self) {
            .overlay => "overlay",
            .primary => "primary",
            .cursor => "cursor",
            _ => "unknown",
        };
    }
};

pub const ConnectorType = enum(u32) {
    unknown = 0,
    vga = 1,
    dvi_i = 2,
    dvi_d = 3,
    dvi_a = 4,
    composite = 5,
    svideo = 6,
    lvds = 7,
    component = 8,
    din_9pin = 9,
    display_port = 10,
    hdmi_a = 11,
    hdmi_b = 12,
    tv = 13,
    edp = 14,
    virtual = 15,
    dsi = 16,
    dpi = 17,
    writeback = 18,
    spi = 19,
    usb = 20,
    _,

    pub fn label(self: ConnectorType) []const u8 {
        return switch (self) {
            .unknown => "Unknown",
            .vga => "VGA",
            .dvi_i => "DVI-I",
            .dvi_d => "DVI-D",
            .dvi_a => "DVI-A",
            .composite => "Composite",
            .svideo => "SVIDEO",
            .lvds => "LVDS",
            .component => "Component",
            .din_9pin => "DIN-9",
            .display_port => "DP",
            .hdmi_a => "HDMI-A",
            .hdmi_b => "HDMI-B",
            .tv => "TV",
            .edp => "eDP",
            .virtual => "Virtual",
            .dsi => "DSI",
            .dpi => "DPI",
            .writeback => "Writeback",
            .spi => "SPI",
            .usb => "USB",
            _ => "Unknown",
        };
    }
};
