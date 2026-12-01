const std = @import("std");

const Scanner = @import("scanner.zig");
const TokenType = Scanner.TokenType;
const Token = Scanner.Token;

const SemVerVersionCore = struct {
    major: u64,
    minor: u64,
    patch: u64,
};

const PreReleaseIdentifier = []const u8;
const BuildIdentifier = []const u8;

const PreRelease = struct {
    pre_release_identifiers: []PreReleaseIdentifier,
};

const Build = struct {
    build_identifiers: []BuildIdentifier,
};

fn free_identifiers(allocator: std.mem.Allocator, identifiers: []const []const u8) void {
    for (identifiers) |identifier| allocator.free(identifier);
    allocator.free(identifiers);
}

pub const SemVer = union(enum) {
    core: SemVerVersionCore,
    core_pre_release: struct {
        core: SemVerVersionCore,
        pre_release: PreRelease,
    },
    core_build: struct {
        core: SemVerVersionCore,
        build: Build,
    },
    core_pre_release_build: struct {
        core: SemVerVersionCore,
        pre_release: PreRelease,
        build: Build,
    },

    /// Frees the memory owned by a parsed `SemVer` value.
    pub fn deinit(self: SemVer, allocator: std.mem.Allocator) void {
        switch (self) {
            .core => {},
            .core_pre_release => |v| {
                free_identifiers(allocator, v.pre_release.pre_release_identifiers);
            },
            .core_build => |v| {
                free_identifiers(allocator, v.build.build_identifiers);
            },
            .core_pre_release_build => |v| {
                free_identifiers(allocator, v.pre_release.pre_release_identifiers);
                free_identifiers(allocator, v.build.build_identifiers);
            },
        }
    }

    /// Lets `SemVer` be printed with the `{f}` format specifier.
    pub fn format(self: SemVer, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .core => |core| try write_core(writer, core),
            .core_pre_release => |v| {
                try write_core(writer, v.core);
                try writer.writeByte('-');
                try write_identifiers(writer, v.pre_release.pre_release_identifiers);
            },
            .core_build => |v| {
                try write_core(writer, v.core);
                try writer.writeByte('+');
                try write_identifiers(writer, v.build.build_identifiers);
            },
            .core_pre_release_build => |v| {
                try write_core(writer, v.core);
                try writer.writeByte('-');
                try write_identifiers(writer, v.pre_release.pre_release_identifiers);
                try writer.writeByte('+');
                try write_identifiers(writer, v.build.build_identifiers);
            },
        }
    }

    fn write_core(writer: *std.Io.Writer, core: SemVerVersionCore) std.Io.Writer.Error!void {
        try writer.print("{d}.{d}.{d}", .{ core.major, core.minor, core.patch });
    }

    fn write_identifiers(writer: *std.Io.Writer, identifiers: []const []const u8) std.Io.Writer.Error!void {
        for (identifiers, 0..) |identifier, i| {
            if (i != 0) try writer.writeByte('.');
            try writer.writeAll(identifier);
        }
    }
};

pub const Parser = struct {
    scanner: Scanner.Scanner,
    current: Token,
    previous: Token,
    allocator: std.mem.Allocator,

    pub fn init(source: []const u8, allocator: std.mem.Allocator) !Parser {
        var parser: Parser = .{
            .scanner = Scanner.Scanner.init(source),
            .allocator = allocator,
            .current = Token{
                .token_type = .EOF,
                .lexeme = "",
            },
            .previous = Token{
                .token_type = .EOF,
                .lexeme = "",
            },
        };
        try parser.advance();
        return parser;
    }

    pub fn parse(self: *Parser) !SemVer {
        const version_core = try self.parse_version_core();

        var pre_release: ?PreRelease = null;
        errdefer {
            if (pre_release) |pr| {
                free_identifiers(self.allocator, pr.pre_release_identifiers);
            }
        }

        var build: ?Build = null;
        errdefer {
            if (build) |b| {
                free_identifiers(self.allocator, b.build_identifiers);
            }
        }

        if (try self.match(.DASH)) {
            pre_release = try self.parse_pre_release();
        }
        if (try self.match(.PLUS)) {
            build = try self.parse_build();
        }

        // A valid SemVer string must be fully consumed.
        if (!self.check(.EOF)) {
            return error.UnexpectedToken;
        }

        if (pre_release) |pr| {
            if (build) |b| {
                return .{ .core_pre_release_build = .{
                    .core = version_core,
                    .pre_release = pr,
                    .build = b,
                } };
            }
            return .{ .core_pre_release = .{
                .core = version_core,
                .pre_release = pr,
            } };
        }

        if (build) |b| {
            return .{ .core_build = .{
                .core = version_core,
                .build = b,
            } };
        }

        return .{ .core = version_core };
    }

    pub fn parse_version_core(self: *Parser) !SemVerVersionCore {
        const major = try self.parse_version_number();
        try self.consume(.DOT);
        const minor = try self.parse_version_number();
        try self.consume(.DOT);
        const patch = try self.parse_version_number();

        return .{ .major = major, .minor = minor, .patch = patch };
    }

    fn parse_version_number(self: *Parser) !u64 {
        try self.consume(.DIGIT);
        const lexeme = self.previous.lexeme;

        // Numeric identifiers must not contain leading zeroes.
        if (lexeme.len > 1 and lexeme[0] == '0') {
            return error.LeadingZeroInVersionCore;
        }

        return std.fmt.parseInt(u64, lexeme, 10);
    }

    fn parse_identifier(self: *Parser, allow_leading_zero: bool) ![]const u8 {
        var parts: std.ArrayList([]const u8) = .empty;
        defer parts.deinit(self.allocator);

        while (self.current.token_type == .LETTER or
            self.current.token_type == .DIGIT or
            self.current.token_type == .DASH)
        {
            try parts.append(self.allocator, self.current.lexeme);
            try self.advance();
        }

        if (parts.items.len == 0) {
            return error.EmptyIdentifier;
        }

        const identifier = try std.mem.concat(self.allocator, u8, parts.items);
        errdefer self.allocator.free(identifier);

        // Numeric pre-release identifiers must not contain leading zeroes.
        // Build identifiers may contain them, so this only applies when requested.
        if (!allow_leading_zero and
            is_numeric_identifier(identifier) and
            identifier.len > 1 and
            identifier[0] == '0')
        {
            return error.LeadingZeroInPreReleaseIdentifier;
        }

        return identifier;
    }

    fn append_identifier(
        self: *Parser,
        identifiers: *std.ArrayList([]const u8),
        allow_leading_zero: bool,
    ) !void {
        const identifier = try self.parse_identifier(allow_leading_zero);
        identifiers.append(self.allocator, identifier) catch |err| {
            self.allocator.free(identifier);
            return err;
        };
    }

    pub fn parse_pre_release(self: *Parser) !PreRelease {
        var identifiers: std.ArrayList(PreReleaseIdentifier) = .empty;
        errdefer {
            for (identifiers.items) |identifier| {
                self.allocator.free(identifier);
            }
            identifiers.deinit(self.allocator);
        }

        try self.append_identifier(&identifiers, false);
        while (try self.match(.DOT)) {
            try self.append_identifier(&identifiers, false);
        }

        return .{
            .pre_release_identifiers = try identifiers.toOwnedSlice(self.allocator),
        };
    }

    pub fn parse_build(self: *Parser) !Build {
        var identifiers: std.ArrayList(BuildIdentifier) = .empty;
        errdefer {
            for (identifiers.items) |identifier| {
                self.allocator.free(identifier);
            }
            identifiers.deinit(self.allocator);
        }

        try self.append_identifier(&identifiers, true);
        while (try self.match(.DOT)) {
            try self.append_identifier(&identifiers, true);
        }

        return .{
            .build_identifiers = try identifiers.toOwnedSlice(self.allocator),
        };
    }

    /// Advances the parser to the next token.
    fn advance(self: *Parser) !void {
        self.previous = self.current;
        self.current = try self.scanner.scan_token();
    }

    fn consume(self: *Parser, expected: TokenType) !void {
        if (self.current.token_type == expected) {
            try self.advance();
            return;
        }
        return error.UnexpectedToken;
    }

    /// Returns true if the current token matches the expected type, false otherwise.
    fn check(self: *Parser, expected: TokenType) bool {
        return self.current.token_type == expected;
    }

    /// Returns true if the current token matches the expected type (false otherwise), and advances if it does.
    fn match(self: *Parser, expected: TokenType) !bool {
        if (!self.check(expected)) {
            return false;
        }
        try self.advance();
        return true;
    }
};

fn is_numeric_identifier(identifier: []const u8) bool {
    for (identifier) |c| {
        if (!std.ascii.isDigit(c)) return false;
    }
    return true;
}

test "parses valid semver versions" {
    const allocator = std.testing.allocator;
    const valid = [_][]const u8{
        "0.0.0",
        "1.2.3",
        "1.0.0-alpha",
        "1.0.0-alpha.1",
        "1.0.0-0.3.7",
        "1.0.0-x.7.z.92",
        "1.0.0-x-y-z.--",
        "1.0.0-alpha+001",
        "1.0.0+20130313144700",
        "1.0.0-beta+exp.sha.5114f85",
        "1.0.0+21AF26D3----117B344092BD",
    };

    for (valid) |source| {
        var parser = try Parser.init(source, allocator);
        const semver = try parser.parse();
        defer semver.deinit(allocator);

        var buffer: [256]u8 = undefined;
        const formatted = try std.fmt.bufPrint(&buffer, "{f}", .{semver});
        try std.testing.expectEqualStrings(source, formatted);
    }
}

test "rejects invalid semver versions" {
    const allocator = std.testing.allocator;
    const invalid = [_][]const u8{
        "",
        "1",
        "1.2",
        "1.2.3.4",
        "01.2.3",
        "1.02.3",
        "1.2.03",
        "1.2.3-",
        "1.2.3+",
        "1.2.3-01",
        "1.2.3-alpha.",
        "1.2.3-alpha..1",
        "1.2.3-.alpha",
        "1.2.3+build.",
        "1.2.3+build..1",
        "1.2.3+.build",
        "1.2.3-alpha+build+more",
        "1.2.3-alpha beta",
        " 1.2.3",
        "1.2.3 ",
        "1 .2.3",
        "1.2.3_alpha",
    };

    for (invalid) |source| {
        var parser = try Parser.init(source, allocator);
        if (parser.parse()) |semver| {
            semver.deinit(allocator);
            return error.ExpectedParseFailure;
        } else |_| {}
    }
}
