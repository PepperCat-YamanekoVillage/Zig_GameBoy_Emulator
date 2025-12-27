const std = @import("std");
const RAM = @import("ram.zig").RAM;
const INDEX = @import("ram.zig").INDEX;

const DIV_SHIFTER = 6;
const TIMA_0_SHIFTER = 8;
const TIMA_1_SHIFTER = 2;
const TIMA_2_SHIFTER = 4;
const TIMA_3_SHIFTER = 6;

pub const Timer = struct {
    counter: u16,

    ram: *RAM,

    pub fn init(ram: *RAM) Timer {
        return .{
            .counter = 0,
            .ram = ram,
        };
    }

    pub fn tick(self: *Timer, hasStopped: bool) !void {
        if (hasStopped) {
            try self.ram.write(INDEX.DIV, 0);
            return;
        }
        const counter_prev: u16 = self.counter;
        self.counter +%= 1;
        if (counter_prev >> DIV_SHIFTER != self.counter >> DIV_SHIFTER) {
            try self.ram.internallyWrite(INDEX.DIV, @truncate(self.counter >> DIV_SHIFTER));
        }

        const tac = try self.ram.read(INDEX.TAC);
        if ((tac & 0b00000100) == 0) return;

        // TIMA is valid
        var tima_shifter: u4 = undefined;
        switch (tac & 0b00000011) {
            0 => tima_shifter = TIMA_0_SHIFTER,
            1 => tima_shifter = TIMA_1_SHIFTER,
            2 => tima_shifter = TIMA_2_SHIFTER,
            3 => tima_shifter = TIMA_3_SHIFTER,
            else => return error.DecodeError,
        }

        if (counter_prev >> tima_shifter != self.counter >> tima_shifter) {
            const tima = try self.ram.read(INDEX.TIMA);
            const result = @addWithOverflow(tima, 1);
            if (result[1] != 0) {
                // Overflow
                const int = try self.ram.read(INDEX.IF);
                const tma = try self.ram.read(INDEX.TMA);
                try self.ram.internallyWrite(INDEX.TIMA, tma);
                try self.ram.write(INDEX.IF, int | 0b00000100);
            } else {
                try self.ram.internallyWrite(INDEX.TIMA, result[0]);
            }
        }
    }
};
