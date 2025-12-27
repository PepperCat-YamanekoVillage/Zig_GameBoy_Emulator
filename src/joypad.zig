const std = @import("std");
const Input = @import("key").Input;
const Key = @import("key").Key;
const RAM = @import("ram.zig").RAM;
const INDEX = @import("ram.zig").INDEX;

const LIFE = 10;

pub const Joypad = struct {
    input: Input,
    allocator: std.mem.Allocator,
    ram: *RAM,

    isA: bool,
    isB: bool,
    isStart: bool,
    isSelect: bool,
    isRight: bool,
    isLeft: bool,
    isUp: bool,
    isDown: bool,

    pub fn init(ram: *RAM) Joypad {
        return .{
            .input = Input.init(),
            .allocator = std.heap.page_allocator,
            .ram = ram,

            .isA = false,
            .isB = false,
            .isStart = false,
            .isSelect = false,
            .isRight = false,
            .isLeft = false,
            .isUp = false,
            .isDown = false,
        };
    }

    pub fn update(self: *Joypad) !void {
        const keys = try self.input.readWithTTL(LIFE, &self.allocator);
        defer self.allocator.free(keys);

        self.isB = false;
        self.isA = false;
        self.isSelect = false;
        self.isStart = false;
        self.isRight = false;
        self.isLeft = false;
        self.isUp = false;
        self.isDown = false;

        for (keys) |ikey| {
            switch (ikey) {
                Key.z => self.isB = true,
                Key.x => self.isA = true,
                Key.n => self.isSelect = true,
                Key.m => self.isStart = true,
                Key.arrow_right => self.isRight = true,
                Key.arrow_left => self.isLeft = true,
                Key.arrow_up => self.isUp = true,
                Key.arrow_down => self.isDown = true,
                else => continue,
            }
            const int = try self.ram.internallyRead(INDEX.IF);
            try self.ram.internallyWrite(INDEX.IF, int | 0b00010000);
        }

        self.input.incTTL();
    }
};
