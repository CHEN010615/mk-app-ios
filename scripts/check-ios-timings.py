#!/usr/bin/env python3
"""Exercise the full test pipeline without starting a simulator."""
import os
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory


def run(log, status):
    with TemporaryDirectory() as directory:
        stub = Path(directory) / "xcodebuild"
        stub.write_text(f"#!/bin/bash\ncat >&2\nexit {status}\n")
        stub.chmod(0o700)
        env = dict(os.environ, PATH=directory + os.pathsep + os.environ["PATH"],
                   RUNNER_TEMP=directory, GITHUB_RUN_ID="1", GITHUB_RUN_ATTEMPT="1")
        result = subprocess.run(["scripts/test-ios-ci.sh", "test-without-building"],
                                env=env, input=log, capture_output=True, text=True)
    assert result.returncode == status, result.returncode
    assert not result.stderr and "private" not in result.stdout
    return result.stdout


output = run("""Test Suite 'All tests' started at 12:00:00.
Test Suite 'CollectionUITests' started at 12:00:00.
Test Case '-[MineKnowledgeFakeUITests.CollectionUITests testImportsNestedFolder]' started.
Test Case '-[MineKnowledgeFakeUITests.CollectionUITests testImportsNestedFolder]' passed (4.500 seconds).
/private/path:42: error: private assertion
Test Case '-[MineKnowledgeFakeUITests.CollectionUITests test_private]' failed (9.999 seconds).
Test Case '-[MineKnowledgeFakeUITests.privateTests testImportsNestedFolder]' failed (9.999 seconds).
Test Case '-[MineKnowledgeFakeUITests.CollectionUITests testImportsFileAndSkipsDuplicate]' failed (7.500 seconds).
Test Suite 'CollectionUITests' failed at 12:00:12.
     Executed 2 tests, with 2 failures (0 unexpected) in 12.000 (12.345) seconds
Test Suite 'LaunchSmokeTests' started at 12:00:13.
Test Case '-[MineKnowledgeFakeUITests.LaunchSmokeTests testDisplaysLinkedFakeCoreVersion]' skipped (0.123 seconds).
Test Suite 'LaunchSmokeTests' passed at 12:00:14.
     Executed 1 test, with 1 test skipped and 0 failures (0 unexpected) in 0.123 (0.234) seconds
Failed to launch private application
Test Suite 'All tests' failed at 12:00:14.
     Executed 3 tests, with 2 failures (0 unexpected) in 12.123 (12.579) seconds
""", 65)
assert "CollectionUITests.testImportsNestedFolder passed, 4.500s" in output
assert "::warning::CollectionUITests.testImportsFileAndSkipsDuplicate failed, 7.500s" in output
assert "LaunchSmokeTests.testDisplaysLinkedFakeCoreVersion skipped, 0.123s" in output
assert "CollectionUITests failed, 2 tests, 2 failures, 12.345s" in output
assert "LaunchSmokeTests passed, 1 test, 0 failures, 0.234s" in output
assert "12.579s" not in output
assert "Test cases: 3 reported, 1 failed, 1 skipped" in output
assert "XCTest startup" in output and "XCTest finalization" in output
assert "startup failed" not in output

for message, status, category in [
    ("Unable to find a device matching private", 70, "simulator connection"),
    ("Lost connection to the simulator private", 70, "simulator connection"),
    ("Failed to launch private\nUnable to boot device private", 70, "simulator connection"),
    ("Failed to launch private test runner", 70, "test process launch"),
    ("Failed to start the test runner private", 65, "test process launch"),
    ("Early unexpected exit, private diagnostic", 65, "test process launch"),
    ("::error::private diagnostic", 70, "other execution error"),
    ("", 65, "other execution error"),
]:
    assert run(message, status) == f"::error::XCTest startup failed ({category}, exit {status})\n"
assert run("Unable to boot device private", 0) == ""
