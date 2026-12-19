#!/bin/bash
set -euo pipefail

device="iPhone 17"
os=27.0
common=(
  -project MineKnowledge.xcodeproj -destination "platform=iOS Simulator,name=$device,OS=$os"
  -clonedSourcePackagesDirPath "${RUNNER_TEMP}/MineKnowledgePackages"
  -onlyUsePackageVersionsFromResolvedFile -packageAuthorizationProvider netrc
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual
  DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=
)
fake=("${common[@]}" -scheme 'MineKnowledge Fake' -derivedDataPath "${RUNNER_TEMP}/MineKnowledgeDerivedData")
testing=(
  -resultBundlePath "${RUNNER_TEMP}/MineKnowledge-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}.xcresult"
  -parallel-testing-enabled NO
)

build_app() {
  scripts/check-core-products.py
  xcodebuild "${common[@]}" -scheme MineKnowledge \
    -derivedDataPath "${RUNNER_TEMP}/MineKnowledgeRealDerivedData" build
}

case "$1" in
  smoke)
    build_app
    xcodebuild "${fake[@]}" "${testing[@]}" test \
      -only-testing:MineKnowledgeFoundationTests -only-testing:MineKnowledgeKeychainTests \
      -only-testing:MineKnowledgeFakeUITests/LaunchSmokeTests \
      -only-testing:MineKnowledgeFakeUITests/SearchPageUITests/testOfflineSearchOpensHighlightedPDF
    ;;
  build-app) build_app ;;
  build-tests) xcodebuild "${fake[@]}" build-for-testing ;;
  boot)
    udid=$(xcrun simctl list devices available -j | jq -er \
      --arg runtime "com.apple.CoreSimulator.SimRuntime.iOS-${os//./-}" --arg name "$device" \
      '.devices[$runtime][] | select(.name == $name) | .udid')
    state=$(xcrun simctl list devices available -j | jq -er \
      --arg runtime "com.apple.CoreSimulator.SimRuntime.iOS-${os//./-}" --arg name "$device" \
      '.devices[$runtime][] | select(.name == $name) | .state')
    case "$state" in
      Shutdown) ;;
      Booted) xcrun simctl shutdown "$udid" ;;
      *) echo "Unsupported simulator state: $state" >&2; exit 1 ;;
    esac
    xcrun simctl erase "$udid"
    xcrun simctl bootstatus "$udid" -b
    ;;
  test-without-building)
    python3 -u scripts/ios-test-timings.py xcodebuild "${fake[@]}" "${testing[@]}" test-without-building
    ;;
  *) echo "Usage: $0 smoke|build-app|build-tests|boot|test-without-building" >&2; exit 2 ;;
esac
