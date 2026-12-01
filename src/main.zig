const std = @import("std");
const Io = std.Io;

const semver_parser = @import("semver_parser");
const Parser = semver_parser.Parser.Parser;
const SemVer = semver_parser.SemVer;

pub fn main(init: std.process.Init) !void {
    var parser = try Parser.init("1.2.3", init.gpa);
    const semver = try parser.parse();
    defer semver.deinit(init.gpa);

    var stdout_buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &stdout_buffer);
    try stdout.interface.print("{f}\n", .{semver});
    try stdout.flush();
}
