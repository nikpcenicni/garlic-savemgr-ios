#!/bin/bash
# Builds an unsigned IPA. Requires macOS with Xcode 16 or newer.
set -euo pipefail
cd "$(dirname "$0")"
output="$PWD/GarlicSaveMgr-iOS-0.1.0-alpha.3.ipa"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcodebuild -quiet -project GarlicSaveMgr.xcodeproj -scheme GarlicSaveMgr -configuration Release \
    -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/device \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
mkdir "$work/Payload"
cp -R build/device/Build/Products/Release-iphoneos/GarlicSaveMgr.app "$work/Payload/"
app="$work/Payload/GarlicSaveMgr.app"
plutil -lint "$app/Info.plist"
xcrun vtool -show-build "$app/GarlicSaveMgr"
test "$(lipo -archs "$app/GarlicSaveMgr")" = arm64
rm -f "$output"
(cd "$work" && zip -q -r "$output" Payload)
python3 verify.py "$output"
