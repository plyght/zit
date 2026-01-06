const std = @import("std");

pub const GitStatus = struct {
    branch: []const u8,
    ahead: u32,
    behind: u32,
    files: []FileStatus,

    pub fn deinit(self: *GitStatus, allocator: std.mem.Allocator) void {
        allocator.free(self.branch);
        for (self.files) |*file| {
            allocator.free(file.path);
        }
        allocator.free(self.files);
    }
};

pub const FileStatus = struct {
    path: []const u8,
    status: Status,

    pub const Status = enum {
        modified,
        added,
        deleted,
        renamed,
        copied,
        untracked,
        unmerged,
    };
};

pub const Commit = struct {
    hash: []const u8,
    short_hash: []const u8,
    author: []const u8,
    date: []const u8,
    message: []const u8,

    pub fn deinit(self: *Commit, allocator: std.mem.Allocator) void {
        allocator.free(self.hash);
        allocator.free(self.short_hash);
        allocator.free(self.author);
        allocator.free(self.date);
        allocator.free(self.message);
    }
};

pub const Branch = struct {
    name: []const u8,
    is_current: bool,

    pub fn deinit(self: *Branch, allocator: std.mem.Allocator) void {
        allocator.free(self.name);
    }
};

pub const Git = struct {
    allocator: std.mem.Allocator,

    pub fn init(allocator: std.mem.Allocator) !Git {
        return Git{ .allocator = allocator };
    }

    pub fn deinit(_: *Git) void {}

    pub fn getStatus(self: *Git) !GitStatus {
        const branch = try self.getCurrentBranch();
        const files = try self.getStatusFiles();

        return GitStatus{
            .branch = branch,
            .ahead = 0,
            .behind = 0,
            .files = files,
        };
    }

    pub fn getCurrentBranch(self: *Git) ![]const u8 {
        const result = try self.runGitCommand(&[_][]const u8{ "branch", "--show-current" });
        defer self.allocator.free(result);
        return try self.allocator.dupe(u8, std.mem.trim(u8, result, " \n\r\t"));
    }

    pub fn getStatusFiles(self: *Git) ![]FileStatus {
        const result = try self.runGitCommand(&[_][]const u8{ "status", "--porcelain" });
        defer self.allocator.free(result);

        var files = std.ArrayList(FileStatus).init(self.allocator);
        var lines = std.mem.split(u8, result, "\n");

        while (lines.next()) |line| {
            if (line.len < 4) continue;

            const status_code = line[0..2];
            const path = std.mem.trim(u8, line[3..], " \n\r\t");

            const status: FileStatus.Status = blk: {
                if (std.mem.eql(u8, status_code, " M")) break :blk .modified;
                if (std.mem.eql(u8, status_code, "M ")) break :blk .modified;
                if (std.mem.eql(u8, status_code, "MM")) break :blk .modified;
                if (std.mem.eql(u8, status_code, "A ")) break :blk .added;
                if (std.mem.eql(u8, status_code, " D")) break :blk .deleted;
                if (std.mem.eql(u8, status_code, "D ")) break :blk .deleted;
                if (std.mem.eql(u8, status_code, "R ")) break :blk .renamed;
                if (std.mem.eql(u8, status_code, "C ")) break :blk .copied;
                if (std.mem.eql(u8, status_code, "??")) break :blk .untracked;
                break :blk .unmerged;
            };

            try files.append(.{
                .path = try self.allocator.dupe(u8, path),
                .status = status,
            });
        }

        return files.toOwnedSlice();
    }

    pub fn getLog(self: *Git, limit: u32) ![]Commit {
        const format = "--pretty=format:%H%x00%h%x00%an%x00%ar%x00%s";
        const limit_str = try std.fmt.allocPrint(self.allocator, "-{d}", .{limit});
        defer self.allocator.free(limit_str);

        const result = try self.runGitCommand(&[_][]const u8{ "log", format, limit_str });
        defer self.allocator.free(result);

        var commits = std.ArrayList(Commit).init(self.allocator);
        var lines = std.mem.split(u8, result, "\n");

        while (lines.next()) |line| {
            if (line.len == 0) continue;

            var parts = std.mem.split(u8, line, &[_]u8{0});
            const hash = parts.next() orelse continue;
            const short_hash = parts.next() orelse continue;
            const author = parts.next() orelse continue;
            const date = parts.next() orelse continue;
            const message = parts.rest();

            try commits.append(.{
                .hash = try self.allocator.dupe(u8, hash),
                .short_hash = try self.allocator.dupe(u8, short_hash),
                .author = try self.allocator.dupe(u8, author),
                .date = try self.allocator.dupe(u8, date),
                .message = try self.allocator.dupe(u8, message),
            });
        }

        return commits.toOwnedSlice();
    }

    pub fn stageFile(self: *Git, path: []const u8) !void {
        const result = try self.runGitCommand(&[_][]const u8{ "add", path });
        defer self.allocator.free(result);
    }

    pub fn unstageFile(self: *Git, path: []const u8) !void {
        const result = try self.runGitCommand(&[_][]const u8{ "reset", "HEAD", path });
        defer self.allocator.free(result);
    }

    pub fn commit(self: *Git, message: []const u8) !void {
        const result = try self.runGitCommand(&[_][]const u8{ "commit", "-m", message });
        defer self.allocator.free(result);
    }

    pub fn listBranches(self: *Git) ![]Branch {
        const result = try self.runGitCommand(&[_][]const u8{ "branch", "--list" });
        defer self.allocator.free(result);

        var branches = std.ArrayList(Branch).init(self.allocator);
        var lines = std.mem.split(u8, result, "\n");

        while (lines.next()) |line| {
            if (line.len == 0) continue;

            const is_current = line.len > 0 and line[0] == '*';
            const name_start: usize = if (is_current) 2 else 2;
            if (line.len <= name_start) continue;

            const name = std.mem.trim(u8, line[name_start..], " \n\r\t");
            if (name.len == 0) continue;

            try branches.append(.{
                .name = try self.allocator.dupe(u8, name),
                .is_current = is_current,
            });
        }

        return branches.toOwnedSlice();
    }

    pub fn createBranch(self: *Git, name: []const u8) !void {
        const result = try self.runGitCommand(&[_][]const u8{ "branch", name });
        defer self.allocator.free(result);
    }

    pub fn switchBranch(self: *Git, name: []const u8) !void {
        const result = try self.runGitCommand(&[_][]const u8{ "checkout", name });
        defer self.allocator.free(result);
    }

    pub fn deleteBranch(self: *Git, name: []const u8) !void {
        const result = try self.runGitCommand(&[_][]const u8{ "branch", "-d", name });
        defer self.allocator.free(result);
    }

    pub fn getDiff(self: *Git, path: []const u8, staged: bool) ![]u8 {
        const result = if (staged)
            try self.runGitCommand(&[_][]const u8{ "diff", "--cached", path })
        else
            try self.runGitCommand(&[_][]const u8{ "diff", path });
        return result;
    }

    fn runGitCommand(self: *Git, args: []const []const u8) ![]u8 {
        var argv = std.ArrayList([]const u8).init(self.allocator);
        defer argv.deinit();

        try argv.append("git");
        for (args) |arg| {
            try argv.append(arg);
        }

        const result = try std.process.Child.run(.{
            .allocator = self.allocator,
            .argv = argv.items,
        });

        defer self.allocator.free(result.stderr);

        if (result.term.Exited != 0) {
            self.allocator.free(result.stdout);
            return error.GitCommandFailed;
        }

        return result.stdout;
    }
};
