const std = @import("std");
const CPU = @import("cpu.zig").CPU;
const RAM = @import("ram.zig").RAM;
const INDEX = @import("ram.zig").INDEX;
const Timer = @import("timer.zig").Timer;
const PPU = @import("ppu.zig").PPU;
const Joypad = @import("joypad.zig").Joypad;
const APU = @import("apu.zig").APU;

// M-Cycle 1MiHz
const TIMER_INTERVAL_NS = std.time.ns_per_s / 0x100000;
// 1MiHz / 120Hz = 8738
const BATCH_SIZE = 8738;
const BATCH_INTERVAL_NS: i128 = BATCH_SIZE * TIMER_INTERVAL_NS;

const BOOT_ROM = "roms/bootrom/dmg";
const ROM = "roms/games/tobutobugirl.gb";
// const ROM = "roms/games/dinosofflineadventure.gb";

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}).init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    const my_ram = try allocator.create(RAM);
    defer allocator.destroy(my_ram);
    my_ram.init();

    var my_cpu = CPU.init(my_ram);
    try my_ram.loadBootROM(BOOT_ROM);
    try my_ram.loadROM(ROM);

    var my_timer = Timer.init(my_ram);
    my_ram.timer = &my_timer;

    var my_ppu = try PPU.init(my_ram);
    defer my_ppu.deinit();
    my_ram.ppu = &my_ppu;

    var my_joypad = Joypad.init(my_ram);
    my_ram.joypad = &my_joypad;

    var my_apu = APU.init(my_ram);
    my_ram.apu = &my_apu;

    try my_cpu.fetch();

    var total_elapsed: u64 = 0;
    var cycle_count: u64 = 0;
    var last_summary: i64 = std.time.milliTimestamp();

    var duration: i32 = 0;
    var shouldGuiUpdate = true;

    // ===== 絶対時刻（ns）で管理 =====
    var next_tick_ns: i128 = std.time.nanoTimestamp();

    while (true) {
        const start_ns = std.time.nanoTimestamp();

        for (0..BATCH_SIZE) |_| {
            // 割り込み確認
            const IE = try my_ram.read(INDEX.IE);
            const IF = try my_ram.read(INDEX.IF);
            const hasInterrupt = ((IE & IF) != 0);
            const hasJoyPadInterrupt = ((IE & IF & 0b00010000) != 0);
            const shouldInterrupted = hasInterrupt and my_cpu.flag_IME;

            var duration_new: ?i32 = null;
            var shouldFetch = false;

            // CPU実行
            if ((duration == 0 and !shouldInterrupted) or (duration == -2 and hasInterrupt) or (duration == -3 and hasJoyPadInterrupt)) {
                duration_new = try my_cpu.excute();
                shouldFetch = true;
            }

            // 割り込み動作
            if ((duration == 0 or duration == -1) and shouldInterrupted) {
                shouldFetch = true;

                my_cpu.reg_SP -%= 1;
                try my_ram.write(my_cpu.reg_SP, @truncate((my_cpu.reg_PC -% 1) >> 8));
                my_cpu.reg_SP -%= 1;
                try my_ram.write(my_cpu.reg_SP, @truncate((my_cpu.reg_PC -% 1)));
                my_cpu.flag_IME = false;
                const int = IE & IF;
                if ((int & 0b00000001) != 0) {
                    // VBlank割り込み
                    my_cpu.reg_PC = 0x0040;
                    try my_ram.write(INDEX.IF, IF ^ 0b00000001);
                } else if ((int & 0b00000010) != 0) {
                    // STAT割り込み
                    my_cpu.reg_PC = 0x0048;
                    try my_ram.write(INDEX.IF, IF ^ 0b00000010);
                } else if ((int & 0b00000100) != 0) {
                    // Timer割り込み
                    my_cpu.reg_PC = 0x0050;
                    try my_ram.write(INDEX.IF, IF ^ 0b00000100);
                } else if ((int & 0b00001000) != 0) {
                    // Serial割り込み
                    my_cpu.reg_PC = 0x0058;
                    try my_ram.write(INDEX.IF, IF ^ 0b00001000);
                } else if ((int & 0b00010000) != 0) {
                    // Joypad割り込み
                    my_cpu.reg_PC = 0x0060;
                    try my_ram.write(INDEX.IF, IF ^ 0b00010000);
                } else {
                    return error.InterruptDecodeError;
                }
                duration_new = 5;
            }

            // fetch
            if (shouldFetch) {
                try my_cpu.fetch();
            }

            try my_timer.tick((duration_new == -3) or (duration == -3 and !hasJoyPadInterrupt));
            try my_ppu.tick();

            if (duration_new != null) duration = duration_new.?;
            if (duration > 0) duration -= 1;
        }

        // 120Hz
        try my_joypad.update();
        try my_apu.update();

        // 60Hz
        if (shouldGuiUpdate) {
            try my_ppu.update();
        }
        shouldGuiUpdate = !shouldGuiUpdate;

        const end_ns = std.time.nanoTimestamp();
        const elapsed: u64 = @intCast(end_ns - start_ns);

        cycle_count += BATCH_SIZE;
        total_elapsed += elapsed;

        const now_ms = std.time.milliTimestamp();
        if (now_ms - last_summary >= 1000) {
            std.debug.print("FPS: {}, Avg Latency/Batch: {}ns\n", .{ cycle_count, total_elapsed / (cycle_count / BATCH_SIZE) });
            cycle_count = 0;
            total_elapsed = 0;
            last_summary = now_ms;
        }

        // 実行速度の調整
        next_tick_ns += BATCH_INTERVAL_NS;
        const now_ns = std.time.nanoTimestamp();
        const sleep_ns = next_tick_ns - now_ns;

        if (sleep_ns > 0) {
            if (sleep_ns > 50_000) {
                std.time.sleep(@intCast(sleep_ns - 50_000));
            }
            while (std.time.nanoTimestamp() < next_tick_ns) {}
        }
    }
}
