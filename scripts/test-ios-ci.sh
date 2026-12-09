#!/bin/bash
set -euo pipefail

tests=(test)
case "$1" in
  smoke)
    tests+=("-only-testing:MineKnowledgeFoundationTests" "-only-testing:MineKnowledgeKeychainTests")
    tests+=("-only-testing:MineKnowledgeFakeUITests/LaunchSmokeTests" "-only-testing:MineKnowledgeFakeUITests/SearchPageUITests/testOfflineSearchOpensHighlightedPDF")
    ;;
  full) ;;
  *) echo "Usage: $0 smoke|full" >&2; exit 2 ;;
esac

xcodebuild -project MineKnowledge.xcodeproj -scheme 'MineKnowledge Fake' \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' \
  -derivedDataPath "${RUNNER_TEMP}/MineKnowledgeDerivedData" \
  -resultBundlePath "${RUNNER_TEMP}/MineKnowledge-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}.xcresult" \
  -onlyUsePackageVersionsFromResolvedFile -parallel-testing-enabled NO \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= "${tests[@]}"
