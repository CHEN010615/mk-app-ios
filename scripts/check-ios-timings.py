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
Test Suite 'All tests' failed at 12:00:14.
     Executed 3 tests, with 2 failures (0 unexpected) in 12.123 (12.579) seconds
""",
    capture_output=True, text=True,
)
assert result.returncode == 65, result.returncode
assert "private" not in result.stdout + result.stderr
assert "CollectionUITests.testImportsNestedFolder passed, 4.500s" in result.stdout
assert "::warning::CollectionUITests.testImportsFileAndSkipsDuplicate failed, 7.500s" in result.stdout
assert "LaunchSmokeTests.testDisplaysLinkedFakeCoreVersion skipped, 0.123s" in result.stdout
assert "CollectionUITests failed, 2 tests, 2 failures, 12.345s" in result.stdout
assert "LaunchSmokeTests passed, 1 test, 0 failures, 0.234s" in result.stdout
assert "12.579s" not in result.stdout
assert "Test cases: 3 reported, 1 failed, 1 skipped" in result.stdout
assert "XCTest startup" in result.stdout and "XCTest finalization" in result.stdout
