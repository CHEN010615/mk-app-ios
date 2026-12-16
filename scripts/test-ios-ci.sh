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

scripts/check-core-products.py
common=(
  -project MineKnowledge.xcodeproj -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0'
  -clonedSourcePackagesDirPath "${RUNNER_TEMP}/MineKnowledgePackages"
  -onlyUsePackageVersionsFromResolvedFile -packageAuthorizationProvider netrc
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual
  DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=
)

xcodebuild "${common[@]}" -scheme MineKnowledge \
  -derivedDataPath "${RUNNER_TEMP}/MineKnowledgeRealDerivedData" build
xcodebuild "${common[@]}" -scheme 'MineKnowledge Fake' \
  -derivedDataPath "${RUNNER_TEMP}/MineKnowledgeDerivedData" \
  -resultBundlePath "${RUNNER_TEMP}/MineKnowledge-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}.xcresult" \
  -parallel-testing-enabled NO "${tests[@]}"
