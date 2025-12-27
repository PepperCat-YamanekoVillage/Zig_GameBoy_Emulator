const std = @import("std");
const Audio = @import("audio").Audio;
const BUFFER_LENGTH = @import("audio").BUFFER_LENGTH;
const RAM = @import("ram.zig").RAM;
const INDEX = @import("ram.zig").INDEX;

const CHANNELS = 4;
const SAMPLE_RATE = 44100.0;

const GENERATE_LENGTH = 367;
const GENERATE_LEAP_STEP = 2;

const OUTPUT_UNIT = 256;

/// 1MiHz/44.1k
const MACHINE_CLOCK_MI_SAMPLING = 24;

const VOLUME_FACTOR = 200.0;

pub const APU = struct {
    audio: Audio,
    shouldInitCH1: bool,
    shouldInitCH2: bool,
    shouldInitCH3: bool,
    shouldInitCH4: bool,

    ram: *RAM,

    pub fn init(ram: *RAM) APU {
        return .{
            .audio = Audio.init(),
            .shouldInitCH1 = true,
            .shouldInitCH2 = true,
            .shouldInitCH3 = true,
            .shouldInitCH4 = true,
            .ram = ram,
        };
    }

    var count: u8 = 0;

    pub fn update(self: *APU) !void {
        const NR50 = try self.ram.internallyRead(INDEX.NR50);
        const NR51 = try self.ram.internallyRead(INDEX.NR51);
        const NR52 = try self.ram.internallyRead(INDEX.NR52);
        const NR30 = try self.ram.internallyRead(INDEX.NR30);
        var isCH1Valid = true;
        var isCH2Valid = true;
        var isCH3Valid = true;
        var isCH4Valid = true;
        if (NR50 & 0b1000_1000 == 0) {
            isCH1Valid = false;
            isCH2Valid = false;
            isCH3Valid = false;
            isCH4Valid = false;
        }
        if (NR51 & 0b0001_0001 == 0) isCH1Valid = false;
        if (NR51 & 0b0010_0010 == 0) isCH2Valid = false;
        if (NR51 & 0b0100_0100 == 0) isCH3Valid = false;
        if (NR51 & 0b1000_1000 == 0) isCH4Valid = false;
        if (NR52 & 0b1000_0000 == 0) {
            isCH1Valid = false;
            isCH2Valid = false;
            isCH3Valid = false;
            isCH4Valid = false;
        }

        if (NR30 & 0b1000_0000 == 0) isCH3Valid = false;

        const volume_factor: f32 = VOLUME_FACTOR * @as(f32, @floatFromInt((NR50 & 0x7) + ((NR50 & 0x70) >> 4))) / 14.0;

        var length: usize = GENERATE_LENGTH;
        if (count == GENERATE_LEAP_STEP - 1) {
            length += 1;
            count = 0;
        } else {
            count += 1;
        }

        for (0..length) |i| {
            const index = (self.audio.write_head + i) % BUFFER_LENGTH;
            self.audio.buffer[index] = 0;
        }

        if (isCH1Valid) {
            try self.updateCH1(length, volume_factor);
        } else {
            self.shouldInitCH1 = true;
            mframe_ch1 +%= @truncate(length * MACHINE_CLOCK_MI_SAMPLING);
        }

        if (isCH2Valid) {
            try self.updateCH2(length, volume_factor);
        } else {
            self.shouldInitCH2 = true;
            mframe_ch2 +%= @truncate(length * MACHINE_CLOCK_MI_SAMPLING);
        }

        if (isCH3Valid) {
            try self.updateCH3(length, volume_factor);
        } else {
            self.shouldInitCH3 = true;
            mframe_ch3 +%= @truncate(length * MACHINE_CLOCK_MI_SAMPLING);
        }

        if (isCH4Valid) {
            try self.updateCH4(length, volume_factor);
        } else {
            self.shouldInitCH4 = true;
            mframe_ch4 +%= @truncate(length * MACHINE_CLOCK_MI_SAMPLING);
        }

        self.audio.write_head = (self.audio.write_head + length) % BUFFER_LENGTH;
        const n = @rem(self.audio.write_head + BUFFER_LENGTH - self.audio.out_head, BUFFER_LENGTH) / OUTPUT_UNIT;
        try self.audio.update(n * OUTPUT_UNIT);
    }

    var state_ch1 = CH12State{
        .wave_position_inc_timer = 0,
        .wave_position_inc_shadow_timer = 0,
        .wave_position_inc_count = 0,
        .wave_position = 0,
        .volume = 0,
        .length_count = 0,
        .sweep_count = 0,
        .envelope_count = 0,
        .valid = false,
    };

    var mframe_ch1: u14 = 0;

    fn updateCH1(self: *APU, length: usize, volume_factor: f32) !void {
        const NR10 = try self.ram.internallyRead(INDEX.NR10);
        const NR11 = try self.ram.internallyRead(INDEX.NR11);
        const NR12 = try self.ram.internallyRead(INDEX.NR12);
        const NR13 = try self.ram.internallyRead(INDEX.NR13);
        const NR14 = try self.ram.internallyRead(INDEX.NR14);

        if (self.shouldInitCH1) {
            self.shouldInitCH1 = false;
            state_ch1.wave_position_inc_timer = 2048 - ((@as(u16, NR14 & 0x7) << 8) | @as(u16, NR13));
            state_ch1.wave_position_inc_shadow_timer = state_ch1.wave_position_inc_timer;
            state_ch1.wave_position_inc_count = 0;
            state_ch1.wave_position = 0;
            state_ch1.volume = @truncate(NR12 >> 4);
            state_ch1.length_count = 64 -% NR11 & 0b0011_1111;
            state_ch1.sweep_count = 0;
            state_ch1.envelope_count = 0;
            state_ch1.valid = true;
        }

        for (0..length) |i| {
            var value: f32 = 0;
            for (0..MACHINE_CLOCK_MI_SAMPLING) |_| {
                if (state_ch1.valid) {
                    value += pulseValue(@truncate(NR11 >> 6), state_ch1.wave_position);

                    state_ch1.wave_position_inc_count += 1;
                    if (state_ch1.wave_position_inc_count >= state_ch1.wave_position_inc_timer) {
                        state_ch1.wave_position_inc_count = 0;
                        state_ch1.wave_position_inc_timer = state_ch1.wave_position_inc_shadow_timer;
                        state_ch1.wave_position +%= 1;
                    }

                    // Length timer
                    if (NR14 & 0b0100_0000 != 0 and mframe_ch1 & 0x07FF == 0x07FF) {
                        if (state_ch1.length_count > 0) state_ch1.length_count -= 1;
                        if (state_ch1.length_count == 0) state_ch1.valid = false;
                    }

                    // Sweep timer
                    if (mframe_ch1 & 0x1FFF == 0x17FF and NR10 & 0b0111_0000 != 0) {
                        const shift: u4 = @truncate(NR10 & 0x7);
                        if (state_ch1.sweep_count + 1 >= (NR10 >> 4) & 0x7 and shift != 0) {
                            var freq: u16 = 2048 - state_ch1.wave_position_inc_shadow_timer;
                            const delta: u16 = freq >> shift;
                            if (NR10 & 0b0000_1000 == 0) {
                                freq += delta;
                            } else {
                                freq -= delta;
                            }
                            if (freq > 2047) {
                                // CH1の無効化
                                state_ch1.valid = false;
                            } else {
                                state_ch1.wave_position_inc_shadow_timer = 2048 - freq;
                            }
                            state_ch1.sweep_count = 0;
                        } else {
                            state_ch1.sweep_count += 1;
                        }
                    }

                    // VolEnv timer
                    if (mframe_ch1 == 0x3FFF and NR12 & 0x7 != 0) {
                        if (state_ch1.envelope_count + 1 >= (NR12 & 0x7)) {
                            if (NR12 & 0b0000_1000 == 0) {
                                if (state_ch1.volume > 0) state_ch1.volume -= 1;
                            } else {
                                if (state_ch1.volume < 15) state_ch1.volume += 1;
                            }
                            state_ch1.envelope_count = 0;
                        } else {
                            state_ch1.envelope_count += 1;
                        }
                    }
                }
                mframe_ch1 +%= 1;
            }
            const index = (self.audio.write_head + i) % BUFFER_LENGTH;
            self.audio.buffer[index] += @intFromFloat((value * @as(f32, @floatFromInt(state_ch1.volume)) * volume_factor) / MACHINE_CLOCK_MI_SAMPLING);
        }
    }

    var state_ch2 = CH12State{
        .wave_position_inc_timer = 0,
        .wave_position_inc_shadow_timer = 0,
        .wave_position_inc_count = 0,
        .wave_position = 0,
        .volume = 0,
        .length_count = 0,
        .sweep_count = 0,
        .envelope_count = 0,
        .valid = false,
    };

    var mframe_ch2: u14 = 0;

    fn updateCH2(self: *APU, length: usize, volume_factor: f32) !void {
        const NR21 = try self.ram.internallyRead(INDEX.NR21);
        const NR22 = try self.ram.internallyRead(INDEX.NR22);
        const NR23 = try self.ram.internallyRead(INDEX.NR23);
        const NR24 = try self.ram.internallyRead(INDEX.NR24);

        if (self.shouldInitCH2) {
            self.shouldInitCH2 = false;
            state_ch2.wave_position_inc_timer = 2048 - ((@as(u16, NR24 & 0x7) << 8) | @as(u16, NR23));
            state_ch2.wave_position_inc_shadow_timer = state_ch2.wave_position_inc_timer;
            state_ch2.wave_position_inc_count = 0;
            state_ch2.wave_position = 0;
            state_ch2.volume = @truncate(NR22 >> 4);
            state_ch2.length_count = 64 -% NR21 & 0b0011_1111;
            state_ch2.sweep_count = 0;
            state_ch2.envelope_count = 0;
            state_ch2.valid = true;
        }

        for (0..length) |i| {
            var value: f32 = 0;
            for (0..MACHINE_CLOCK_MI_SAMPLING) |_| {
                if (state_ch2.valid) {
                    value += pulseValue(@truncate(NR21 >> 6), state_ch2.wave_position);

                    state_ch2.wave_position_inc_count += 1;
                    if (state_ch2.wave_position_inc_count >= state_ch2.wave_position_inc_timer) {
                        state_ch2.wave_position_inc_count = 0;
                        state_ch2.wave_position_inc_timer = state_ch2.wave_position_inc_shadow_timer;
                        state_ch2.wave_position +%= 1;
                    }

                    // Length timer
                    if (NR24 & 0b0100_0000 != 0 and mframe_ch2 & 0x07FF == 0x07FF) {
                        if (state_ch2.length_count > 0) state_ch2.length_count -= 1;
                        if (state_ch2.length_count == 0) state_ch2.valid = false;
                    }

                    // VolEnv timer
                    if (mframe_ch2 == 0x3FFF and NR22 & 0x7 != 0) {
                        if (state_ch2.envelope_count + 1 >= (NR22 & 0x7)) {
                            if (NR22 & 0b0000_1000 == 0) {
                                if (state_ch2.volume > 0) state_ch2.volume -= 1;
                            } else {
                                if (state_ch2.volume < 15) state_ch2.volume += 1;
                            }
                            state_ch2.envelope_count = 0;
                        } else {
                            state_ch2.envelope_count += 1;
                        }
                    }
                }
                mframe_ch2 +%= 1;
            }
            const index = (self.audio.write_head + i) % BUFFER_LENGTH;
            self.audio.buffer[index] += @intFromFloat((value * @as(f32, @floatFromInt(state_ch2.volume)) * volume_factor) / MACHINE_CLOCK_MI_SAMPLING);
        }
    }

    fn pulseValue(duty: u2, position: u3) f32 {
        const wave: u8 = switch (duty) {
            0 => 0b0000_0001,
            1 => 0b0000_0011,
            2 => 0b0000_1111,
            3 => 0b1111_1100,
        };
        if ((wave >> position) & 1 != 0) {
            return 1.0;
        } else {
            return -1.0;
        }
    }

    var state_ch3 = CH3State{
        .wave_position_inc_timer = 0,
        .wave_position_inc_count = 0,
        .wave_position = 0,
        .volume_shift = 0,
        .length_count = 0,
        .valid = false,
    };

    var mframe_ch3: u14 = 0;

    fn updateCH3(self: *APU, length: usize, volume_factor: f32) !void {
        const NR31 = try self.ram.internallyRead(INDEX.NR31);
        const NR32 = try self.ram.internallyRead(INDEX.NR32);
        const NR33 = try self.ram.internallyRead(INDEX.NR33);
        const NR34 = try self.ram.internallyRead(INDEX.NR34);

        var wave = [_]u8{0} ** (16);
        for (INDEX.CH3_START..INDEX.CH3_END + 1, 0..) |index, i| {
            wave[i] = try self.ram.internallyRead(@as(u16, @truncate(index)));
        }

        if (self.shouldInitCH3) {
            self.shouldInitCH3 = false;
            state_ch3.wave_position_inc_timer = (2048 - ((@as(u16, NR34 & 0x7) << 8) | @as(u16, NR33))) / 2;
            state_ch3.wave_position_inc_count = 0;
            state_ch3.wave_position = 0;
            state_ch3.volume_shift = switch (@as(u2, @truncate(NR32 >> 5))) {
                0 => 4,
                1 => 0,
                2 => 1,
                3 => 2,
            };
            state_ch3.length_count = 0 -% NR31;
            state_ch3.valid = true;
        }

        for (0..length) |i| {
            var value: f32 = 0;
            for (0..MACHINE_CLOCK_MI_SAMPLING) |_| {
                if (state_ch3.valid) {
                    const byte = wave[state_ch3.wave_position / 2];
                    const sample = if (state_ch3.wave_position & 1 == 0) byte >> 4 else byte & 0xF;
                    value += @as(f32, @floatFromInt(sample >> state_ch3.volume_shift)) - 7.5;

                    state_ch3.wave_position_inc_count += 1;
                    if (state_ch3.wave_position_inc_count >= state_ch3.wave_position_inc_timer) {
                        state_ch3.wave_position_inc_count = 0;
                        state_ch3.wave_position_inc_timer = (2048 - ((@as(u16, NR34 & 0x7) << 8) | @as(u16, NR33))) / 2;
                        state_ch3.wave_position +%= 1;
                    }

                    // Length timer
                    if (NR34 & 0b0100_0000 != 0 and mframe_ch3 & 0x07FF == 0x07FF) {
                        if (state_ch3.length_count > 0) state_ch3.length_count -= 1;
                        if (state_ch3.length_count == 0) state_ch3.valid = false;
                    }
                }
                mframe_ch3 +%= 1;
            }
            const index = (self.audio.write_head + i) % BUFFER_LENGTH;
            self.audio.buffer[index] += @intFromFloat((value * volume_factor) / MACHINE_CLOCK_MI_SAMPLING);
        }
    }

    var state_ch4 = CH4State{
        .wave_renew_timer = 0,
        .wave_renew_count = 0,
        .volume = 0,
        .length_count = 0,
        .envelope_count = 0,
        .valid = false,
        .LFSR = 0xFFFF,
    };

    var mframe_ch4: u14 = 0;

    fn updateCH4(self: *APU, length: usize, volume_factor: f32) !void {
        const NR41 = try self.ram.internallyRead(INDEX.NR41);
        const NR42 = try self.ram.internallyRead(INDEX.NR42);
        const NR43 = try self.ram.internallyRead(INDEX.NR43);
        const NR44 = try self.ram.internallyRead(INDEX.NR44);

        if (self.shouldInitCH4) {
            const r: u16 = if (NR43 & 0x7 == 0) 1 else @as(u16, NR43 & 0x7) * 2;
            const s: u4 = @truncate(NR43 >> 4);

            self.shouldInitCH4 = false;
            state_ch4.wave_renew_timer = (4 * r) << s;
            state_ch4.wave_renew_count = 0;
            state_ch4.volume = @truncate(NR42 >> 4);
            state_ch4.length_count = 64 -% NR41 & 0b0011_1111;
            state_ch4.envelope_count = 0;
            state_ch4.valid = true;
            state_ch4.LFSR = 0xFFFF;
        }

        for (0..length) |i| {
            var value: f32 = 0;
            for (0..MACHINE_CLOCK_MI_SAMPLING) |_| {
                if (state_ch4.valid) {
                    value += if ((~state_ch4.LFSR & 1) != 0) 1.0 else -1.0;

                    state_ch4.wave_renew_count += 1;
                    if (state_ch4.wave_renew_count >= state_ch4.wave_renew_timer) {
                        state_ch4.wave_renew_count = 0;

                        const r: u16 = if (NR43 & 0x7 == 0) 1 else @as(u16, NR43 & 0x7) * 2;
                        const s: u4 = @truncate(NR43 >> 4);
                        state_ch4.wave_renew_timer = (4 * r) << s;

                        // Update LFSR
                        const xor_result = (state_ch4.LFSR & 1) ^ ((state_ch4.LFSR & 2) >> 1);
                        state_ch4.LFSR = (state_ch4.LFSR >> 1) | (xor_result << 14);
                        if (NR43 & 0b0000_1000 != 0) {
                            state_ch4.LFSR &= ~(@as(u16, 1) << 6);
                            state_ch4.LFSR |= xor_result << 6;
                        }
                    }

                    // Length timer
                    if (NR44 & 0b0100_0000 != 0 and mframe_ch4 & 0x07FF == 0x07FF) {
                        if (state_ch4.length_count > 0) state_ch4.length_count -= 1;
                        if (state_ch4.length_count == 0) state_ch4.valid = false;
                    }

                    // VolEnv timer
                    if (mframe_ch4 == 0x3FFF and NR42 & 0x7 != 0) {
                        if (state_ch4.envelope_count + 1 >= (NR42 & 0x7)) {
                            if (NR42 & 0b0000_1000 == 0) {
                                if (state_ch4.volume > 0) state_ch4.volume -= 1;
                            } else {
                                if (state_ch4.volume < 15) state_ch4.volume += 1;
                            }
                            state_ch4.envelope_count = 0;
                        } else {
                            state_ch4.envelope_count += 1;
                        }
                    }
                }
                mframe_ch4 +%= 1;
            }
            const index = (self.audio.write_head + i) % BUFFER_LENGTH;
            self.audio.buffer[index] += @intFromFloat((value * @as(f32, @floatFromInt(state_ch4.volume)) * volume_factor) / MACHINE_CLOCK_MI_SAMPLING);
        }
    }
};

const CH12State = struct {
    wave_position_inc_timer: u16,
    wave_position_inc_shadow_timer: u16,
    wave_position_inc_count: u16,
    wave_position: u3,
    volume: u4,
    length_count: u8,
    sweep_count: u8,
    envelope_count: u8,
    valid: bool,
};

const CH3State = struct {
    wave_position_inc_timer: u16,
    wave_position_inc_count: u16,
    wave_position: u5,
    volume_shift: u3,
    length_count: u8,
    valid: bool,
};

const CH4State = struct {
    wave_renew_timer: u16,
    wave_renew_count: u16,
    volume: u4,
    length_count: u8,
    envelope_count: u8,
    valid: bool,
    LFSR: u16,
};
