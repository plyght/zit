const std = @import("std");
const Terminal = @import("terminal.zig").Terminal;
const AnsiColor = @import("terminal.zig").AnsiColor;
const Git = @import("git.zig").Git;
const GitStatus = @import("git.zig").GitStatus;
const FileStatus = @import("git.zig").FileStatus;
const Commit = @import("git.zig").Commit;
const Branch = @import("git.zig").Branch;

pub const View = enum {
    status,
    log,
    branches,
    help,
    diff,
};

pub const Mode = enum {
    normal,
    commit_prompt,
};

pub const UI = struct {
    allocator: std.mem.Allocator,
    terminal: *Terminal,
    git: *Git,
    current_view: View,
    previous_view: View,
    mode: Mode,
    selected_index: usize,
    status: ?GitStatus,
    commits: ?[]Commit,
    branches: ?[]Branch,
    current_diff: ?[]const u8,
    diff_file_path: ?[]const u8,
    scroll_offset: usize,
    commit_message: std.ArrayList(u8),
    status_message: ?[]const u8,
    running: bool,

    pub fn init(allocator: std.mem.Allocator, terminal: *Terminal, git: *Git) !UI {
        return UI{
            .allocator = allocator,
            .terminal = terminal,
            .git = git,
            .current_view = .status,
            .previous_view = .status,
            .mode = .normal,
            .selected_index = 0,
            .status = null,
            .commits = null,
            .branches = null,
            .current_diff = null,
            .diff_file_path = null,
            .scroll_offset = 0,
            .commit_message = std.ArrayList(u8).init(allocator),
            .status_message = null,
            .running = true,
        };
    }

    pub fn deinit(self: *UI) void {
        if (self.status) |*status| {
            status.deinit(self.allocator);
        }
        if (self.commits) |commits| {
            for (commits) |*commit| {
                commit.deinit(self.allocator);
            }
            self.allocator.free(commits);
        }
        if (self.branches) |branches| {
            for (branches) |*branch| {
                branch.deinit(self.allocator);
            }
            self.allocator.free(branches);
        }
        if (self.current_diff) |diff| {
            self.allocator.free(diff);
        }
        if (self.diff_file_path) |path| {
            self.allocator.free(path);
        }
        self.commit_message.deinit();
        if (self.status_message) |msg| {
            self.allocator.free(msg);
        }
    }

    pub fn run(self: *UI) !void {
        while (self.running) {
            try self.refresh();
            try self.render();
            try self.terminal.flush();
            try self.handleInput();
        }
    }

    fn refresh(self: *UI) !void {
        switch (self.current_view) {
            .status => {
                if (self.status) |*status| {
                    status.deinit(self.allocator);
                }
                self.status = try self.git.getStatus();
            },
            .log => {
                if (self.commits) |commits| {
                    for (commits) |*commit| {
                        commit.deinit(self.allocator);
                    }
                    self.allocator.free(commits);
                }
                self.commits = try self.git.getLog(50);
            },
            .branches => {
                if (self.branches) |branches| {
                    for (branches) |*branch| {
                        branch.deinit(self.allocator);
                    }
                    self.allocator.free(branches);
                }
                self.branches = try self.git.listBranches();
            },
            .diff => {},
            .help => {},
        }
    }

    fn render(self: *UI) !void {
        try self.terminal.clear();
        try self.terminal.moveCursor(0, 0);

        try self.renderHeader();

        switch (self.current_view) {
            .status => try self.renderStatus(),
            .log => try self.renderLog(),
            .branches => try self.renderBranches(),
            .help => try self.renderHelp(),
            .diff => try self.renderDiff(),
        }

        try self.renderFooter();

        if (self.mode == .commit_prompt) {
            try self.renderCommitPrompt();
        }
    }

    fn renderHeader(self: *UI) !void {
        try self.terminal.setReverse();
        try self.terminal.setBold();

        var spaces = std.ArrayList(u8).init(self.allocator);
        defer spaces.deinit();
        var i: usize = 0;
        while (i < self.terminal.width) : (i += 1) {
            try spaces.append(' ');
        }
        try self.terminal.write(spaces.items);

        try self.terminal.moveCursor(2, 0);
        try self.terminal.write("╔═══ Z I T ═══╗");

        if (self.status) |status| {
            const branch_text = try std.fmt.allocPrint(self.allocator, "  ◆ {s}", .{status.branch});
            defer self.allocator.free(branch_text);
            try self.terminal.moveCursor(@intCast(self.terminal.width - branch_text.len - 2), 0);
            try self.terminal.write(branch_text);
        }

        try self.terminal.resetStyle();
        try self.terminal.write("\n");
    }

    fn renderStatus(self: *UI) !void {
        const status = self.status orelse return;

        try self.terminal.setBold();
        try self.terminal.write("\n  ═══ CHANGES ═══\n\n");
        try self.terminal.resetStyle();

        if (status.files.len == 0) {
            try self.terminal.setDim();
            try self.terminal.write("  No changes to display\n");
            try self.terminal.resetStyle();
            return;
        }

        for (status.files, 0..) |file, idx| {
            try self.terminal.write("  ");

            if (idx == self.selected_index) {
                try self.terminal.setReverse();
                try self.terminal.setBold();
            }

            const status_char: []const u8 = switch (file.status) {
                .modified => "● ",
                .added => "◆ ",
                .deleted => "○ ",
                .renamed => "◇ ",
                .copied => "◈ ",
                .untracked => "? ",
                .unmerged => "! ",
            };

            try self.terminal.write(status_char);
            try self.terminal.write(file.path);

            if (idx == self.selected_index) {
                const remaining = self.terminal.width - file.path.len - 4;
                var j: usize = 0;
                while (j < remaining) : (j += 1) {
                    try self.terminal.write(" ");
                }
            }

            try self.terminal.resetStyle();
            try self.terminal.write("\n");
        }
    }

    fn renderLog(self: *UI) !void {
        const commits = self.commits orelse return;

        try self.terminal.setBold();
        try self.terminal.write("\n  ═══ COMMIT HISTORY ═══\n\n");
        try self.terminal.resetStyle();

        const visible_height = self.terminal.height - 6;
        const start_idx = if (self.selected_index >= visible_height) self.selected_index - visible_height + 1 else 0;
        const end_idx = @min(start_idx + visible_height, commits.len);

        var idx = start_idx;
        while (idx < end_idx) : (idx += 1) {
            const commit = commits[idx];

            try self.terminal.write("  ");

            if (idx == self.selected_index) {
                try self.terminal.setReverse();
                try self.terminal.setBold();
            }

            const line = try std.fmt.allocPrint(self.allocator, "◆ {s}  {s}  {s}", .{ commit.short_hash, commit.message, commit.date });
            defer self.allocator.free(line);

            const max_len = self.terminal.width - 4;
            if (line.len > max_len) {
                try self.terminal.write(line[0..max_len]);
            } else {
                try self.terminal.write(line);
                if (idx == self.selected_index) {
                    const remaining = max_len - line.len;
                    var j: usize = 0;
                    while (j < remaining) : (j += 1) {
                        try self.terminal.write(" ");
                    }
                }
            }

            try self.terminal.resetStyle();
            try self.terminal.write("\n");
        }
    }

    fn renderBranches(self: *UI) !void {
        const branches = self.branches orelse return;

        try self.terminal.setBold();
        try self.terminal.write("\n  ═══ BRANCHES ═══\n\n");
        try self.terminal.resetStyle();

        if (branches.len == 0) {
            try self.terminal.setDim();
            try self.terminal.write("  No branches found\n");
            try self.terminal.resetStyle();
            return;
        }

        for (branches, 0..) |branch, idx| {
            try self.terminal.write("  ");

            if (idx == self.selected_index) {
                try self.terminal.setReverse();
                try self.terminal.setBold();
            }

            const indicator: []const u8 = if (branch.is_current) "◆ " else "○ ";
            try self.terminal.write(indicator);

            if (branch.is_current and idx != self.selected_index) {
                try self.terminal.setBold();
            }

            try self.terminal.write(branch.name);

            if (idx == self.selected_index) {
                const remaining = self.terminal.width - branch.name.len - 4;
                var j: usize = 0;
                while (j < remaining) : (j += 1) {
                    try self.terminal.write(" ");
                }
            }

            try self.terminal.resetStyle();
            try self.terminal.write("\n");
        }

        try self.terminal.write("\n");
        try self.terminal.setDim();
        try self.terminal.write("  [n] New  [Enter] Switch  [d] Delete\n");
        try self.terminal.resetStyle();
    }

    fn renderDiff(self: *UI) !void {
        try self.terminal.setBold();
        try self.terminal.write("\n  ═══ DIFF");
        if (self.diff_file_path) |path| {
            try self.terminal.write(": ");
            try self.terminal.write(path);
        }
        try self.terminal.write(" ═══\n\n");
        try self.terminal.resetStyle();

        const diff = self.current_diff orelse {
            try self.terminal.setDim();
            try self.terminal.write("  No diff available\n");
            try self.terminal.resetStyle();
            return;
        };

        if (diff.len == 0) {
            try self.terminal.setDim();
            try self.terminal.write("  No changes\n");
            try self.terminal.resetStyle();
            return;
        }

        const visible_height = self.terminal.height - 7;
        var lines = std.mem.split(u8, diff, "\n");
        
        var line_idx: usize = 0;
        var displayed: usize = 0;
        
        while (lines.next()) |line| : (line_idx += 1) {
            if (line_idx < self.scroll_offset) continue;
            if (displayed >= visible_height) break;
            
            try self.terminal.write("  ");
            
            if (line.len > 0) {
                if (line[0] == '+' and !std.mem.startsWith(u8, line, "+++")) {
                    try self.terminal.write(line);
                } else if (line[0] == '-' and !std.mem.startsWith(u8, line, "---")) {
                    try self.terminal.setReverse();
                    try self.terminal.write(line);
                    try self.terminal.resetStyle();
                } else if (std.mem.startsWith(u8, line, "@@")) {
                    try self.terminal.setBold();
                    try self.terminal.write(line);
                    try self.terminal.resetStyle();
                } else {
                    try self.terminal.setDim();
                    try self.terminal.write(line);
                    try self.terminal.resetStyle();
                }
            }
            
            try self.terminal.write("\n");
            displayed += 1;
        }

        try self.terminal.write("\n");
        try self.terminal.setDim();
        const scroll_info = try std.fmt.allocPrint(self.allocator, "  [j/k] Scroll  [q/Esc] Back  (Line {d})", .{self.scroll_offset + 1});
        defer self.allocator.free(scroll_info);
        try self.terminal.write(scroll_info);
        try self.terminal.resetStyle();
    }

    fn renderHelp(self: *UI) !void {
        try self.terminal.setBold();
        try self.terminal.write("\n  ═══ KEYBINDINGS ═══\n\n");
        try self.terminal.resetStyle();

        const help_items = [_]struct { key: []const u8, desc: []const u8 }{
            .{ .key = "j / ↓", .desc = "Move down" },
            .{ .key = "k / ↑", .desc = "Move up" },
            .{ .key = "s", .desc = "Stage/unstage file (Status view)" },
            .{ .key = "d", .desc = "View diff (Status view) / Delete branch (Branches view)" },
            .{ .key = "Enter", .desc = "View diff (Status view) / Switch branch (Branches view)" },
            .{ .key = "c", .desc = "Commit staged changes" },
            .{ .key = "n", .desc = "New branch (Branches view)" },
            .{ .key = "1", .desc = "Status view" },
            .{ .key = "2", .desc = "Log view" },
            .{ .key = "3", .desc = "Branches view" },
            .{ .key = "?", .desc = "Toggle help" },
            .{ .key = "q / Esc", .desc = "Quit / Back" },
        };

        for (help_items) |item| {
            try self.terminal.write("  ◆ ");
            try self.terminal.setBold();
            try self.terminal.write(item.key);
            try self.terminal.resetStyle();
            try self.terminal.setDim();
            try self.terminal.write("  ─  ");
            try self.terminal.resetStyle();
            try self.terminal.write(item.desc);
            try self.terminal.write("\n");
        }

        try self.terminal.resetStyle();
    }

    fn renderFooter(self: *UI) !void {
        const footer_y = self.terminal.height - 2;
        try self.terminal.moveCursor(0, footer_y);

        try self.terminal.setDim();
        try self.terminal.write("  ─");
        var i: usize = 2;
        while (i < self.terminal.width - 2) : (i += 1) {
            try self.terminal.write("─");
        }
        try self.terminal.write("─\n");

        try self.terminal.write("  [1] Status  [2] Log  [3] Branches  [?] Help  [q] Quit");
        try self.terminal.resetStyle();
    }

    fn renderCommitPrompt(self: *UI) !void {
        const prompt_height: u16 = 6;
        const prompt_y = @divTrunc(self.terminal.height - prompt_height, 2);
        const prompt_width: u16 = @min(60, self.terminal.width - 4);
        const prompt_x = @divTrunc(self.terminal.width - prompt_width, 2);

        try self.terminal.moveCursor(prompt_x, prompt_y);
        try self.terminal.setReverse();
        try self.terminal.setBold();

        var i: usize = 0;
        while (i < prompt_width) : (i += 1) {
            try self.terminal.write(" ");
        }

        try self.terminal.moveCursor(prompt_x + 2, prompt_y);
        try self.terminal.write("╔═══ COMMIT MESSAGE ═══╗");
        try self.terminal.resetStyle();

        try self.terminal.moveCursor(prompt_x, prompt_y + 1);
        try self.terminal.write("│");
        i = 1;
        while (i < prompt_width - 1) : (i += 1) {
            try self.terminal.write(" ");
        }
        try self.terminal.write("│");

        try self.terminal.moveCursor(prompt_x + 2, prompt_y + 2);
        try self.terminal.write("│ ");
        try self.terminal.write(self.commit_message.items);

        const cursor_padding = prompt_width - 4 - self.commit_message.items.len;
        i = 0;
        while (i < cursor_padding) : (i += 1) {
            try self.terminal.write(" ");
        }
        try self.terminal.moveCursor(prompt_x + prompt_width - 1, prompt_y + 2);
        try self.terminal.write("│");

        try self.terminal.moveCursor(prompt_x, prompt_y + 3);
        try self.terminal.write("│");
        i = 1;
        while (i < prompt_width - 1) : (i += 1) {
            try self.terminal.write(" ");
        }
        try self.terminal.write("│");

        try self.terminal.moveCursor(prompt_x, prompt_y + 4);
        try self.terminal.setDim();
        try self.terminal.write("│ Enter: Commit  Esc: Cancel");
        i = 28;
        while (i < prompt_width - 1) : (i += 1) {
            try self.terminal.write(" ");
        }
        try self.terminal.resetStyle();
        try self.terminal.moveCursor(prompt_x + prompt_width - 1, prompt_y + 4);
        try self.terminal.write("│");

        try self.terminal.moveCursor(prompt_x, prompt_y + 5);
        try self.terminal.write("└");
        i = 1;
        while (i < prompt_width - 1) : (i += 1) {
            try self.terminal.write("─");
        }
        try self.terminal.write("┘");

        if (self.status_message) |msg| {
            try self.terminal.moveCursor(prompt_x + 2, prompt_y + 6);
            try self.terminal.setBold();
            try self.terminal.write(msg);
            try self.terminal.resetStyle();
        }
    }

    fn handleInput(self: *UI) !void {
        const key = try self.terminal.readKey();

        if (self.mode == .commit_prompt) {
            switch (key) {
                13 => {
                    if (self.commit_message.items.len > 0) {
                        self.git.commit(self.commit_message.items) catch {
                            if (self.status_message) |msg| {
                                self.allocator.free(msg);
                            }
                            self.status_message = try self.allocator.dupe(u8, "Commit failed");
                            return;
                        };
                        self.commit_message.clearRetainingCapacity();
                        self.mode = .normal;
                        if (self.status_message) |msg| {
                            self.allocator.free(msg);
                        }
                        self.status_message = null;
                    }
                },
                27 => {
                    self.commit_message.clearRetainingCapacity();
                    self.mode = .normal;
                    if (self.status_message) |msg| {
                        self.allocator.free(msg);
                    }
                    self.status_message = null;
                },
                127, 8 => {
                    if (self.commit_message.items.len > 0) {
                        _ = self.commit_message.pop();
                    }
                },
                32...126 => {
                    try self.commit_message.append(key);
                },
                else => {},
            }
            return;
        }

        switch (key) {
            'q' => self.running = false,
            '1' => {
                self.current_view = .status;
                self.selected_index = 0;
            },
            '2' => {
                self.current_view = .log;
                self.selected_index = 0;
            },
            '3' => {
                self.current_view = .branches;
                self.selected_index = 0;
            },
            '?' => {
                if (self.current_view == .help) {
                    self.current_view = .status;
                } else {
                    self.current_view = .help;
                }
            },
            'j' => {
                if (self.current_view == .diff) {
                    self.scroll_offset += 1;
                } else {
                    const max_idx = switch (self.current_view) {
                        .status => if (self.status) |s| s.files.len else 0,
                        .log => if (self.commits) |c| c.len else 0,
                        .branches => if (self.branches) |b| b.len else 0,
                        .help => 0,
                        .diff => 0,
                    };
                    if (max_idx > 0 and self.selected_index < max_idx - 1) {
                        self.selected_index += 1;
                    }
                }
            },
            'k' => {
                if (self.current_view == .diff) {
                    if (self.scroll_offset > 0) {
                        self.scroll_offset -= 1;
                    }
                } else {
                    if (self.selected_index > 0) {
                        self.selected_index -= 1;
                    }
                }
            },
            's' => {
                if (self.current_view == .status and self.status != null) {
                    try self.toggleStage();
                }
            },
            'c' => {
                self.mode = .commit_prompt;
                self.commit_message.clearRetainingCapacity();
            },
            'n' => {
                if (self.current_view == .branches) {
                    try self.createNewBranch();
                }
            },
            'd' => {
                if (self.current_view == .status) {
                    try self.showDiff();
                } else if (self.current_view == .branches) {
                    try self.deleteSelectedBranch();
                }
            },
            13 => {
                if (self.current_view == .status) {
                    try self.showDiff();
                } else if (self.current_view == .branches) {
                    try self.switchToBranch();
                }
            },
            27 => {
                if (self.current_view == .diff) {
                    self.current_view = self.previous_view;
                    self.scroll_offset = 0;
                    if (self.current_diff) |diff| {
                        self.allocator.free(diff);
                        self.current_diff = null;
                    }
                    if (self.diff_file_path) |path| {
                        self.allocator.free(path);
                        self.diff_file_path = null;
                    }
                } else {
                    _ = try self.terminal.readKey();
                    const arrow = try self.terminal.readKey();
                    switch (arrow) {
                        'A' => {
                            if (self.selected_index > 0) {
                                self.selected_index -= 1;
                            }
                        },
                        'B' => {
                            const max_idx = switch (self.current_view) {
                                .status => if (self.status) |s| s.files.len else 0,
                                .log => if (self.commits) |c| c.len else 0,
                                .branches => if (self.branches) |b| b.len else 0,
                                .help => 0,
                                .diff => 0,
                            };
                            if (max_idx > 0 and self.selected_index < max_idx - 1) {
                                self.selected_index += 1;
                            }
                        },
                        else => {},
                    }
                }
            },
            else => {},
        }
    }

    fn toggleStage(self: *UI) !void {
        const status = self.status orelse return;
        if (self.selected_index >= status.files.len) return;

        const file = status.files[self.selected_index];

        switch (file.status) {
            .untracked, .modified => {
                try self.git.stageFile(file.path);
            },
            .added => {
                try self.git.unstageFile(file.path);
            },
            else => {},
        }
    }

    fn showDiff(self: *UI) !void {
        const status = self.status orelse return;
        if (self.selected_index >= status.files.len) return;

        const file = status.files[self.selected_index];

        if (self.current_diff) |diff| {
            self.allocator.free(diff);
        }
        if (self.diff_file_path) |path| {
            self.allocator.free(path);
        }

        const staged = (file.status == .added);
        self.current_diff = self.git.getDiff(file.path, staged) catch |err| {
            if (err == error.GitCommandFailed) {
                self.current_diff = try self.allocator.dupe(u8, "");
            } else {
                return err;
            }
            return;
        };
        
        self.diff_file_path = try self.allocator.dupe(u8, file.path);
        self.previous_view = self.current_view;
        self.current_view = .diff;
        self.scroll_offset = 0;
    }

    fn createNewBranch(self: *UI) !void {
        try self.terminal.clear();
        try self.terminal.moveCursor(0, 0);
        try self.terminal.setBold();
        try self.terminal.write("Create new branch\n\n");
        try self.terminal.resetStyle();
        try self.terminal.write("Branch name: ");
        try self.terminal.flush();

        var buffer: [256]u8 = undefined;
        var idx: usize = 0;

        while (true) {
            const ch = try self.terminal.readKey();
            if (ch == 13) break;
            if (ch == 27) return;
            if (ch == 127 and idx > 0) {
                idx -= 1;
                try self.terminal.write("\x08 \x08");
                try self.terminal.flush();
                continue;
            }
            if (ch >= 32 and ch < 127 and idx < buffer.len) {
                buffer[idx] = @intCast(ch);
                idx += 1;
                try self.terminal.write(&[_]u8{@intCast(ch)});
                try self.terminal.flush();
            }
        }

        if (idx > 0) {
            const branch_name = buffer[0..idx];
            self.git.createBranch(branch_name) catch {
                return;
            };
        }
    }

    fn switchToBranch(self: *UI) !void {
        const branches = self.branches orelse return;
        if (self.selected_index >= branches.len) return;

        const branch = branches[self.selected_index];
        if (branch.is_current) return;

        self.git.switchBranch(branch.name) catch {
            return;
        };
    }

    fn deleteSelectedBranch(self: *UI) !void {
        const branches = self.branches orelse return;
        if (self.selected_index >= branches.len) return;

        const branch = branches[self.selected_index];
        if (branch.is_current) return;

        self.git.deleteBranch(branch.name) catch {
            return;
        };

        if (self.selected_index >= branches.len - 1 and self.selected_index > 0) {
            self.selected_index -= 1;
        }
    }
};
