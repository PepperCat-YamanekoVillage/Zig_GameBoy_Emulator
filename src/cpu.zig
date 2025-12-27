const std = @import("std");
const RAM = @import("ram.zig").RAM;
const INDEX = @import("ram.zig").INDEX;

pub const CPU = struct {
    reg_A: u8,
    reg_B: u8,
    reg_C: u8,
    reg_D: u8,
    reg_E: u8,
    reg_H: u8,
    reg_L: u8,
    reg_F: u8,

    reg_IR: u8,

    reg_PC: u16,
    reg_SP: u16,

    flag_IME: bool,

    ram: *RAM,

    pub fn init(ram: *RAM) CPU {
        return .{
            .reg_A = 0,
            .reg_B = 0,
            .reg_C = 0,
            .reg_D = 0,
            .reg_E = 0,
            .reg_H = 0,
            .reg_L = 0,
            .reg_F = 0,
            .reg_IR = 0,
            .reg_PC = 0,
            .reg_SP = 0,
            .flag_IME = false,
            .ram = ram,
        };
    }

    var hasHALTBug = false;

    pub fn fetch(self: *CPU) !void {
        self.reg_IR = try self.ram.read(self.reg_PC);
        if (!hasHALTBug) {
            self.reg_PC += 1;
        } else {
            hasHALTBug = false;
        }
    }

    var hasEI = false;

    /// return Machine Cycle\
    /// -1 -> HALT(IME)\
    /// -2 -> HALT(!IME)\
    /// -3 -> STOP
    pub fn excute(self: *CPU) !i32 {
        if (hasEI) {
            self.flag_IME = true;
            hasEI = false;
        }

        const OPcode = self.reg_IR;
        const OP: u2 = @intCast((OPcode >> 6) & 0b11);
        const R1: u3 = @intCast((OPcode >> 3) & 0b111);
        const R2: u3 = @intCast(OPcode & 0b111);

        var duration: i32 = 1;

        // ------------------------------
        //           8-bit load
        // ------------------------------

        // LD r, r'
        if (OP == 0b01 and R1 != 0b110 and R2 != 0b110) {
            const value = try self.getRegister(R2);
            try self.setRegister(R1, value);
        }
        // LD r, n
        else if (OP == 0b00 and R1 != 0b110 and R2 == 0b110) {
            const value = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            try self.setRegister(R1, value);
            duration = 2;
        }
        // LD r, (HL)
        else if (OP == 0b01 and R1 != 0b110 and R2 == 0b110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = try self.ram.read(address);
            try self.setRegister(R1, value);
            duration = 2;
        }
        // LD (HL), r
        else if (OP == 0b01 and R1 == 0b110 and R2 != 0b110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = try self.getRegister(R2);
            try self.ram.write(address, value);
            duration = 2;
        }
        // LD (HL), n
        else if (OPcode == 0b00110110) {
            const value = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            try self.ram.write(address, value);
            duration = 3;
        }
        // LD A, (BC)
        else if (OPcode == 0b00001010) {
            const address = (@as(u16, @intCast(self.reg_B)) << 8) + @as(u16, @intCast(self.reg_C));
            const value = try self.ram.read(address);
            self.reg_A = value;
            duration = 2;
        }
        // LD A, (DE)
        else if (OPcode == 0b00011010) {
            const address = (@as(u16, @intCast(self.reg_D)) << 8) + @as(u16, @intCast(self.reg_E));
            const value = try self.ram.read(address);
            self.reg_A = value;
            duration = 2;
        }
        // LD (BC),A
        else if (OPcode == 0b00000010) {
            const address = (@as(u16, @intCast(self.reg_B)) << 8) + @as(u16, @intCast(self.reg_C));
            const value = self.reg_A;
            try self.ram.write(address, value);
            duration = 2;
        }
        // LD (DE),A
        else if (OPcode == 0b00010010) {
            const address = (@as(u16, @intCast(self.reg_D)) << 8) + @as(u16, @intCast(self.reg_E));
            const value = self.reg_A;
            try self.ram.write(address, value);
            duration = 2;
        }
        // LD A, (nn)
        else if (OPcode == 0b11111010) {
            const address_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const address_high = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const address = (@as(u16, @intCast(address_high)) << 8) + @as(u16, @intCast(address_low));
            const value = try self.ram.read(address);
            self.reg_A = value;
            duration = 4;
        }
        // LD (nn),A
        else if (OPcode == 0b11101010) {
            const address_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const address_high = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const address = (@as(u16, @intCast(address_high)) << 8) + @as(u16, @intCast(address_low));
            const value = self.reg_A;
            try self.ram.write(address, value);
            duration = 4;
        }
        // LDH A, (C)
        else if (OPcode == 0b11110010) {
            const address = 0xFF00 + @as(u16, @intCast(self.reg_C));
            const value = try self.ram.read(address);
            self.reg_A = value;
            duration = 2;
        }
        // LDH (C), A
        else if (OPcode == 0b11100010) {
            const address = 0xFF00 + @as(u16, @intCast(self.reg_C));
            const value = self.reg_A;
            try self.ram.write(address, value);
            duration = 2;
        }
        // LDH A, (n)
        else if (OPcode == 0b11110000) {
            const address_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const address = 0xFF00 + @as(u16, @intCast(address_low));
            const value = try self.ram.read(address);
            self.reg_A = value;
            duration = 3;
        }
        // LDH (n), A
        else if (OPcode == 0b11100000) {
            const address_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const address = 0xFF00 + @as(u16, @intCast(address_low));
            const value = self.reg_A;
            try self.ram.write(address, value);
            duration = 3;
        }
        // LD A, (HL-)
        else if (OPcode == 0b00111010) {
            var address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = try self.ram.read(address);
            self.reg_A = value;
            address -%= 1;
            self.reg_H = @truncate(address >> 8);
            self.reg_L = @truncate(address);
            duration = 2;
        }
        // LD (HL-), A
        else if (OPcode == 0b00110010) {
            var address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = self.reg_A;
            try self.ram.write(address, value);
            address -%= 1;
            self.reg_H = @truncate(address >> 8);
            self.reg_L = @truncate(address);
            duration = 2;
        }
        // LD A, (HL+)
        else if (OPcode == 0b00101010) {
            var address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = try self.ram.read(address);
            self.reg_A = value;
            address +%= 1;
            self.reg_H = @truncate(address >> 8);
            self.reg_L = @truncate(address);
            duration = 2;
        }
        // LD (HL+), A
        else if (OPcode == 0b00100010) {
            var address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = self.reg_A;
            try self.ram.write(address, value);
            address +%= 1;
            self.reg_H = @truncate(address >> 8);
            self.reg_L = @truncate(address);
            duration = 2;
        }

        // ------------------------------
        //          16-bit load
        // ------------------------------

        // LD rr, nn
        else if (OP == 0b00 and (R1 & 0b001) == 0b000 and R2 == 0b001) {
            const value_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const value_high = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            switch (R1) {
                0b000 => {
                    self.reg_B = value_high;
                    self.reg_C = value_low;
                },
                0b010 => {
                    self.reg_D = value_high;
                    self.reg_E = value_low;
                },
                0b100 => {
                    self.reg_H = value_high;
                    self.reg_L = value_low;
                },
                0b110 => {
                    self.reg_SP = (@as(u16, @intCast(value_high)) << 8) + @as(u16, @intCast(value_low));
                },
                else => return error.DecodeFault,
            }
            duration = 3;
        }
        // LD (nn), SP
        else if (OPcode == 0b00001000) {
            const address_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const address_high = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const address = (@as(u16, @intCast(address_high)) << 8) + @as(u16, @intCast(address_low));
            try self.ram.write(address, @truncate(self.reg_SP));
            try self.ram.write(address + 1, @truncate(self.reg_SP >> 8));
            duration = 5;
        }
        // SP, HL
        else if (OPcode == 0b11111001) {
            self.reg_SP = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            duration = 2;
        }
        // PUSH rr
        else if (OP == 0b11 and (R1 & 0b001) == 0b000 and R2 == 0b101) {
            switch (R1) {
                0b000 => {
                    self.reg_SP -= 1;
                    try self.ram.write(self.reg_SP, self.reg_B);
                    self.reg_SP -= 1;
                    try self.ram.write(self.reg_SP, self.reg_C);
                },
                0b010 => {
                    self.reg_SP -= 1;
                    try self.ram.write(self.reg_SP, self.reg_D);
                    self.reg_SP -= 1;
                    try self.ram.write(self.reg_SP, self.reg_E);
                },
                0b100 => {
                    self.reg_SP -= 1;
                    try self.ram.write(self.reg_SP, self.reg_H);
                    self.reg_SP -= 1;
                    try self.ram.write(self.reg_SP, self.reg_L);
                },
                0b110 => {
                    self.reg_SP -= 1;
                    try self.ram.write(self.reg_SP, self.reg_A);
                    self.reg_SP -= 1;
                    try self.ram.write(self.reg_SP, self.reg_F);
                },
                else => return error.DecodeFault,
            }
            duration = 4;
        }
        // POP rr
        else if (OP == 0b11 and (R1 & 0b001) == 0b000 and R2 == 0b001) {
            switch (R1) {
                0b000 => {
                    self.reg_C = try self.ram.read(self.reg_SP);
                    self.reg_SP += 1;
                    self.reg_B = try self.ram.read(self.reg_SP);
                    self.reg_SP += 1;
                },
                0b010 => {
                    self.reg_E = try self.ram.read(self.reg_SP);
                    self.reg_SP += 1;
                    self.reg_D = try self.ram.read(self.reg_SP);
                    self.reg_SP += 1;
                },
                0b100 => {
                    self.reg_L = try self.ram.read(self.reg_SP);
                    self.reg_SP += 1;
                    self.reg_H = try self.ram.read(self.reg_SP);
                    self.reg_SP += 1;
                },
                0b110 => {
                    self.reg_F = (try self.ram.read(self.reg_SP)) & 0b11110000;
                    self.reg_SP += 1;
                    self.reg_A = try self.ram.read(self.reg_SP);
                    self.reg_SP += 1;
                },
                else => return error.DecodeFault,
            }
            duration = 3;
        }
        // LD HL, SP+e
        else if (OPcode == 0b11111000) {
            const e = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = addRelative(self.reg_SP, e);
            self.reg_H = @intCast(result.value >> 8);
            self.reg_L = @intCast(result.value & 0xFF);
            self.setFlagZ(0);
            self.setFlagN(0);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 3;
        }

        // ------------------------------
        //  8-bit arithmetic and logical
        // ------------------------------

        // ADD r
        else if (OP == 0b10 and R1 == 0b000 and R2 != 0b110) {
            const result = add8(self.reg_A, try self.getRegister(R2), 0);
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(0);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
        }
        // ADD (HL)
        else if (OPcode == 0b10000110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const result = add8(self.reg_A, try self.ram.read(address), 0);
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(0);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // ADD n
        else if (OPcode == 0b11000110) {
            const n = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = add8(self.reg_A, n, 0);
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(0);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // ADC r
        else if (OP == 0b10 and R1 == 0b001 and R2 != 0b110) {
            const result = add8(self.reg_A, try self.getRegister(R2), self.getFlagC());
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(0);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
        }
        // ADC (HL)
        else if (OPcode == 0b10001110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const result = add8(self.reg_A, try self.ram.read(address), self.getFlagC());
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(0);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // ADC n
        else if (OPcode == 0b11001110) {
            const n = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = add8(self.reg_A, n, self.getFlagC());
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(0);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // SUB r
        else if (OP == 0b10 and R1 == 0b010 and R2 != 0b110) {
            const result = sub8(self.reg_A, try self.getRegister(R2), 0);
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
        }
        // SUB (HL)
        else if (OPcode == 0b10010110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const result = sub8(self.reg_A, try self.ram.read(address), 0);
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // SUB n
        else if (OPcode == 0b11010110) {
            const n = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = sub8(self.reg_A, n, 0);
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // SBC r
        else if (OP == 0b10 and R1 == 0b011 and R2 != 0b110) {
            const result = sub8(self.reg_A, try self.getRegister(R2), self.getFlagC());
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
        }
        // SBC (HL)
        else if (OPcode == 0b10011110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const result = sub8(self.reg_A, try self.ram.read(address), self.getFlagC());
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // SBC n
        else if (OPcode == 0b11011110) {
            const n = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = sub8(self.reg_A, n, self.getFlagC());
            self.reg_A = result.value;
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // CP r
        else if (OP == 0b10 and R1 == 0b111 and R2 != 0b110) {
            const result = sub8(self.reg_A, try self.getRegister(R2), 0);
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
        }
        // CP (HL)
        else if (OPcode == 0b10111110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const result = sub8(self.reg_A, try self.ram.read(address), 0);
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // CP n
        else if (OPcode == 0b11111110) {
            const n = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = sub8(self.reg_A, n, 0);
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 2;
        }
        // INC r
        else if (OP == 0b00 and R1 != 0b110 and R2 == 0b100) {
            const result = add8(try self.getRegister(R1), 0, 1);
            try self.setRegister(R1, result.value);
            self.setFlagZ(result.z);
            self.setFlagN(0);
            self.setFlagH(result.h);
        }
        // INC (HL)
        else if (OPcode == 0b00110100) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = try self.ram.read(address);
            const result = add8(value, 0, 1);
            try self.ram.write(address, result.value);
            self.setFlagZ(result.z);
            self.setFlagN(0);
            self.setFlagH(result.h);
            duration = 3;
        }
        // DEC r
        else if (OP == 0b00 and R1 != 0b110 and R2 == 0b101) {
            const result = sub8(try self.getRegister(R1), 0, 1);
            try self.setRegister(R1, result.value);
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
        }
        // DEC (HL)
        else if (OPcode == 0b00110101) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = try self.ram.read(address);
            const result = sub8(value, 0, 1);
            try self.ram.write(address, result.value);
            self.setFlagZ(result.z);
            self.setFlagN(1);
            self.setFlagH(result.h);
            duration = 3;
        }
        // AND r
        else if (OP == 0b10 and R1 == 0b100 and R2 != 0b110) {
            const value = try self.getRegister(R2);
            const result = self.reg_A & value;
            self.reg_A = result;
            self.setFlagZ(@intFromBool(result == 0));
            self.setFlagN(0);
            self.setFlagH(1);
            self.setFlagC(0);
        }
        // AND (HL)
        else if (OPcode == 0b10100110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = try self.ram.read(address);
            const result = self.reg_A & value;
            self.reg_A = result;
            self.setFlagZ(@intFromBool(result == 0));
            self.setFlagN(0);
            self.setFlagH(1);
            self.setFlagC(0);
            duration = 2;
        }
        // AND n
        else if (OPcode == 0b11100110) {
            const n = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = self.reg_A & n;
            self.reg_A = result;
            self.setFlagZ(@intFromBool(result == 0));
            self.setFlagN(0);
            self.setFlagH(1);
            self.setFlagC(0);
            duration = 2;
        }
        // OR r
        else if (OP == 0b10 and R1 == 0b110 and R2 != 0b110) {
            const value = try self.getRegister(R2);
            const result = self.reg_A | value;
            self.reg_A = result;
            self.setFlagZ(@intFromBool(result == 0));
            self.setFlagN(0);
            self.setFlagH(0);
            self.setFlagC(0);
        }
        // OR (HL)
        else if (OPcode == 0b10110110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = try self.ram.read(address);
            const result = self.reg_A | value;
            self.reg_A = result;
            self.setFlagZ(@intFromBool(result == 0));
            self.setFlagN(0);
            self.setFlagH(0);
            self.setFlagC(0);
            duration = 2;
        }
        // OR n
        else if (OPcode == 0b11110110) {
            const n = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = self.reg_A | n;
            self.reg_A = result;
            self.setFlagZ(@intFromBool(result == 0));
            self.setFlagN(0);
            self.setFlagH(0);
            self.setFlagC(0);
            duration = 2;
        }
        // XOR r
        else if (OP == 0b10 and R1 == 0b101 and R2 != 0b110) {
            const value = try self.getRegister(R2);
            const result = self.reg_A ^ value;
            self.reg_A = result;
            self.setFlagZ(@intFromBool(result == 0));
            self.setFlagN(0);
            self.setFlagH(0);
            self.setFlagC(0);
        }
        // XOR (HL)
        else if (OPcode == 0b10101110) {
            const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            const value = try self.ram.read(address);
            const result = self.reg_A ^ value;
            self.reg_A = result;
            self.setFlagZ(@intFromBool(result == 0));
            self.setFlagN(0);
            self.setFlagH(0);
            self.setFlagC(0);
            duration = 2;
        }
        // XOR n
        else if (OPcode == 0b11101110) {
            const n = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = self.reg_A ^ n;
            self.reg_A = result;
            self.setFlagZ(@intFromBool(result == 0));
            self.setFlagN(0);
            self.setFlagH(0);
            self.setFlagC(0);
            duration = 2;
        }
        // CCF
        else if (OPcode == 0b00111111) {
            self.setFlagN(0);
            self.setFlagH(0);
            self.setFlagC(~self.getFlagC());
        }
        // SCF
        else if (OPcode == 0b00110111) {
            self.setFlagN(0);
            self.setFlagH(0);
            self.setFlagC(1);
        }
        // DAA
        else if (OPcode == 0b00100111) {
            const flagH = self.getFlagH() == 1;
            const flagC = self.getFlagC() == 1;
            const flagN = self.getFlagN() == 1;
            const A = self.reg_A;
            const flag0x06 = flagH or ((A & 0xF) > 9);
            const flag0x60 = flagC or (A > 0x99);

            if (!flagN) {
                // 加算
                if (flag0x06) self.reg_A +%= 0x06;
                if (flag0x60) self.reg_A +%= 0x60;
                self.setFlagC(@intFromBool(flag0x60));
            } else {
                // 減算
                if (flagH) self.reg_A -%= 0x06;
                if (flagC) self.reg_A -%= 0x60;
                self.setFlagC(@intFromBool(flagC));
            }

            self.setFlagH(0);
            self.setFlagZ(@intFromBool(self.reg_A == 0));
        }
        // CPL
        else if (OPcode == 0b00101111) {
            self.reg_A = ~self.reg_A;
            self.setFlagN(1);
            self.setFlagH(1);
        }

        // ------------------------------
        //       16-bit arithmetic
        // ------------------------------

        // INC rr
        else if (OP == 0b00 and R1 & 0b001 == 0b000 and R2 == 0b011) {
            switch (R1) {
                0b000 => {
                    var value = (@as(u16, @intCast(self.reg_B)) << 8) + @as(u16, @intCast(self.reg_C));
                    value +%= 1;
                    self.reg_B = @truncate(value >> 8);
                    self.reg_C = @truncate(value);
                },
                0b010 => {
                    var value = (@as(u16, @intCast(self.reg_D)) << 8) + @as(u16, @intCast(self.reg_E));
                    value +%= 1;
                    self.reg_D = @truncate(value >> 8);
                    self.reg_E = @truncate(value);
                },
                0b100 => {
                    var value = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                    value +%= 1;
                    self.reg_H = @truncate(value >> 8);
                    self.reg_L = @truncate(value);
                },
                0b110 => {
                    self.reg_SP +%= 1;
                },
                else => return error.DecodeFault,
            }
            duration = 2;
        }
        // DEC rr
        else if (OP == 0b00 and R1 & 0b001 == 0b001 and R2 == 0b011) {
            switch (R1) {
                0b001 => {
                    var value = (@as(u16, @intCast(self.reg_B)) << 8) + @as(u16, @intCast(self.reg_C));
                    value -%= 1;
                    self.reg_B = @truncate(value >> 8);
                    self.reg_C = @truncate(value);
                },
                0b011 => {
                    var value = (@as(u16, @intCast(self.reg_D)) << 8) + @as(u16, @intCast(self.reg_E));
                    value -%= 1;
                    self.reg_D = @truncate(value >> 8);
                    self.reg_E = @truncate(value);
                },
                0b101 => {
                    var value = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                    value -%= 1;
                    self.reg_H = @truncate(value >> 8);
                    self.reg_L = @truncate(value);
                },
                0b111 => {
                    self.reg_SP -%= 1;
                },
                else => return error.DecodeFault,
            }
            duration = 2;
        }
        // ADD HL, rr
        else if (OP == 0b00 and R1 & 0b001 == 0b001 and R2 == 0b001) {
            switch (R1) {
                0b001 => {
                    const result_low = add8(self.reg_L, self.reg_C, 0);
                    const result_high = add8(self.reg_H, self.reg_B, result_low.c);
                    self.reg_L = result_low.value;
                    self.reg_H = result_high.value;
                    self.setFlagN(0);
                    self.setFlagH(result_high.h);
                    self.setFlagC(result_high.c);
                },
                0b011 => {
                    const result_low = add8(self.reg_L, self.reg_E, 0);
                    const result_high = add8(self.reg_H, self.reg_D, result_low.c);
                    self.reg_L = result_low.value;
                    self.reg_H = result_high.value;
                    self.setFlagN(0);
                    self.setFlagH(result_high.h);
                    self.setFlagC(result_high.c);
                },
                0b101 => {
                    const result_low = add8(self.reg_L, self.reg_L, 0);
                    const result_high = add8(self.reg_H, self.reg_H, result_low.c);
                    self.reg_L = result_low.value;
                    self.reg_H = result_high.value;
                    self.setFlagN(0);
                    self.setFlagH(result_high.h);
                    self.setFlagC(result_high.c);
                },
                0b111 => {
                    const result_low = add8(self.reg_L, @truncate(self.reg_SP), 0);
                    const result_high = add8(self.reg_H, @truncate(self.reg_SP >> 8), result_low.c);
                    self.reg_L = result_low.value;
                    self.reg_H = result_high.value;
                    self.setFlagN(0);
                    self.setFlagH(result_high.h);
                    self.setFlagC(result_high.c);
                },
                else => return error.DecodeFault,
            }
            duration = 2;
        }
        // ADD SP, e
        else if (OPcode == 0b11101000) {
            const e = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = addRelative(self.reg_SP, e);
            self.reg_SP = result.value;
            self.setFlagZ(0);
            self.setFlagN(0);
            self.setFlagH(result.h);
            self.setFlagC(result.c);
            duration = 4;
        }

        // ------------------------------
        // Rotate, shift, and bit operation
        // ------------------------------

        // RLCA
        else if (OPcode == 0b00000111) {
            self.setFlagC(@truncate(self.reg_A >> 7));
            self.reg_A = (self.reg_A << 1) | (self.reg_A >> 7);
            self.setFlagZ(0);
            self.setFlagN(0);
            self.setFlagH(0);
        }
        // RRCA
        else if (OPcode == 0b00001111) {
            self.setFlagC(@truncate(self.reg_A));
            self.reg_A = (self.reg_A >> 1) | (self.reg_A << 7);
            self.setFlagZ(0);
            self.setFlagN(0);
            self.setFlagH(0);
        }
        // RLA
        else if (OPcode == 0b00010111) {
            const c = self.getFlagC();
            self.setFlagC(@truncate(self.reg_A >> 7));
            self.reg_A = (self.reg_A << 1) | @as(u8, @intCast(c));
            self.setFlagZ(0);
            self.setFlagN(0);
            self.setFlagH(0);
        }
        // RRA
        else if (OPcode == 0b00011111) {
            const c = self.getFlagC();
            self.setFlagC(@truncate(self.reg_A));
            self.reg_A = (self.reg_A >> 1) | (@as(u8, @intCast(c)) << 7);
            self.setFlagZ(0);
            self.setFlagN(0);
            self.setFlagH(0);
        }
        // CB prefix
        else if (OPcode == 0xCB) {
            const CB_OPcode = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const CB_OP: u2 = @intCast((CB_OPcode >> 6) & 0b11);
            const CB_R1: u3 = @intCast((CB_OPcode >> 3) & 0b111);
            const CB_R2: u3 = @intCast(CB_OPcode & 0b111);
            // RLC r
            if (CB_OP == 0b00 and CB_R1 == 0b000 and CB_R2 != 0b110) {
                const value = try self.getRegister(CB_R2);
                self.setFlagC(@truncate(value >> 7));
                const result = (value << 1) | (value >> 7);
                try self.setRegister(CB_R2, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 2;
            }
            // RLC (HL)
            else if (CB_OPcode == 0b00000110) {
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                self.setFlagC(@truncate(value >> 7));
                const result = (value << 1) | (value >> 7);
                try self.ram.write(address, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 4;
            }
            // RRC r
            else if (CB_OP == 0b00 and CB_R1 == 0b001 and CB_R2 != 0b110) {
                const value = try self.getRegister(CB_R2);
                self.setFlagC(@truncate(value));
                const result = (value >> 1) | (value << 7);
                try self.setRegister(CB_R2, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 2;
            }
            // RRC (HL)
            else if (CB_OPcode == 0b00001110) {
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                self.setFlagC(@truncate(value));
                const result = (value >> 1) | (value << 7);
                try self.ram.write(address, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 4;
            }
            // RL r
            else if (CB_OP == 0b00 and CB_R1 == 0b010 and CB_R2 != 0b110) {
                const c = self.getFlagC();
                const value = try self.getRegister(CB_R2);
                self.setFlagC(@truncate(value >> 7));
                const result = (value << 1) | @as(u8, @intCast(c));
                try self.setRegister(CB_R2, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 2;
            }
            // RL (HL)
            else if (CB_OPcode == 0b00010110) {
                const c = self.getFlagC();
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                self.setFlagC(@truncate(value >> 7));
                const result = (value << 1) | @as(u8, @intCast(c));
                try self.ram.write(address, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 4;
            }
            // RR r
            else if (CB_OP == 0b00 and CB_R1 == 0b011 and CB_R2 != 0b110) {
                const c = self.getFlagC();
                const value = try self.getRegister(CB_R2);
                self.setFlagC(@truncate(value));
                const result = (value >> 1) | (@as(u8, @intCast(c)) << 7);
                try self.setRegister(CB_R2, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 2;
            }
            // RR (HL)
            else if (CB_OPcode == 0b00011110) {
                const c = self.getFlagC();
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                self.setFlagC(@truncate(value));
                const result = (value >> 1) | (@as(u8, @intCast(c)) << 7);
                try self.ram.write(address, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 4;
            }
            // SLA r
            else if (CB_OP == 0b00 and CB_R1 == 0b100 and CB_R2 != 0b110) {
                const value = try self.getRegister(CB_R2);
                self.setFlagC(@truncate(value >> 7));
                const result = value << 1;
                try self.setRegister(CB_R2, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 2;
            }
            // SLA (HL)
            else if (CB_OPcode == 0b00100110) {
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                self.setFlagC(@truncate(value >> 7));
                const result = value << 1;
                try self.ram.write(address, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 4;
            }
            // SRA r
            else if (CB_OP == 0b00 and CB_R1 == 0b101 and CB_R2 != 0b110) {
                const value = try self.getRegister(CB_R2);
                self.setFlagC(@truncate(value));
                const result = (value >> 1) | (value & 0b1000_0000);
                try self.setRegister(CB_R2, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 2;
            }
            // SRA (HL)
            else if (CB_OPcode == 0b00101110) {
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                self.setFlagC(@truncate(value));
                const result = (value >> 1) | (value & 0b1000_0000);
                try self.ram.write(address, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 4;
            }
            // SWAP r
            else if (CB_OP == 0b00 and CB_R1 == 0b110 and CB_R2 != 0b110) {
                const value = try self.getRegister(CB_R2);
                const result = (value >> 4) | (value << 4);
                try self.setRegister(CB_R2, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                self.setFlagC(0);
                duration = 2;
            }
            // SWAP (HL)
            else if (CB_OPcode == 0b00110110) {
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                const result = (value >> 4) | (value << 4);
                try self.ram.write(address, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                self.setFlagC(0);
                duration = 4;
            }
            // SRL r
            else if (CB_OP == 0b00 and CB_R1 == 0b111 and CB_R2 != 0b110) {
                const value = try self.getRegister(CB_R2);
                self.setFlagC(@truncate(value));
                const result = value >> 1;
                try self.setRegister(CB_R2, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 2;
            }
            // SRL (HL)
            else if (CB_OPcode == 0b00111110) {
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                self.setFlagC(@truncate(value));
                const result = value >> 1;
                try self.ram.write(address, result);
                self.setFlagZ(@intFromBool(result == 0));
                self.setFlagN(0);
                self.setFlagH(0);
                duration = 4;
            }
            // BIT b, r
            else if (CB_OP == 0b01 and CB_R2 != 0b110) {
                const value = try self.getRegister(CB_R2);
                self.setFlagZ(@truncate(~value >> CB_R1));
                self.setFlagN(0);
                self.setFlagH(1);
                duration = 2;
            }
            // BIT b, (HL)
            else if (CB_OP == 0b01 and CB_R2 == 0b110) {
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                self.setFlagZ(@truncate(~value >> CB_R1));
                self.setFlagN(0);
                self.setFlagH(1);
                duration = 3;
            }
            // RES b, r
            else if (CB_OP == 0b10 and CB_R2 != 0b110) {
                const value = try self.getRegister(CB_R2);
                const result = value & ~(@as(u8, 1) << @intCast(CB_R1));
                try self.setRegister(CB_R2, result);
                duration = 2;
            }
            // RES b, (HL)
            else if (CB_OP == 0b10 and CB_R2 == 0b110) {
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                const result = value & ~(@as(u8, 1) << @intCast(CB_R1));
                try self.ram.write(address, result);
                duration = 4;
            }
            // SET b, r
            else if (CB_OP == 0b11 and CB_R2 != 0b110) {
                const value = try self.getRegister(CB_R2);
                const result = value | (@as(u8, 1) << @intCast(CB_R1));
                try self.setRegister(CB_R2, result);
                duration = 2;
            }
            // SET b, (HL)
            else if (CB_OP == 0b11 and CB_R2 == 0b110) {
                const address = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
                const value = try self.ram.read(address);
                const result = value | (@as(u8, 1) << @intCast(CB_R1));
                try self.ram.write(address, result);
                duration = 4;
            }
        }

        // ------------------------------
        //         Control flow
        // ------------------------------

        // JP nn
        else if (OPcode == 0b11000011) {
            const value_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const value_high = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const value = (@as(u16, @intCast(value_high)) << 8) + @as(u16, @intCast(value_low));
            self.reg_PC = value;
            duration = 4;
        }
        // JP HL
        else if (OPcode == 0b11101001) {
            const value = (@as(u16, @intCast(self.reg_H)) << 8) + @as(u16, @intCast(self.reg_L));
            self.reg_PC = value;
            duration = 1;
        }
        // JP cc,nn
        else if (OP == 0b11 and (R1 & 0b100) == 0b000 and R2 == 0b010) {
            const value_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const value_high = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const value = (@as(u16, @intCast(value_high)) << 8) + @as(u16, @intCast(value_low));
            const condition = switch (R1) {
                0b000 => ~self.getFlagZ(),
                0b001 => self.getFlagZ(),
                0b010 => ~self.getFlagC(),
                0b011 => self.getFlagC(),
                else => return error.DecodeFault,
            };
            if (condition == 1) {
                self.reg_PC = value;
                duration = 4;
            } else {
                duration = 3;
            }
        }
        // JR e
        else if (OPcode == 0b00011000) {
            const e = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = addRelative(self.reg_PC, e);
            self.reg_PC = result.value;
            duration = 3;
        }
        // JR cc, e
        else if (OP == 0b00 and (R1 & 0b100) == 0b100 and R2 == 0b000) {
            const e = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const result = addRelative(self.reg_PC, e);
            const condition = switch (R1) {
                0b100 => ~self.getFlagZ(),
                0b101 => self.getFlagZ(),
                0b110 => ~self.getFlagC(),
                0b111 => self.getFlagC(),
                else => return error.DecodeFault,
            };
            if (condition == 1) {
                self.reg_PC = result.value;
                duration = 3;
            } else {
                duration = 2;
            }
        }
        // CALL nn
        else if (OPcode == 0b11001101) {
            const value_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const value_high = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const value = (@as(u16, @intCast(value_high)) << 8) + @as(u16, @intCast(value_low));
            self.reg_SP -= 1;
            try self.ram.write(self.reg_SP, @truncate(self.reg_PC >> 8));
            self.reg_SP -= 1;
            try self.ram.write(self.reg_SP, @truncate(self.reg_PC));
            self.reg_PC = value;
            duration = 6;
        }
        // CALL cc, nn
        else if (OP == 0b11 and (R1 & 0b100) == 0b000 and R2 == 0b100) {
            const value_low = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const value_high = try self.ram.read(self.reg_PC);
            self.reg_PC += 1;
            const value = (@as(u16, @intCast(value_high)) << 8) + @as(u16, @intCast(value_low));
            const condition = switch (R1) {
                0b000 => ~self.getFlagZ(),
                0b001 => self.getFlagZ(),
                0b010 => ~self.getFlagC(),
                0b011 => self.getFlagC(),
                else => return error.DecodeFault,
            };
            if (condition == 1) {
                self.reg_SP -= 1;
                try self.ram.write(self.reg_SP, @truncate(self.reg_PC >> 8));
                self.reg_SP -= 1;
                try self.ram.write(self.reg_SP, @truncate(self.reg_PC));
                self.reg_PC = value;
                duration = 6;
            } else {
                duration = 3;
            }
        }
        // RET
        else if (OPcode == 0b11001001) {
            const value_low = try self.ram.read(self.reg_SP);
            self.reg_SP += 1;
            const value_high = try self.ram.read(self.reg_SP);
            self.reg_SP += 1;
            self.reg_PC = (@as(u16, @intCast(value_high)) << 8) + @as(u16, @intCast(value_low));
            duration = 4;
        }
        // RET cc
        else if (OP == 0b11 and (R1 & 0b100) == 0b000 and R2 == 0b000) {
            const condition = switch (R1) {
                0b000 => ~self.getFlagZ(),
                0b001 => self.getFlagZ(),
                0b010 => ~self.getFlagC(),
                0b011 => self.getFlagC(),
                else => return error.DecodeFault,
            };
            if (condition == 1) {
                const value_low = try self.ram.read(self.reg_SP);
                self.reg_SP += 1;
                const value_high = try self.ram.read(self.reg_SP);
                self.reg_SP += 1;
                self.reg_PC = (@as(u16, @intCast(value_high)) << 8) + @as(u16, @intCast(value_low));
                duration = 5;
            } else {
                duration = 2;
            }
        }
        // RETI
        else if (OPcode == 0b11011001) {
            const value_low = try self.ram.read(self.reg_SP);
            self.reg_SP += 1;
            const value_high = try self.ram.read(self.reg_SP);
            self.reg_SP += 1;
            self.reg_PC = (@as(u16, @intCast(value_high)) << 8) + @as(u16, @intCast(value_low));
            self.flag_IME = true;
            duration = 4;
        }
        // RST n
        else if (OP == 0b11 and R2 == 0b111) {
            self.reg_SP -= 1;
            try self.ram.write(self.reg_SP, @truncate(self.reg_PC >> 8));
            self.reg_SP -= 1;
            try self.ram.write(self.reg_SP, @truncate(self.reg_PC));
            self.reg_PC = switch (R1) {
                0b000 => 0x0000,
                0b001 => 0x0008,
                0b010 => 0x0010,
                0b011 => 0x0018,
                0b100 => 0x0020,
                0b101 => 0x0028,
                0b110 => 0x0030,
                0b111 => 0x0038,
            };
            duration = 4;
        }

        // ------------------------------
        //         Miscellaneous
        // ------------------------------

        // HALT
        else if (OPcode == 0x76) {
            const IE = try self.ram.read(INDEX.IE);
            const IF = try self.ram.read(INDEX.IF);
            const hasInterrupt = ((IE & IF) != 0);
            if (self.flag_IME) {
                duration = -1;
            } else if (!hasInterrupt) {
                duration = -2;
            } else {
                hasHALTBug = true;
            }
        }
        // STOP
        else if (OPcode == 0x10) {
            duration = -3;
        }
        // DI
        else if (OPcode == 0xF3) {
            self.flag_IME = false;
        }
        // EI
        else if (OPcode == 0xFB) {
            hasEI = true;
        }
        // NOP
        else if (OPcode == 0x00 or OPcode == 0xDD) {}

        // デコード失敗
        else {
            std.debug.print("{b}\n", .{OPcode});
            return error.UnknownInstruction;
        }

        return duration;
    }

    fn setRegister(self: *CPU, r8: u3, value: u8) !void {
        switch (r8) {
            0b000 => self.reg_B = value,
            0b001 => self.reg_C = value,
            0b010 => self.reg_D = value,
            0b011 => self.reg_E = value,
            0b100 => self.reg_H = value,
            0b101 => self.reg_L = value,
            0b111 => self.reg_A = value,
            else => return error.InvalidRegister,
        }
    }

    fn getRegister(self: *CPU, r8: u3) !u8 {
        return switch (r8) {
            0b000 => self.reg_B,
            0b001 => self.reg_C,
            0b010 => self.reg_D,
            0b011 => self.reg_E,
            0b100 => self.reg_H,
            0b101 => self.reg_L,
            0b111 => self.reg_A,
            else => error.InvalidRegister,
        };
    }

    fn setFlagZ(self: *CPU, value: u1) void {
        const MASK: u8 = 0b1000_0000;
        self.reg_F = (self.reg_F & ~MASK) | (@as(u8, value) << 7);
    }

    fn setFlagN(self: *CPU, value: u1) void {
        const MASK: u8 = 0b0100_0000;
        self.reg_F = (self.reg_F & ~MASK) | (@as(u8, value) << 6);
    }

    fn setFlagH(self: *CPU, value: u1) void {
        const MASK: u8 = 0b0010_0000;
        self.reg_F = (self.reg_F & ~MASK) | (@as(u8, value) << 5);
    }

    fn setFlagC(self: *CPU, value: u1) void {
        const MASK: u8 = 0b0001_0000;
        self.reg_F = (self.reg_F & ~MASK) | (@as(u8, value) << 4);
    }

    fn getFlagZ(self: *CPU) u1 {
        const MASK: u8 = 0b1000_0000;
        return @truncate((self.reg_F & MASK) >> 7);
    }

    fn getFlagN(self: *CPU) u1 {
        const MASK: u8 = 0b0100_0000;
        return @truncate((self.reg_F & MASK) >> 6);
    }

    fn getFlagH(self: *CPU) u1 {
        const MASK: u8 = 0b0010_0000;
        return @truncate((self.reg_F & MASK) >> 5);
    }

    fn getFlagC(self: *CPU) u1 {
        const MASK: u8 = 0b0001_0000;
        return @truncate((self.reg_F & MASK) >> 4);
    }

    fn addRelative(base: u16, offset: u8) struct { value: u16, h: u1, c: u1 } {
        const signed_offset: i8 = @bitCast(offset);

        const result: u16 = base +% @as(u16, @bitCast(@as(i16, signed_offset)));

        const low: u8 = @truncate(base);
        const r = @addWithOverflow(low, offset);

        const half_carry: u1 =
            @intFromBool(((low ^ offset ^ r[0]) & 0x10) != 0);

        return .{
            .value = result,
            .h = half_carry,
            .c = r[1],
        };
    }

    fn add8(a: u8, b: u8, c: u1) struct { value: u8, z: u1, h: u1, c: u1 } {
        const r1 = @addWithOverflow(a, b);
        const r2 = @addWithOverflow(r1[0], @as(u8, @intCast(c)));

        return .{
            .value = r2[0],
            .z = @intFromBool(r2[0] == 0),
            .h = @intFromBool(((a & 0x0F) + (b & 0x0F) + @as(u8, @intCast(c))) > 0x0F),
            .c = r1[1] | r2[1],
        };
    }

    fn sub8(a: u8, b: u8, c: u1) struct { value: u8, z: u1, h: u1, c: u1 } {
        const r1 = @subWithOverflow(a, b);
        const r2 = @subWithOverflow(r1[0], @as(u8, @intCast(c)));

        return .{
            .value = r2[0],
            .z = @intFromBool(r2[0] == 0),
            .h = @intFromBool((a & 0x0F) < (b & 0x0F) + @as(u8, @intCast(c))),
            .c = r1[1] | r2[1],
        };
    }
};
