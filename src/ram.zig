const std = @import("std");
const Timer = @import("timer.zig").Timer;
const PPU = @import("ppu.zig").PPU;
const Joypad = @import("joypad.zig").Joypad;
const APU = @import("apu.zig").APU;

pub const INDEX = struct {
    // ------------------------------
    //              ROM
    // ------------------------------

    pub const CARTRIDGE_TYPE: u16 = 0x0147;
    pub const ROM_SIZE: u16 = 0x0148;
    pub const RAM_SIZE: u16 = 0x0149;

    // ------------------------------
    //              IO
    // ------------------------------

    // ブート
    pub const BOOT: u16 = 0xFF50;

    // Joypad
    pub const P1: u16 = 0xFF00;

    // Serial
    pub const SB: u16 = 0xFF01;
    pub const SC: u16 = 0xFF02;

    // タイマー
    pub const DIV: u16 = 0xFF04;
    pub const TIMA: u16 = 0xFF05;
    pub const TMA: u16 = 0xFF06;
    pub const TAC: u16 = 0xFF07;

    // APU
    pub const NR10: u16 = 0xFF10;
    pub const NR11: u16 = 0xFF11;
    pub const NR12: u16 = 0xFF12;
    pub const NR13: u16 = 0xFF13;
    pub const NR14: u16 = 0xFF14;
    pub const NR21: u16 = 0xFF16;
    pub const NR22: u16 = 0xFF17;
    pub const NR23: u16 = 0xFF18;
    pub const NR24: u16 = 0xFF19;
    pub const NR30: u16 = 0xFF1A;
    pub const NR31: u16 = 0xFF1B;
    pub const NR32: u16 = 0xFF1C;
    pub const NR33: u16 = 0xFF1D;
    pub const NR34: u16 = 0xFF1E;
    pub const CH3_START: u16 = 0xFF30;
    pub const CH3_END: u16 = 0xFF3F;
    pub const NR41: u16 = 0xFF20;
    pub const NR42: u16 = 0xFF21;
    pub const NR43: u16 = 0xFF22;
    pub const NR44: u16 = 0xFF23;
    pub const NR50: u16 = 0xFF24;
    pub const NR51: u16 = 0xFF25;
    pub const NR52: u16 = 0xFF26;

    // 割り込み
    pub const IF: u16 = 0xFF0F;
    pub const IE: u16 = 0xFFFF;

    // PPU
    pub const LCDC: u16 = 0xFF40;
    pub const STAT: u16 = 0xFF41;
    pub const SCY: u16 = 0xFF42;
    pub const SCX: u16 = 0xFF43;
    pub const LY: u16 = 0xFF44;
    pub const LYC: u16 = 0xFF45;
    pub const DMA: u16 = 0xFF46;
    pub const BGP: u16 = 0xFF47;
    pub const OBP0: u16 = 0xFF48;
    pub const OBP1: u16 = 0xFF49;
    pub const WY: u16 = 0xFF4A;
    pub const WX: u16 = 0xFF4B;

    pub const STOP: u16 = 0xFF4D;
};

const START = struct {
    pub const BOOT_ROM: u16 = 0x0000;
    pub const ROM_FIXED: u16 = 0x0000;
    pub const ROM_SWITCHABLE: u16 = 0x4000;
    pub const VIDEO_RAM: u16 = 0x8000;
    pub const EXTERNAL_RAM: u16 = 0xA000;
    pub const RAM: u16 = 0xC000;
    pub const ECHO_RAM: u16 = 0xE000;
    pub const OAM_RAM: u16 = 0xFE00;
    pub const UNUSABLE: u16 = 0xFEA0;
    pub const IO: u16 = 0xFF00;
    pub const HRAM: u16 = 0xFF80;
};

const END = struct {
    pub const BOOT_ROM: u16 = 0x00FF;
    pub const ROM_FIXED: u16 = 0x3FFF;
    pub const ROM_SWITCHABLE: u16 = 0x7FFF;
    pub const VIDEO_RAM: u16 = 0x9FFF;
    pub const EXTERNAL_RAM: u16 = 0xBFFF;
    pub const RAM: u16 = 0xDFFF;
    pub const ECHO_RAM: u16 = 0xFDFF;
    pub const OAM_RAM: u16 = 0xFE9F;
    pub const UNUSABLE: u16 = 0xFEFF;
    pub const IO: u16 = 0xFF7F;
    pub const HRAM: u16 = 0xFFFF;
};

pub const RAM = struct {
    /// 0x0000...0x00FF
    boot_rom: [0x100]u8,
    /// 0x0000...0x7FFF
    rom: [512][0x4000]u8,
    /// 0x8000...0x9FFF
    video_ram: [0x2000]u8,
    /// 0xA000...0xBFFF
    external_ram: [16][0x2000]u8,
    /// 0xC000...0xDFFF
    /// 0xE000...0xFDFF
    ram: [0x2000]u8,
    /// 0xFE00...0xFE9F
    oam_ram: [0xA0]u8,
    /// 0xFF00...0xFF7F
    io: [0x80]u8,
    /// 0xFF80...0xFFFF
    hram: [0x80]u8,

    timer: *Timer,
    ppu: *PPU,
    joypad: *Joypad,
    apu: *APU,

    mapper: Mapper,
    rom_mask: u16,
    ram_mask: u16,
    ram_enable: bool,
    reg_rom: u8,
    reg_ram: u8,
    mode: u8,

    pub fn init(self: *RAM) void {
        self.boot_rom = undefined;
        self.rom = undefined;
        @memset(&self.video_ram, 0);
        @memset(&self.external_ram[0], 0);
        @memset(&self.ram, 0);
        @memset(&self.oam_ram, 0);
        @memset(&self.io, 0);
        @memset(&self.hram, 0);

        self.mapper = Mapper.MBC0;
        self.rom_mask = 0x1;
        self.ram_mask = 0x0;

        self.ram_enable = false;
        self.reg_rom = 0;
        self.reg_ram = 0;
        self.mode = 0;
    }

    pub fn read(self: *RAM, address: u16) !u8 {
        switch (address) {
            START.ROM_FIXED...END.ROM_FIXED => {
                if (START.BOOT_ROM <= address and address <= END.BOOT_ROM and
                    (self.io[INDEX.BOOT - START.IO] & @as(u8, 1)) == 0)
                {
                    return self.boot_rom[address - START.BOOT_ROM];
                }

                var rom: u16 = 0;
                if (self.mapper == Mapper.MBC1 and self.mode == 1) {
                    switch (self.reg_ram) {
                        1 => rom = 0x20,
                        2 => rom = 0x40,
                        3 => rom = 0x60,
                        else => {},
                    }
                }

                return self.rom[rom][address - START.ROM_FIXED];
            },
            START.ROM_SWITCHABLE...END.ROM_SWITCHABLE => {
                var rom: u16 = 1;
                if (self.mapper == Mapper.MBC1) {
                    if (self.mode == 0) {
                        rom = (@as(u16, self.reg_ram << 5) | @as(u16, self.reg_rom)) & self.rom_mask;
                    } else {
                        rom = @as(u16, self.reg_rom) & self.rom_mask;
                    }
                    if (rom & 0x1F == 0) rom += 1;
                }
                return self.rom[rom][address - START.ROM_SWITCHABLE];
            },
            START.VIDEO_RAM...END.VIDEO_RAM => {
                if (self.io[INDEX.STAT - START.IO] & 0b00000011 != 3) {
                    // Pixel Transfer以外
                    return self.video_ram[address - START.VIDEO_RAM];
                }
                return 0xFF;
            },
            START.EXTERNAL_RAM...END.EXTERNAL_RAM => {
                if (self.mapper == Mapper.MBC1 and !self.ram_enable) return 0xFF;

                var ram: u16 = 0;
                if (self.mapper == Mapper.MBC1 and self.mode == 1) {
                    ram = @as(u16, self.reg_ram) & self.ram_mask;
                }
                return self.external_ram[ram][address - START.EXTERNAL_RAM];
            },
            START.RAM...END.RAM => {
                return self.ram[address - START.RAM];
            },
            START.ECHO_RAM...END.ECHO_RAM => {
                return self.ram[address - START.ECHO_RAM];
            },
            START.OAM_RAM...END.OAM_RAM => {
                if (self.io[INDEX.STAT - START.IO] & 0b00000010 == 0) {
                    // HBLANK or VBLANK
                    return self.oam_ram[address - START.OAM_RAM];
                }
                return 0xFF;
            },
            START.UNUSABLE...END.UNUSABLE => {
                return 0xFF;
            },
            START.IO...END.IO => {
                if (address == INDEX.P1) {
                    const value = self.io[address - START.IO];
                    switch (value & 0b0011_0000) {
                        0b0010_0000 => {
                            // Direction
                            var result: u8 = 0b1110_1111;
                            if (self.joypad.isRight) result &= 0b1111_1110;
                            if (self.joypad.isLeft) result &= 0b1111_1101;
                            if (self.joypad.isUp) result &= 0b1111_1011;
                            if (self.joypad.isDown) result &= 0b1111_0111;
                            return result;
                        },
                        0b0001_0000 => {
                            // Action
                            var result: u8 = 0b1101_1111;
                            if (self.joypad.isA) result &= 0b1111_1110;
                            if (self.joypad.isB) result &= 0b1111_1101;
                            if (self.joypad.isSelect) result &= 0b1111_1011;
                            if (self.joypad.isStart) result &= 0b1111_0111;
                            return result;
                        },
                        else => return 0xFF,
                    }
                }
                if (address == INDEX.STOP) {
                    return 0xFF;
                }
                return self.io[address - START.IO];
            },
            START.HRAM...END.HRAM => {
                return self.hram[address - START.HRAM];
            },
        }
        return error.UnknownAddress;
    }

    pub fn internallyRead(self: *RAM, address: u16) !u8 {
        switch (address) {
            START.ROM_FIXED...END.ROM_FIXED => {
                var rom: u16 = 0;
                if (self.mapper == Mapper.MBC1 and self.mode == 1) {
                    switch (self.reg_ram) {
                        1 => rom = 0x20,
                        2 => rom = 0x40,
                        3 => rom = 0x60,
                        else => {},
                    }
                }

                return self.rom[rom][address - START.ROM_FIXED];
            },
            START.ROM_SWITCHABLE...END.ROM_SWITCHABLE => {
                var rom: u16 = 1;
                if (self.mapper == Mapper.MBC1) {
                    if (self.mode == 0) {
                        rom = (@as(u16, self.reg_ram << 5) | @as(u16, self.reg_rom)) & self.rom_mask;
                    } else {
                        rom = @as(u16, self.reg_rom) & self.rom_mask;
                    }
                    if (rom & 0x1F == 0) rom += 1;
                }
                return self.rom[rom][address - START.ROM_SWITCHABLE];
            },
            START.VIDEO_RAM...END.VIDEO_RAM => {
                return self.video_ram[address - START.VIDEO_RAM];
            },
            START.RAM...END.RAM => {
                return self.ram[address - START.RAM];
            },
            START.EXTERNAL_RAM...END.EXTERNAL_RAM => {
                var ram: u16 = 0;
                if (self.mapper == Mapper.MBC1 and self.mode == 1) {
                    ram = @as(u16, self.reg_ram) & self.ram_mask;
                }
                return self.external_ram[ram][address - START.EXTERNAL_RAM];
            },
            START.OAM_RAM...END.OAM_RAM => {
                return self.oam_ram[address - START.OAM_RAM];
            },
            START.IO...END.IO => {
                return self.io[address - START.IO];
            },
            START.HRAM...END.HRAM => {
                return self.hram[address - START.HRAM];
            },
            else => return error.UnknownAddress,
        }
    }

    pub fn write(self: *RAM, address: u16, value: u8) !void {
        switch (address) {
            START.ROM_FIXED...END.ROM_FIXED => {
                switch (self.mapper) {
                    Mapper.MBC1 => {
                        if (address < 0x2000) {
                            // RAM有効フラグ
                            if (value == 0x0A) {
                                self.ram_enable = true;
                            } else {
                                self.ram_enable = false;
                            }
                        } else {
                            // ROMバンク番号
                            self.reg_rom = value & 0x1F;
                        }
                    },
                    else => {},
                }
            },
            START.ROM_SWITCHABLE...END.ROM_SWITCHABLE => {
                switch (self.mapper) {
                    Mapper.MBC1 => {
                        if (address < 0x6000) {
                            // RAMバンク番号
                            self.reg_ram = value & 0x3;
                        } else {
                            // モードセレクト
                            self.mode = value & 0x1;
                        }
                    },
                    else => {},
                }
            },
            START.VIDEO_RAM...END.VIDEO_RAM => {
                if ((self.io[INDEX.STAT - START.IO] & 0b00000011) != 3) {
                    // Pixel Transfer以外
                    self.video_ram[address - START.VIDEO_RAM] = value;
                }
            },
            START.EXTERNAL_RAM...END.EXTERNAL_RAM => {
                if (self.mapper == Mapper.MBC1 and !self.ram_enable) return;

                var ram: u16 = 0;
                if (self.mapper == Mapper.MBC1 and self.mode == 1) {
                    ram = @as(u16, self.reg_ram) & self.ram_mask;
                }
                self.external_ram[ram][address - START.EXTERNAL_RAM] = value;
            },
            START.RAM...END.RAM => {
                self.ram[address - START.RAM] = value;
            },
            START.ECHO_RAM...END.ECHO_RAM => {
                self.ram[address - START.ECHO_RAM] = value;
            },
            START.OAM_RAM...END.OAM_RAM => {
                if (self.io[INDEX.STAT - START.IO] & 0b00000010 == 0) {
                    // HBLANK or VBLANK
                    self.oam_ram[address - START.OAM_RAM] = value;
                }
            },
            START.UNUSABLE...END.UNUSABLE => {},
            START.IO...END.IO => {
                switch (address) {
                    // BootRom
                    INDEX.BOOT => {
                        self.io[address - START.IO] |= value & 0x1;
                    },
                    // Timer
                    INDEX.DIV => {
                        self.io[address - START.IO] = 0;
                        self.timer.counter = 0;
                    },
                    // PPU
                    INDEX.LCDC => {
                        const lcdc = self.io[address - START.IO];
                        if (lcdc & 0b1000_0000 != value & 0b1000_0000) {
                            self.io[INDEX.LY - START.IO] = 0;
                            self.ppu.count = 0;
                            const mode: u8 = if (value & 0b1000_0000 != 0) 2 else 0;
                            self.io[INDEX.STAT - START.IO] = (self.io[INDEX.STAT - START.IO] & 0b11111100) | mode;
                            try self.ppu.checkModeIntterupt();
                        }
                        self.io[address - START.IO] = value;
                    },
                    INDEX.LY => {},
                    INDEX.LYC => {
                        const lyc = self.io[address - START.IO];
                        if (lyc != value) {
                            self.io[address - START.IO] = value;
                            try self.ppu.checkLYCIntterupt();
                        }
                    },
                    INDEX.STAT => {
                        const mask: u8 = 0b01111000;
                        self.io[address - START.IO] &= ~mask;
                        self.io[address - START.IO] |= value & mask;
                    },
                    INDEX.DMA => {
                        self.io[address - START.IO] = value;
                        if (value < 0xE0) {
                            for (0..0xA0) |i| {
                                const src = @as(u16, value) << 8 | @as(u16, @truncate(i));
                                const dest = START.OAM_RAM + @as(u16, @truncate(i));
                                const src_value = try self.internallyRead(src);
                                try self.internallyWrite(dest, src_value);
                            }
                        }
                    },
                    // Serial
                    INDEX.SC => {
                        if (value & 0x80 != 0) {
                            const sb = self.io[INDEX.SB - START.IO];
                            try std.io.getStdOut().writer().print("{c}", .{sb});
                            self.io[address - START.IO] = value & 0x7F;
                        } else {
                            self.io[address - START.IO] = value;
                        }
                    },
                    // Joypad
                    INDEX.P1 => {
                        self.io[address - START.IO] = 0b1100_1111 | (value & 0b0011_0000);
                    },
                    // APU
                    INDEX.NR14 => {
                        if (value & 0b1000_0000 != 0) self.apu.shouldInitCH1 = true;
                        self.io[address - START.IO] = value;
                    },
                    INDEX.NR24 => {
                        if (value & 0b1000_0000 != 0) self.apu.shouldInitCH2 = true;
                        self.io[address - START.IO] = value;
                    },
                    INDEX.NR34 => {
                        if (value & 0b1000_0000 != 0) self.apu.shouldInitCH3 = true;
                        self.io[address - START.IO] = value;
                    },
                    INDEX.NR44 => {
                        if (value & 0b1000_0000 != 0) self.apu.shouldInitCH4 = true;
                        self.io[address - START.IO] = value;
                    },
                    else => {
                        self.io[address - START.IO] = value;
                    },
                }
            },
            START.HRAM...END.HRAM => {
                self.hram[address - START.HRAM] = value;
            },
        }
    }

    pub fn internallyWrite(self: *RAM, address: u16, value: u8) !void {
        switch (address) {
            START.VIDEO_RAM...END.VIDEO_RAM => {
                self.video_ram[address - START.VIDEO_RAM] = value;
            },
            START.RAM...END.RAM => {
                self.ram[address - START.RAM] = value;
            },
            START.ECHO_RAM...END.ECHO_RAM => {
                self.ram[address - START.ECHO_RAM] = value;
            },
            START.OAM_RAM...END.OAM_RAM => {
                self.oam_ram[address - START.OAM_RAM] = value;
            },
            START.IO...END.IO => {
                self.io[address - START.IO] = value;
            },
            START.HRAM...END.HRAM => {
                self.hram[address - START.HRAM] = value;
            },
            else => return error.InvalidAddress,
        }
    }

    pub fn loadBootROM(self: *RAM, filepath: []const u8) !void {
        const file = try std.fs.cwd().openFile(filepath, .{});
        defer file.close();

        const bytes_read = try file.readAll(&self.boot_rom);
        if (bytes_read != self.boot_rom.len) {
            return error.InvalidBootRomSize;
        }
    }

    pub fn loadROM(self: *RAM, filepath: []const u8) !void {
        const file = try std.fs.cwd().openFile(filepath, .{});
        defer file.close();

        var i: usize = 0;
        while (i < 512) {
            const bytes_read = try file.read(&self.rom[i]);
            if (i == 0) {
                const cartridge_type = self.rom[0][INDEX.CARTRIDGE_TYPE];
                const rom_size = self.rom[0][INDEX.ROM_SIZE];
                const ram_size = self.rom[0][INDEX.RAM_SIZE];
                try self.setMapper(cartridge_type);
                try self.setROMMask(rom_size);
                try self.setRAMMask(ram_size);
            }
            if (bytes_read == 0) {
                return;
            }
            if (bytes_read < 0x4000) {
                @memset(self.rom[i][bytes_read..], 0);
                return;
            }
            i += 1;
        }
    }

    fn setMapper(self: *RAM, value: u8) !void {
        switch (value) {
            0x00, 0x08, 0x09 => self.mapper = Mapper.MBC0,
            0x01, 0x02, 0x03 => self.mapper = Mapper.MBC1,
            else => return error.UnsupportedCartridgeType,
        }
        std.debug.print("Mapper: {s}\n", .{@tagName(self.mapper)});
    }

    fn setROMMask(self: *RAM, value: u8) !void {
        switch (value) {
            0x00 => self.rom_mask = 0x1,
            0x01 => self.rom_mask = 0x3,
            0x02 => self.rom_mask = 0x7,
            0x03 => self.rom_mask = 0xF,
            0x04 => self.rom_mask = 0x1F,
            0x05 => self.rom_mask = 0x3F,
            0x06 => self.rom_mask = 0x7F,
            0x07 => self.rom_mask = 0xFF,
            0x08 => self.rom_mask = 0x1FF,
            else => return error.UnsupportedROMSize,
        }
        std.debug.print("ROM Mask: 0b{b}\n", .{self.rom_mask});
    }

    fn setRAMMask(self: *RAM, value: u8) !void {
        switch (value) {
            0x00, 0x01 => self.ram_mask = 0x0,
            0x02 => self.ram_mask = 0x1,
            0x03 => self.ram_mask = 0x3,
            0x04 => self.ram_mask = 0xF,
            0x05 => self.ram_mask = 0x7,
            else => return error.UnsupportedRAMSize,
        }
        std.debug.print("RAM Mask: 0b{b}\n", .{self.ram_mask});
    }
};

const Mapper = enum {
    MBC0,
    MBC1,
    MBC1M,
    MBC2,
    MBC3,
    MBC5,
    MBC7,
    HuC1,
    HuC3,
};
