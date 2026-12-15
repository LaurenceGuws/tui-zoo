//! Offline CLI admission and dispatch into independent terminal workloads.
const std = @import("std");
const cli = @import("cli");
const cmd = @import("cmd.zig");
const latency = @import("latency.zig");
const cells = @import("cells.zig");
const rain = @import("rain.zig");

/// Dispatches a bounded, self-contained terminal workload without host-specific integration.
pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const argv = args[1..];
    if (argv.len != 0 and std.mem.eql(u8, argv[0], cli.introspection.endpoint)) {
        if (argv.len != 1) std.process.exit(2);
        var buffer: [4096]u8 = undefined;
        var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
        try cmd.G.writeSchema(&cmd.root, cmd.limits, &stdout.interface);
        return stdout.interface.flush();
    }
    if (argv.len != 0 and std.mem.eql(u8, argv[0], cli.shell.endpoint)) {
        if (argv.len < 2) std.process.exit(2);
        return writeCompletion(init, argv[1 .. argv.len - 1], argv[argv.len - 1]);
    }
    var scratch: [cmd.capacity]cli.Binding = undefined;
    switch (cmd.G.parse(&cmd.root, argv, &scratch, cmd.limits)) {
        .help => |scope| {
            var buffer: [4096]u8 = undefined;
            const file = std.Io.File.stderr();
            var stderr = file.writerStreaming(init.io, &buffer);
            try cmd.G.writeHelp(scope, &stderr.interface, try cli.fileStyle(file, init.io, init.environ_map));
            return stderr.interface.flush();
        },
        .version => std.process.exit(2),
        .failure => {
            if (cmd.first(argv)) |command| invalid(command.name);
            var buffer: [4096]u8 = undefined;
            var stderr = std.Io.File.stderr().writerStreaming(init.io, &buffer);
            try std.json.Stringify.value(.{ .@"error" = "unknown_workload", .value = if (argv.len != 0) argv[0] else "" }, .{}, &stderr.interface);
            try stderr.interface.writeByte('\n');
            try stderr.interface.flush();
            std.process.exit(2);
        },
        .invoke => |call| {
            const result = switch (call.action) {
                .build_info => buildInfo(),
                .rain => rain.run(init, call),
                .cells, .unicode => cells.run(init, call),
                .latency => latency.run(init, call),
                .completion => writeShell(init.io, call.argument(0).?.asEnum(cmd.Shell).?),
            };
            result catch |err| switch (err) {
                error.InvalidArgs => invalid(call.scope.current().name),
                else => return err,
            };
        },
    }
}

fn invalid(workload: []const u8) noreturn {
    std.debug.print("{{\"error\":\"invalid_args\",\"workload\":\"{s}\"}}\n", .{workload});
    std.process.exit(2);
}

fn buildInfo() error{}!void {
    const builtin = @import("builtin");
    std.debug.print(
        "{{\"type\":\"tui_zoo.build/v1\",\"zig_version\":\"{s}\",\"optimize\":\"{s}\",\"zig_backend\":\"{s}\"}}\n",
        .{ builtin.zig_version_string, @tagName(builtin.optimize), @tagName(builtin.zig_backend) },
    );
}

fn writeShell(io: std.Io, shell: cmd.Shell) !void {
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    switch (shell) {
        .bash => try cli.shell.writeBash(cmd.root.name, &stdout.interface),
        .fish => try cli.shell.writeFish(cmd.root.name, &stdout.interface),
        .zsh => try cli.shell.writeZsh(cmd.root.name, &stdout.interface),
        .nu => try cli.shell.writeNu(cmd.root.name, &stdout.interface),
        .pwsh => try cli.shell.writePwsh(cmd.root.name, &stdout.interface),
    }
    try stdout.interface.flush();
}

fn writeCompletion(init: std.process.Init, argv: []const []const u8, prefix: []const u8) !void {
    var scratch: [cmd.capacity]cli.Binding = undefined;
    var candidates: [cli.shell.max_records]cli.Candidate = undefined;
    const suggestions = switch (cmd.G.complete(&cmd.root, argv, prefix, &scratch, &candidates, cmd.limits)) {
        .failure => std.process.exit(2),
        .suggestions => |result| result,
    };
    var bytes: [cli.shell.max_bytes]u8 = undefined;
    var writer = std.Io.Writer.fixed(&bytes);
    var records: cli.shell.Records = .{ .writer = &writer };
    for (suggestions.candidates) |candidate| try records.writeStatic(candidate);
    try std.Io.File.stdout().writeStreamingAll(init.io, writer.buffered());
}

test {
    std.testing.refAllDecls(latency);
    std.testing.refAllDecls(cells);
    std.testing.refAllDecls(rain);
}
