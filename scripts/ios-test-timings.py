#!/usr/bin/env python3
"""Report XCTest timings without forwarding raw build or test output."""
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path
from time import monotonic

start = monotonic()
# Only publish identifiers declared in the checked-out XCTest sources.
source = "\n".join(path.read_text() for path in Path("Tests").glob("*.swift"))
suites = set(re.findall(r"\bclass (\w+Tests): XCTestCase", source))
methods = set(re.findall(r"\bfunc (test\w+)\(\)", source))
counts = Counter()
last_end = None
pending = None
simulator_error = re.compile(
    r"unable to find a (?:device|destination)|timed out waiting for .*destination|"
    r"(?:(?:unable|failed) to (?:boot|connect to)|lost connection to) (?:the )?(?:device|simulator|CoreSimulatorService)|"
    r"simulator device failed to boot|CoreSimulatorService connection (?:became invalid|interrupted)", re.I
)
launch_error = re.compile(
    r"(?:failed|unable) to (?:install or )?launch|could not launch|early unexpected exit|"
    r"test runner (?:exited|failed to start|never began)|"
    r"failed to (?:start|establish communication with) (?:the )?test runner", re.I
)
startup_error = "other execution error"
process = subprocess.Popen(sys.argv[1:], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           text=True, errors="replace")
for line in process.stdout:
    if startup_error:
        if line.startswith(("Test Suite '", "Test Case '")):
            startup_error = None
        elif simulator_error.search(line):
            startup_error = "simulator connection"
        elif startup_error == "other execution error" and launch_error.search(line):
            startup_error = "test process launch"

    case = re.match(
        r"Test Case '-\[\w+\.(\w+Tests) (test\w+)\]' (passed|failed|skipped) \((\d+\.\d+) seconds\)\.$", line
    )
    if case and case[1] in suites and case[2] in methods:
        suite_name, method, result, duration = case.groups()
        counts[result] += 1
        prefix = "::warning::" if result == "failed" else ""
        print(f"{prefix}{suite_name}.{method} {result}, {duration}s")
        continue

    # Match test classes only. XCTest repeats the same totals for bundles and All tests.
    suite = re.match(r"Test Suite '([A-Za-z0-9_]+Tests)' (started|passed|failed) at ", line)
    if suite and suite[1] in suites:
        if suite[2] == "started":
            if last_end is None:
                print(f"XCTest startup {monotonic() - start:.1f}s")
            last_end = None
            pending = None
            print(f"{suite[1]} started at +{monotonic() - start:.1f}s")
        else:
            last_end = monotonic()
            pending = f"{suite[1]} {suite[2]}"
    elif pending:
        stats = re.match(r"\s*Executed (\d+ tests?), .*?(\d+ failures?).* in [\d.]+ \(([\d.]+)\) seconds", line)
        if stats:
            print(f"::notice::{pending}, {stats[1]}, {stats[2]}, {stats[3]}s")
            pending = None

status = process.wait()
if status < 0:
    status = 128 - status  # Preserve the shell exit status for a signal.
if status and startup_error:
    print(f"::error::XCTest startup failed ({startup_error}, exit {status})")
if counts:
    print(f"Test cases: {sum(counts.values())} reported, {counts['failed']} failed, {counts['skipped']} skipped")
if last_end is not None:
    print(f"XCTest finalization {monotonic() - last_end:.1f}s")
sys.exit(status)
