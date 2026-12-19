#!/usr/bin/env python3
"""Report XCTest timings without forwarding raw build or test output."""
import re
import sys
from time import monotonic

start = monotonic()
last_end = None
pending = None
for line in sys.stdin:
    # Match test classes only. XCTest repeats the same totals for bundles and All tests.
    suite = re.match(r"Test Suite '([A-Za-z0-9_]+Tests)' (started|passed|failed) at ", line)
    if suite:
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
        stats = re.match(r"\s*Executed (\d+ tests?), .* in [\d.]+ \(([\d.]+)\) seconds", line)
        if stats:
            print(f"::notice::{pending}, {stats[1]}, {stats[2]}s")
            pending = None

if last_end is not None:
    print(f"XCTest finalization {monotonic() - last_end:.1f}s")
