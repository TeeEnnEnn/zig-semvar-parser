const std = @import("std");

pub const TokenType = enum {
    DIGIT,
    LETTER,
    DOT,
    DASH,
    PLUS,
    EOF,
};

pub const Token = struct {
    token_type: TokenType,
    lexeme: []const u8,
};

pub const Scanner = struct {
    source: []const u8,
    current: usize,
    start: usize,

    pub fn init(source: []const u8) Scanner {
        return .{
            .source = source,
            .current = 0,
            .start = 0,
        };
    }

    inline fn is_at_end(self: *Scanner) bool {
        return self.current >= self.source.len;
    }

    // Returns 0 at end-of-source
    inline fn peek(self: *Scanner) u8 {
        if (self.is_at_end()) return 0;
        return self.source[self.current];
    }

    inline fn peek_next(self: *Scanner) u8 {
        if (self.current + 1 >= self.source.len) return 0;
        return self.source[self.current + 1];
    }

    inline fn advance(self: *Scanner) u8 {
        self.current += 1;
        const c = self.source[self.current - 1];
        return c;
    }

    inline fn match(self: *Scanner, expected: u8) bool {
        if (self.is_at_end()) return false;
        if (self.source[self.current] != expected) return false;
        self.current += 1;
        return true;
    }

    inline fn make_token(self: *Scanner, token_type: TokenType) Token {
        return Token{
            .token_type = token_type,
            .lexeme = self.source[self.start..self.current],
        };
    }

    pub fn scan_token(self: *Scanner) !Token {
        self.start = self.current;

        if (self.is_at_end()) return self.make_token(.EOF);

        const c = self.advance();

        if (std.ascii.isDigit(c)) return self.digit();
        if (std.ascii.isAlphabetic(c)) return self.letter();

        return switch (c) {
            '-' => self.make_token(.DASH),
            '+' => self.make_token(.PLUS),
            '.' => self.make_token(.DOT),
            else => {
                return error.UnexpectedCharacter;
            },
        };
    }

    fn letter(self: *Scanner) Token {
        while (std.ascii.isAlphabetic(self.peek())) _ = self.advance();
        return self.make_token(.LETTER);
    }

    fn digit(self: *Scanner) Token {
        while (std.ascii.isDigit(self.peek())) _ = self.advance();
        return self.make_token(.DIGIT);
    }
};
