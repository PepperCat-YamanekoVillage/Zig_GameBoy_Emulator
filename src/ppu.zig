const std = @import("std");
const Gui = @import("gui").Gui;

const RAM = @import("ram.zig").RAM;
const INDEX = @import("ram.zig").INDEX;

const WINDOW_WIDTH = 160;
const WINDOW_HEIGHT = 144;
const ROW_STRIDE: comptime_int = ((WINDOW_WIDTH * 3 + 3) / 4) * 4;
const TILE_MI_MAP = 32;
const TILE_MI_WINDOW_W = 20;
const MAP_WIDTH = 32 * 8;
const LINE_STRIDE: comptime_int = ((MAP_WIDTH * 3 + 3) / 4) * 4;
const HEIGHT_MI_TILE: comptime_int = 8;

const MCYCLE_OAM_SEARCH = 20;
const MCYCLE_PIXEL_TRANSFER = 43;
const MCYCLE_HBLANK = 51;

const SPRITES = 40;

const Color = struct {
    r: u8,
    g: u8,
    b: u8,
};

const COLOR_0 = Color{ .r = 134, .g = 163, .b = 90 };
const COLOR_1 = Color{ .r = 111, .g = 137, .b = 79 };
const COLOR_2 = Color{ .r = 88, .g = 117, .b = 79 };
const COLOR_3 = Color{ .r = 50, .g = 84, .b = 79 };

pub const PPU = struct {
    gui: Gui,
    line_buffer: [LINE_STRIDE]u8,
    line_transparent_buffer: [LINE_STRIDE / 3]bool,

    count: u16,
    internal_y: u16,
    sprite_buffer: [SPRITES]Sprite,

    ram: *RAM,

    pub fn init(ram: *RAM) !PPU {
        try ram.internallyWrite(INDEX.STAT, 0b00000010);
        return .{
            .gui = try Gui.init(WINDOW_WIDTH, WINDOW_HEIGHT),
            .line_buffer = [_]u8{0} ** (LINE_STRIDE),
            .line_transparent_buffer = [_]bool{false} ** (LINE_STRIDE / 3),
            .count = 1,
            .internal_y = 0,
            .sprite_buffer = undefined,
            .ram = ram,
        };
    }

    pub fn deinit(self: *PPU) void {
        self.gui.deinit();
    }

    pub fn tick(self: *PPU) !void {
        const lcdc = try self.ram.internallyRead(INDEX.LCDC);
        if ((lcdc & 0b1000_0000) == 0) return;

        const stat = try self.ram.internallyRead(INDEX.STAT);
        switch (stat & 0x3) {
            0 => {
                // H-Blank
                if (self.count != MCYCLE_HBLANK) {
                    self.count += 1;
                } else {
                    self.count = 1;
                    const ly = try self.ram.internallyRead(INDEX.LY);
                    try self.ram.internallyWrite(INDEX.LY, ly + 1);

                    if (ly + 1 >= WINDOW_HEIGHT) {
                        // to V-Blank
                        const new_stat: u8 = (stat & 0b11111000) | 0b00000001;
                        try self.ram.internallyWrite(INDEX.STAT, new_stat);

                        const int = try self.ram.internallyRead(INDEX.IF);
                        try self.ram.internallyWrite(INDEX.IF, int | 0b00000001);
                    } else {
                        // to OAMスキャン
                        const new_stat: u8 = (stat & 0b11111000) | 0b00000010;
                        try self.ram.internallyWrite(INDEX.STAT, new_stat);
                    }

                    try self.checkLYCIntterupt();
                    try self.checkModeIntterupt();
                }
            },
            1 => {
                // V-Blank
                if (self.count != MCYCLE_OAM_SEARCH + MCYCLE_PIXEL_TRANSFER + MCYCLE_HBLANK) {
                    self.count += 1;
                } else {
                    self.count = 1;
                    const ly = try self.ram.internallyRead(INDEX.LY);
                    try self.ram.internallyWrite(INDEX.LY, ly + 1);

                    if (ly + 1 >= 154) {
                        // to OAMスキャン
                        self.internal_y = 0;
                        const new_stat: u8 = (stat & 0b11111000) | 0b00000010;
                        try self.ram.internallyWrite(INDEX.STAT, new_stat);
                        try self.ram.internallyWrite(INDEX.LY, 0);

                        try self.checkModeIntterupt();
                    }
                    try self.checkLYCIntterupt();
                }
            },
            2 => {
                // OAMスキャン
                if (self.count != MCYCLE_OAM_SEARCH) {
                    self.count += 1;
                } else {
                    self.count = 1;
                    // to 画面描画
                    const new_stat: u8 = (stat & 0b11111000) | 0b00000011;
                    try self.ram.internallyWrite(INDEX.STAT, new_stat);
                    // 1行描写
                    try self.renderLine();
                }
            },
            3 => {
                // 画面描画
                if (self.count != MCYCLE_PIXEL_TRANSFER) {
                    self.count += 1;
                } else {
                    self.count = 1;

                    // to H-Blank
                    const new_stat: u8 = (stat & 0b11111000) | 0b00000000;
                    try self.ram.internallyWrite(INDEX.STAT, new_stat);

                    try self.checkModeIntterupt();
                }
            },
            else => {},
        }
    }

    pub fn checkLYCIntterupt(self: *PPU) !void {
        const ly = try self.ram.internallyRead(INDEX.LY);
        const lyc = try self.ram.internallyRead(INDEX.LYC);
        const stat = try self.ram.internallyRead(INDEX.STAT);
        var new_stat = stat;
        if (ly == lyc) {
            new_stat |= 0b0000_0100;
            if (stat & 0b0100_0000 != 0) {
                const int = try self.ram.internallyRead(INDEX.IF);
                try self.ram.internallyWrite(INDEX.IF, int | 0b00000010);
            }
        } else {
            new_stat &= 0b1111_1011;
        }
        try self.ram.internallyWrite(INDEX.STAT, new_stat);
    }
    pub fn checkModeIntterupt(self: *PPU) !void {
        const stat = try self.ram.internallyRead(INDEX.STAT);
        var shouldInt = false;
        switch (stat & 0x3) {
            0 => {
                if (stat & 0b0000_1000 != 0) shouldInt = true;
            },
            1 => {
                if (stat & 0b0001_0000 != 0) shouldInt = true;
            },
            2 => {
                if (stat & 0b0010_0000 != 0) shouldInt = true;
            },
            else => {},
        }
        if (shouldInt) {
            const int = try self.ram.internallyRead(INDEX.IF);
            try self.ram.internallyWrite(INDEX.IF, int | 0b00000010);
        }
    }

    fn renderLine(self: *PPU) !void {
        const lcdc = try self.ram.internallyRead(INDEX.LCDC);
        const ly = try self.ram.internallyRead(INDEX.LY);
        const scx = try self.ram.internallyRead(INDEX.SCX);
        const scy = try self.ram.internallyRead(INDEX.SCY);

        const bgp = try self.ram.internallyRead(INDEX.BGP);
        const bgp_color_0 = getColor(@truncate(bgp));
        const bgp_color_1 = getColor(@truncate(bgp >> 2));
        const bgp_color_2 = getColor(@truncate(bgp >> 4));
        const bgp_color_3 = getColor(@truncate(bgp >> 6));

        if (lcdc & 0b0000_0001 != 0) {
            //
            // 背景
            //

            const mapIndex: u16 = if (lcdc & 0b0000_1000 != 0) 0x9C00 else 0x9800;
            const ay: u8 = ly +% scy;
            const tile_row = @as(u16, ay / 8) % TILE_MI_MAP;
            const tile_map_offset = tile_row * TILE_MI_MAP;
            for (0..TILE_MI_MAP) |i| {
                const tile_index = try self.ram.internallyRead(mapIndex + tile_map_offset + @as(u16, @intCast(i)));
                var low_byte: u8 = 0;
                var high_byte: u8 = 0;
                if (lcdc & 0b0001_0000 != 0) {
                    // 0x8000アドレッシング
                    low_byte = try self.ram.internallyRead(0x8000 + 16 * @as(u16, tile_index) + 2 * (@as(u16, ay) % HEIGHT_MI_TILE));
                    high_byte = try self.ram.internallyRead(0x8000 + 16 * @as(u16, tile_index) + 2 * (@as(u16, ay) % HEIGHT_MI_TILE) + 1);
                } else {
                    // 0x8800アドレッシング
                    const signed_tile_index: i8 = @bitCast(tile_index);
                    const abs_tile_index: u16 = @intCast(0x9000 +% 16 *% @as(i32, signed_tile_index));
                    low_byte = try self.ram.internallyRead(abs_tile_index + 2 * (ay % HEIGHT_MI_TILE));
                    high_byte = try self.ram.internallyRead(abs_tile_index + 2 * (ay % HEIGHT_MI_TILE) + 1);
                }
                for (0..8) |j| {
                    const low_bit = (low_byte >> @truncate(7 - j)) & 1;
                    const high_bit = (high_byte >> @truncate(7 - j)) & 1;
                    const color = switch ((high_bit << 1) | low_bit) {
                        0 => bgp_color_0,
                        1 => bgp_color_1,
                        2 => bgp_color_2,
                        3 => bgp_color_3,
                        else => return error.InvalidColor,
                    };
                    self.line_transparent_buffer[8 * i + j] = ((high_bit << 1) | low_bit == 0);
                    self.line_buffer[(8 * i + j) * 3] = color.r;
                    self.line_buffer[(8 * i + j) * 3 + 1] = color.g;
                    self.line_buffer[(8 * i + j) * 3 + 2] = color.b;
                }
            }
        }

        if (lcdc & 0b0000_0001 != 0 and lcdc & 0b0010_0000 != 0) {
            //
            // ウィンドウ
            //

            const mapIndex: u16 = if (lcdc & 0b0100_0000 != 0) 0x9C00 else 0x9800;
            const wx = try self.ram.internallyRead(INDEX.WX);
            const wy = try self.ram.internallyRead(INDEX.WY);
            if (@as(i16, @intCast(ly)) - @as(i16, @intCast(wy)) >= 0) {
                const ay = self.internal_y;
                const tile_row = ay / 8;
                const tile_map_offset = tile_row * TILE_MI_MAP;
                for (0..TILE_MI_WINDOW_W + 1) |i| {
                    const tile_index = try self.ram.internallyRead(mapIndex + tile_map_offset + @as(u16, @intCast(i)));
                    var low_byte: u8 = 0;
                    var high_byte: u8 = 0;
                    if (lcdc & 0b0001_0000 != 0) {
                        // 0x8000アドレッシング
                        low_byte = try self.ram.internallyRead(0x8000 + 16 * @as(u16, tile_index) + 2 * (ay % HEIGHT_MI_TILE));
                        high_byte = try self.ram.internallyRead(0x8000 + 16 * @as(u16, tile_index) + 2 * (ay % HEIGHT_MI_TILE) + 1);
                    } else {
                        // 0x8800アドレッシング
                        const signed_tile_index: i8 = @bitCast(tile_index);
                        const abs_tile_index: u16 = @intCast(0x9000 +% 16 *% @as(i32, signed_tile_index));
                        low_byte = try self.ram.internallyRead(abs_tile_index + 2 * (ay % HEIGHT_MI_TILE));
                        high_byte = try self.ram.internallyRead(abs_tile_index + 2 * (ay % HEIGHT_MI_TILE) + 1);
                    }
                    for (0..8) |j| {
                        const low_bit = (low_byte >> @truncate(7 - j)) & 1;
                        const high_bit = (high_byte >> @truncate(7 - j)) & 1;
                        const color = switch ((high_bit << 1) | low_bit) {
                            0 => bgp_color_0,
                            1 => bgp_color_1,
                            2 => bgp_color_2,
                            3 => bgp_color_3,
                            else => return error.InvalidColor,
                        };
                        const head: i16 = @mod(@as(i16, @intCast(8 * i + j + scx)), MAP_WIDTH) + @as(i16, @intCast(wx)) - 7;
                        if (head >= 0 and head < MAP_WIDTH) {
                            self.line_transparent_buffer[@as(usize, @intCast(head))] = ((high_bit << 1) | low_bit == 0);
                            self.line_buffer[@as(usize, @intCast(head)) * 3] = color.r;
                            self.line_buffer[@as(usize, @intCast(head)) * 3 + 1] = color.g;
                            self.line_buffer[@as(usize, @intCast(head)) * 3 + 2] = color.b;
                        }
                    }
                }
                if (wx < WINDOW_WIDTH and wy < WINDOW_HEIGHT) {
                    self.internal_y += 1;
                }
            }
        }

        if (lcdc & 0b0000_0010 != 0) {
            //
            // スプライト
            //

            try self.readSpriteList();
            self.sortSpriteList();
            const isObjBig: bool = if (lcdc & 0b0000_0100 != 0) true else false;

            const obp0 = try self.ram.internallyRead(INDEX.OBP0);
            const obp1 = try self.ram.internallyRead(INDEX.OBP1);
            // color0は透明
            const obp0_color_1 = getColor(@truncate(obp0 >> 2));
            const obp0_color_2 = getColor(@truncate(obp0 >> 4));
            const obp0_color_3 = getColor(@truncate(obp0 >> 6));
            const obp1_color_1 = getColor(@truncate(obp1 >> 2));
            const obp1_color_2 = getColor(@truncate(obp1 >> 4));
            const obp1_color_3 = getColor(@truncate(obp1 >> 6));

            var count: i8 = 0;
            for (self.sprite_buffer, 0..) |sprite, i| {
                if (count >= 10) break;
                const ry = @as(i16, @intCast(ly)) - (@as(i16, @intCast(sprite.y_coordinate)) - 16);
                switch (ry) {
                    0...7 => {},
                    8...15 => {
                        if (!isObjBig) continue;
                    },
                    else => continue,
                }
                self.sprite_buffer[i].valid = true;
                count += 1;
            }
            self.reverseSpriteList();

            for (self.sprite_buffer) |sprite| {
                if (!sprite.valid) continue;

                const sx = @as(i16, @intCast(sprite.x_coordinate)) - 8;

                const ry = @as(i16, @intCast(ly)) - (@as(i16, @intCast(sprite.y_coordinate)) - 16);

                var isUpper = true;
                if ((8 <= ry and ry <= 15) and isObjBig) isUpper = false;
                // 0x8000アドレッシング
                if (isObjBig and sprite.isYFlip) {
                    isUpper = !isUpper;
                }
                var tile_index = sprite.tile_index;
                if (isObjBig) tile_index &= 0b1111_1110;
                if (!isUpper) tile_index += 1;

                var dy = @as(u16, @intCast(ry)) % HEIGHT_MI_TILE;
                if (sprite.isYFlip) dy = 7 - dy;
                const low_byte = try self.ram.internallyRead(0x8000 + 16 * @as(u16, tile_index) + 2 * dy);
                const high_byte = try self.ram.internallyRead(0x8000 + 16 * @as(u16, tile_index) + 2 * dy + 1);

                for (0..8) |j| {
                    const shift: u3 = if (sprite.isXFlip) @truncate(j) else @truncate(7 - j);
                    const low_bit = (low_byte >> shift) & 1;
                    const high_bit = (high_byte >> shift) & 1;
                    const color = switch ((high_bit << 1) | low_bit) {
                        0 => null,
                        1 => if (sprite.palette) obp1_color_1 else obp0_color_1,
                        2 => if (sprite.palette) obp1_color_2 else obp0_color_2,
                        3 => if (sprite.palette) obp1_color_3 else obp0_color_3,
                        else => return error.InvalidColor,
                    };
                    const head: i16 = @mod(@as(i16, @intCast(j + scx)) + sx, MAP_WIDTH);
                    if (color != null and (sprite.isFront or self.line_transparent_buffer[@as(usize, @intCast(head))])) {
                        self.line_buffer[@as(usize, @intCast(head)) * 3] = color.?.r;
                        self.line_buffer[@as(usize, @intCast(head)) * 3 + 1] = color.?.g;
                        self.line_buffer[@as(usize, @intCast(head)) * 3 + 2] = color.?.b;
                    }
                }
            }
        }

        // line_bufferからframe_bufferにコピー
        for (0..ROW_STRIDE) |i| {
            self.gui.pixels[@as(u32, ly) * ROW_STRIDE + i] = self.line_buffer[(i + @as(u16, scx) * 3) % LINE_STRIDE];
        }
    }

    fn getColor(x: u2) Color {
        return switch (x) {
            0 => COLOR_0,
            1 => COLOR_1,
            2 => COLOR_2,
            3 => COLOR_3,
        };
    }

    fn readSpriteList(self: *PPU) !void {
        const OAM_START = 0xFE00;
        for (0..SPRITES) |i| {
            const idx: u16 = @intCast(i);
            const y_coordinate = try self.ram.internallyRead(OAM_START + idx * 4);
            const x_coordinate = try self.ram.internallyRead(OAM_START + idx * 4 + 1);
            const tile_index = try self.ram.internallyRead(OAM_START + idx * 4 + 2);
            const attribute = try self.ram.internallyRead(OAM_START + idx * 4 + 3);
            self.sprite_buffer[i] = Sprite{
                .index = idx,
                .y_coordinate = y_coordinate,
                .x_coordinate = x_coordinate,
                .tile_index = tile_index,
                .isFront = attribute & 0b1000_0000 == 0,
                .isYFlip = attribute & 0b0100_0000 != 0,
                .isXFlip = attribute & 0b0010_0000 != 0,
                .palette = attribute & 0b0001_0000 != 0,
                .valid = false,
            };
        }
    }

    fn sortSpriteList(self: *PPU) void {
        std.sort.insertion(Sprite, self.sprite_buffer[0..], {}, spriteLessThan);
    }

    fn spriteLessThan(_: void, a: Sprite, b: Sprite) bool {
        if (a.x_coordinate != b.x_coordinate) {
            return a.x_coordinate < b.x_coordinate;
        }
        return a.index < b.index;
    }

    fn reverseSpriteList(self: *PPU) void {
        std.mem.reverse(Sprite, self.sprite_buffer[0..]);
    }

    pub fn update(self: *PPU) !void {
        try self.gui.update();
    }

    /// r,g(+1),b(+2)
    fn offset(x: u8, y: u8) u32 {
        return y * ROW_STRIDE + x * 3;
    }
};

const Sprite = struct {
    index: u16,
    y_coordinate: u8,
    x_coordinate: u8,
    tile_index: u8,
    isFront: bool,
    isYFlip: bool,
    isXFlip: bool,
    palette: bool,
    valid: bool,
};
