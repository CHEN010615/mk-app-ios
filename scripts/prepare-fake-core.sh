#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  printf 'Usage: %s PATH_TO_PINNED_MK_CORE_CHECKOUT\n' "$0" >&2
  exit 2
fi

app=$(cd "$(dirname "$0")/.." && pwd)
core=$(cd "$1" && pwd)
revision=$(cat "$app/Config/mk-core.revision")
if [[ "$(git -C "$core" rev-parse HEAD)" != "$revision" ]] || [[ -n "$(git -C "$core" status --porcelain)" ]]; then
  printf 'Expected a clean mk-core checkout at %s.\n' "$revision" >&2
  exit 1
fi

(cd "$core" && scripts/build-ios-fake.sh)

# The Swift package already provides the sole C declaration module.
mkdir -p "$app/Vendor" "$app/.build"
stage=$(mktemp -d "$app/.build/mk-core-fake.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/dist" "$stage/bindings"
cp "$core/Package.swift" "$stage/"
cp -R "$core/bindings/swift" "$stage/bindings/"
xcodebuild -create-xcframework \
  -library "$core/target/aarch64-apple-ios/release/libmkcore.a" \
  -library "$core/target/aarch64-apple-ios-sim/release/libmkcore.a" \
  -output "$stage/dist/MKCoreFake.xcframework"

vendor="$app/Vendor/MKCoreFake"
rm -rf "$vendor"
mv "$stage" "$vendor"
