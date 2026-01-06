const std = @import("std");

pub const AnsiColor = enum(u8) {
    black = 0,
    red = 1,
    green = 2,
    yellow = 3,
    blue = 4,
    magenta = 5,
    cyan = 6,
    white = 7,
    bright_black = 8,
    bright_red = 9,
    bright_green = 10,
    bright_yellow = 11,
    bright_blue = 12,
    bright_magenta = 13,
    bright_cyan = 14,
    bright_white = 15,
};

pub const Terminal = struct {
    allocator: std.mem.Allocator,
    stdout: std.fs.File,
    stdin: std.fs.File,
    original_termios: std.posix.termios,
    width: u16,
    height: u16,
    buffer: std.ArrayList(u8),

    pub fn init(allocator: std.mem.Allocator) !Terminal {
        const stdout = std.io.getStdOut();
        const stdin = std.io.getStdIn();

        const size = try getTerminalSize(stdout);
        const original_termios = try std.posix.tcgetattr(stdin.handle);

        return Terminal{
            .allocator = allocator,
            .stdout = stdout,
            .stdin = stdin,
            .original_termios = original_termios,
            .width = size.width,
            .height = size.height,
            .buffer = std.ArrayList(u8).init(allocator),
        };
    }

    pub fn deinit(self: *Terminal) void {
        self.buffer.deinit();
    }

    pub fn enterRawMode(self: *Terminal) !void {
        var raw = self.original_termios;
        raw.lflag.ECHO = false;
        raw.lflag.ICANON = false;
        raw.lflag.ISIG = false;
        raw.lflag.IEXTEN = false;
        raw.iflag.IXON = false;
        raw.iflag.ICRNL = false;
        raw.iflag.BRKINT = false;
        raw.iflag.INPCK = false;
        raw.iflag.ISTRIP = false;
        raw.oflag.OPOST = false;
        raw.cc[@intFromEnum(std.posix.V.TIME)] = 0;
        raw.cc[@intFromEnum(std.posix.V.MIN)] = 1;

        try std.posix.tcsetattr(self.stdin.handle, .FLUSH, raw);
    }

    pub fn exitRawMode(self: *Terminal) !void {
        try std.posix.tcsetattr(self.stdin.handle, .FLUSH, self.original_termios);
    }

    pub fn clear(self: *Terminal) !void {
        try self.write("\x1b[2J\x1b[H");
    }

    pub fn hideCursor(self: *Terminal) !void {
        try self.write("\x1b[?25l");
    }

    pub fn showCursor(self: *Terminal) !void {
        try self.write("\x1b[?25h");
    }

    pub fn moveCursor(self: *Terminal, x: u16, y: u16) !void {
        try self.buffer.writer().print("\x1b[{d};{d}H", .{ y + 1, x + 1 });
    }

    pub fn setFgColor(self: *Terminal, color: AnsiColor) !void {
        try self.buffer.writer().print("\x1b[38;5;{d}m", .{@intFromEnum(color)});
    }

    pub fn setBgColor(self: *Terminal, color: AnsiColor) !void {
        try self.buffer.writer().print("\x1b[48;5;{d}m", .{@intFromEnum(color)});
    }

    pub fn setDefaultFg(self: *Terminal) !void {
        try self.write("\x1b[39m");
    }

    pub fn setDefaultBg(self: *Terminal) !void {
        try self.write("\x1b[49m");
    }

    pub fn setReverse(self: *Terminal) !void {
        try self.write("\x1b[7m");
    }

    pub fn setBold(self: *Terminal) !void {
        try self.write("\x1b[1m");
    }

    pub fn setDim(self: *Terminal) !void {
        try self.write("\x1b[2m");
    }

    pub fn resetStyle(self: *Terminal) !void {
        try self.write("\x1b[0m");
    }

    pub fn write(self: *Terminal, text: []const u8) !void {
        try self.buffer.appendSlice(text);
    }

    pub fn flush(self: *Terminal) !void {
        try self.stdout.writeAll(self.buffer.items);
        self.buffer.clearRetainingCapacity();
    }

    pub fn readKey(self: *Terminal) !u8 {
        var buf: [1]u8 = undefined;
        const n = try self.stdin.read(&buf);
        if (n == 0) return 0;
        return buf[0];
    }

    fn getTerminalSize(file: std.fs.File) !struct { width: u16, height: u16 } {
        var winsize: std.posix.system.winsize = undefined;
        const result = std.posix.system.ioctl(file.handle, std.posix.T.IOCGWINSZ, @intFromPtr(&winsize));
        if (result != 0) {
            return error.IoctlFailed;
        }
        return .{
            .width = winsize.ws_col,
            .height = winsize.ws_row,
        };
    }
};
