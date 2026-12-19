#!/usr/bin/env python3
"""Report XCTest timings without forwarding raw build or test output."""
import re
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
for line in sys.stdin:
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

if counts:
    print(f"Test cases: {sum(counts.values())} reported, {counts['failed']} failed, {counts['skipped']} skipped")
if last_end is not None:
    print(f"XCTest finalization {monotonic() - last_end:.1f}s")
