#!/usr/bin/env python3
"""Exercise the full test pipeline without starting a simulator."""
import os
import subprocess

result = subprocess.run(
    ["/bin/bash", "-c", """
        xcodebuild() {
            cat
            echo 'private diagnostic' >&2
            return 65
        }
        source scripts/test-ios-ci.sh test-without-building
    """],
    env=dict(os.environ, RUNNER_TEMP="/tmp", GITHUB_RUN_ID="1", GITHUB_RUN_ATTEMPT="1"),
    input="""Test Suite 'All tests' started at 12:00:00.
Test Suite 'CollectionUITests' started at 12:00:00.
private test output
Test Suite 'CollectionUITests' failed at 12:00:12.
     Executed 2 tests, with 1 failure (0 unexpected) in 12.000 (12.345) seconds
Test Suite 'All tests' failed at 12:00:12.
     Executed 2 tests, with 1 failure (0 unexpected) in 12.000 (12.345) seconds
""",
    capture_output=True, text=True,
)
assert result.returncode == 65, result.returncode
assert "private" not in result.stdout + result.stderr
assert result.stdout.count("12.345s") == 1
assert "CollectionUITests" in result.stdout and "failed" in result.stdout
assert "XCTest startup" in result.stdout and "XCTest finalization" in result.stdout
