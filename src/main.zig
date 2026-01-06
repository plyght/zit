const std = @import("std");
const Terminal = @import("terminal.zig");
const Git = @import("git.zig");
const UI = @import("ui.zig");

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    var terminal = try Terminal.init(allocator);
    defer terminal.deinit();

    var git = try Git.init(allocator);
    defer git.deinit();

    var ui = try UI.init(allocator, &terminal, &git);
    defer ui.deinit();

    try terminal.enterRawMode();
    defer terminal.exitRawMode() catch {};

    try terminal.clear();
    try terminal.hideCursor();
    defer terminal.showCursor() catch {};

    try ui.run();
}
