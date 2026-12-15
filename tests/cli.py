"""Offline, executable-level contract for the shared workload CLI."""
import json
from pathlib import Path
import subprocess
import sys

BIN = Path(sys.argv[1]).resolve()

def run(*args, data=b""):
    return subprocess.run([str(BIN), *args], input=data, capture_output=True, timeout=5)

def successful(*args):
    result = run(*args)
    assert result.returncode == 0, (args, result.stderr)
    return result

def invalid(workload, *args):
    result = run(workload, *args)
    assert (result.returncode, result.stdout, json.loads(result.stderr)) == (
        2, b"", {"error": "invalid_args", "workload": workload}
    ), (workload, args, result)

schema = successful("__cli_describe_v1")
assert schema.stderr == b""
assert schema.stdout == successful("__cli_describe_v1").stdout
document = json.loads(schema.stdout)
assert document["schema"] == "cli-mod/grammar/v1"
assert document["limits"] == {"tokens": 256, "bytes": 1048576}
commands = {node["path"][-1]: node for node in document["commands"]}
assert set(commands) == {"tui-zoo", "build-info", "rain", "cells", "unicode", "latency", "completion"}
for name in commands.keys() - {"tui-zoo"}:
    help_result = successful(name, "--help")
    assert help_result.stdout == b"" and name.encode() in help_result.stderr
    assert successful("help", name).stderr == help_result.stderr
for shell in ("bash", "fish", "zsh", "nu", "pwsh"):
    script = successful("completion", shell)
    assert b"tui-zoo" in script.stdout and script.stderr == b""
for args, expected in [
    (("uni",), ["unicode"]),
    (("unicode", "--case", "grapheme-"), ["grapheme-churn", "grapheme-repeat"]),
    (("unicode", "--pattern", ""), ["random", "sequential"]),
    (("completion", "p"), ["pwsh"]),
    (("cells", "--oracle", "--back"), []),
    (("rain", "--fps", "1"), []),
]:
    result = successful("__cli_complete_v1", *args)
    assert result.stderr == b""
    assert [line.split("\t", 1)[0] for line in result.stdout.decode().splitlines()] == expected
for args in [("__cli_describe_v1", "extra"), ("__cli_complete_v1",), ("__cli_complete_v1", "unknown", "")]:
    result = run(*args)
    assert result.returncode != 0 and not result.stdout
for workload, args in [
    ("rain", ("--fps", "bad", "--fps", "100")),
    ("rain", ("--fps=100",)),
    ("rain", ("--cols", "0")),
    ("cells", ("--oracle", "--frames", "1")),
    ("cells", ("--oracle", "--frames", "1", "--no-alt-screen", "--background")),
    ("cells", ("--glyph-set", "bogus", "--glyph-set", "alnum")),
    ("unicode", ("--digest", "--frames", "1", "--duration-ms", "20")),
    ("unicode", ("--case", "unknown")),
    ("latency", ("--samples", "0", "--samples", "1")),
    ("latency", ("--samples", "--help")),
    ("completion", ()),
    ("completion", ("sh",)),
    ("build-info", ("extra",)),
]:
    invalid(workload, *args)
weird = run('bad"workload')
assert weird.returncode == 2 and json.loads(weird.stderr)["value"] == 'bad"workload'
# Actual emitted bytes, exact seed notation, repeated values and a closed choice.
common = ("cells", "--frames", "2", "--fps", "50", "--cols", "5", "--rows", "3", "--no-alt-screen", "--oracle")
a = successful(*common, "--seed", "0x17", "--dose", "4", "--glyph-set", "alnum")
b = successful(*common, "--seed", "5", "--seed", "0b10111", "--dose", "1", "--dose", "4", "--glyph-set", "printable", "--glyph-set", "alnum")
assert a.stdout == b.stdout
assert json.loads(a.stderr)["oracle_sha256"] == json.loads(b.stderr)["oracle_sha256"]
print("CLI discovery, help, completion, rejection and deterministic repeated-value proof PASS")
