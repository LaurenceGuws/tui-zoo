//! Shared workload CLI declaration; terminal behavior and numerical limits remain workload-owned.
const std = @import("std");
const cli = @import("cli");
const unicode = @import("unicode.zig");

/// CLI dispatch identities, independent of workload receipts.
pub const Action = enum { build_info, rain, cells, unicode, latency, completion };
/// Closed glyph choices shared with the Cells workload.
pub const GlyphSet = enum { printable, alnum, unicode };
/// Native completion registrations.
pub const Shell = enum { bash, fish, zsh, nu, pwsh };
/// Product grammar specialization.
pub const G = cli.Grammar(Action);
/// Bound CLI admission without changing workload frame or time budgets.
pub const limits: cli.Limits = .{};
/// One binding consumes at least one token.
pub const capacity = limits.tokens;

fn number(comptime name: []const u8, comptime description: []const u8) cli.Option {
    // Preserve Zig's original integer/float conversion, including base-zero seeds.
    return .{ .name = name, .description = description, .kind = .text, .value_name = "N", .value_syntax = .next_literal, .max_occurrences = (limits.tokens - 1) / 2 };
}

fn flag(comptime name: []const u8, comptime description: []const u8) cli.Option {
    return .{ .name = name, .description = description, .max_occurrences = limits.tokens - 1 };
}

fn choices(comptime name: []const u8, comptime description: []const u8, comptime E: type) cli.Option {
    return .{ .name = name, .description = description, .kind = .text, .value_name = "NAME", .value_syntax = .next_literal, .choices = cli.enumChoices(E), .max_occurrences = (limits.tokens - 1) / 2 };
}

const geometry = [_]cli.Option{
    number("seed", "Deterministic seed (decimal or base-prefixed integer)"),
    number("cols", "Fixed columns; otherwise follow terminal"),
    number("rows", "Fixed rows; otherwise follow terminal"),
};
const screen = [_]cli.Option{
    flag("synchronized-output", "Bracket semantic updates with CSI ?2026"),
    flag("no-alt-screen", "Render in the current screen"),
};
const dose = [_]cli.Option{
    number("dose", "Writes per frame (1..65536, default 1)"),
    number("fps", "Target cadence (positive, at most 1000; default 240)"),
    number("duration-ms", "Stop after duration (1..60000; default 8000 without frames)"),
};
const rain_options = [_]cli.Option{
    number("fps", "Target cadence (default upstream 30 ms tick)"),
    number("duration-ms", "Stop after wall-clock duration"),
    number("frames", "Stop after emitted frame count"),
    number("assert-min-fps", "Exit 3 on insufficient producer throughput"),
    flag("no-metrics", "Suppress final JSON receipt"),
} ++ geometry ++ screen;
const cells_options = dose ++ [_]cli.Option{
    number("frames", "Stop after emitted semantic-frame count"),
    flag("oracle", "ASCII foreground cell SHA-256; requires frames and no-alt-screen"),
    choices("glyph-set", "Glyph set (default printable)", GlyphSet),
    flag("background", "Random indexed backgrounds"),
    flag("cursor-only", "Prime ASCII viewport and then move the cursor without cell writes"),
} ++ geometry ++ screen;
const unicode_options = dose ++ [_]cli.Option{
    number("frames", "Exact frame limit (1..1000000)"),
    choices("case", "Text pressure case (default mixed)", unicode.Case),
    choices("pattern", "Position pattern (default random)", unicode.Pattern),
    flag("foreground", "Independently varying indexed foreground"),
    flag("background", "Independently varying indexed background"),
    flag("digest", "Input hashes; requires frames without duration-ms"),
} ++ geometry ++ screen;
const latency_options = [_]cli.Option{
    number("samples", "Stop after input bytes (1..4096, default 32)"),
} ++ screen;

fn leaf(comptime declaration: G.Command) G.Command {
    var result = declaration;
    result.delimiter = .forbidden;
    result.help_standalone = true;
    return result;
}

/// Single owner for argument admission, help, discovery and completion.
pub const root: G.Command = .{
    .name = "tui-zoo",
    .description = "Deterministic terminal correctness and performance workloads",
    .version_options = &.{},
    .children = &.{
        leaf(.{ .name = "build-info", .description = "Compiler and optimization identity as JSON on stderr", .action = .build_info }),
        leaf(.{ .name = "rain", .description = "Deterministic visual rain with explicit cadence; q or Ctrl-C stops", .action = .rain, .options = &rain_options }),
        leaf(.{ .name = "cells", .description = "Random-cell dose curve; producer frame metrics, not display FPS", .action = .cells, .options = &cells_options, .relations = &.{
            .{ .kind = .requires, .option = "oracle", .other = "frames" },
            .{ .kind = .requires, .option = "oracle", .other = "no-alt-screen" },
            .{ .kind = .conflicts, .option = "oracle", .other = "duration-ms" },
            .{ .kind = .conflicts, .option = "oracle", .other = "background" },
            .{ .kind = .conflicts, .option = "cursor-only", .other = "background" },
        } }),
        leaf(.{ .name = "unicode", .description = "Two-cell-slot Unicode pressure; digests describe emitted input, not displayed cells", .action = .unicode, .options = &unicode_options, .relations = &.{
            .{ .kind = .requires, .option = "digest", .other = "frames" },
            .{ .kind = .conflicts, .option = "digest", .other = "duration-ms" },
        } }),
        leaf(.{ .name = "latency", .description = "Input-read to stdout-flush reaction time, not presentation latency", .action = .latency, .options = &latency_options }),
        leaf(.{ .name = "completion", .description = "Generate a sourceable native shell completion script", .action = .completion, .arguments = &.{.{ .name = "SHELL", .description = "Native shell adapter", .choices = cli.enumChoices(Shell) }} }),
    },
};

/// Recover the named command for stable invalid_args framing.
pub fn first(args: []const []const u8) ?*const G.Command {
    if (args.len == 0) return null;
    for (root.children) |*child| {
        if (std.mem.eql(u8, args[0], child.name)) return child;
    }
    return null;
}

/// Exercise the production grammar in workload configuration tests.
pub fn testCall(command: []const u8, args: []const []const u8, scratch: []cli.Binding) !G.Invocation {
    if (args.len >= capacity) return error.InvalidArgs;
    var argv: [capacity][]const u8 = undefined;
    argv[0] = command;
    @memcpy(argv[1 .. args.len + 1], args);
    return switch (G.parse(&root, argv[0 .. args.len + 1], scratch, limits)) {
        .invoke => |call| call,
        else => error.InvalidArgs,
    };
}
