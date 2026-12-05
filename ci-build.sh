#!/usr/bin/env bash
# CI entry: unpack src.zip, build unsigned iOS 16.0 app, package ipa, publish sources back.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

echo "== unpack source =="
rm -rf src _publish
mkdir -p src
python3 -m zipfile -e src.zip src || ditto -x -k src.zip src
ls src | head -20

echo "== xcodegen =="
if ! command -v xcodegen >/dev/null 2>&1; then
  brew install xcodegen || brew upgrade xcodegen
fi

echo "== build =="
cd src
xcodegen generate
echo "MIRROR_EXTENSION flags in pbxproj: $(grep -c MIRROR_EXTENSION JiheDrive.xcodeproj/project.pbxproj || true)"
set +e
xcodebuild -project JiheDrive.xcodeproj -scheme JiheDrive -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  IPHONEOS_DEPLOYMENT_TARGET=16.0 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build 2>&1 | tee build.log
XCODE_STATUS=$?
set -e
cp build.log "$ROOT/build.log" 2>/dev/null || true
echo "xcodebuild exit status: $XCODE_STATUS"

if [ "$XCODE_STATUS" -ne 0 ]; then
  echo "BUILD FAILED: xcodebuild exit $XCODE_STATUS"
  grep -E ": error: " build.log | head -40 || true
  tail -60 build.log || true
  exit 1
fi

APP="$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name '*.app' | head -1)"
if [ -z "$APP" ]; then
  echo "BUILD FAILED: no .app produced"
  tail -60 build.log || true
  exit 1
fi

echo "minimum os: $(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$APP/Info.plist" 2>/dev/null || echo unknown)"
echo "bundle version: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist" 2>/dev/null || echo unknown)"

# 把 App Group entitlement 真正写进二进制：否则 TrollStore 装完拿不到 group 容器，桌面小组件读不到快照。
APPEX="$APP/PlugIns/JiheDriveWidget.appex"
if [ -d "$APPEX" ]; then
  echo "widget appex: yes"
  codesign --force --sign - --timestamp=none \
    --entitlements JiheDriveWidget/JiheDriveWidget.entitlements "$APPEX" || true
else
  echo "widget appex: MISSING"
fi
codesign --force --sign - --timestamp=none \
  --entitlements JiheDrive/JiheDrive.entitlements "$APP" || true
echo "app entitlements:"; codesign -d --entitlements :- "$APP" 2>/dev/null || true
echo "appex entitlements:"; codesign -d --entitlements :- "$APPEX" 2>/dev/null || true

rm -rf Payload JiheDrive-16.0-unsigned.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qry JiheDrive-16.0-unsigned.ipa Payload
cd "$ROOT"
mv src/JiheDrive-16.0-unsigned.ipa ./JiheDrive-16.0-unsigned.ipa
cp src/build.log ./build.log 2>/dev/null || true
ls -lh JiheDrive-16.0-unsigned.ipa

echo "== publish sources =="
mkdir -p _publish
python3 -m zipfile -e src.zip _publish || ditto -x -k src.zip _publish
rm -rf src src.zip
cp -R _publish/. .
rm -rf _publish
printf '%s\n' 'JiheDrive-16.0-unsigned.ipa' 'build.log' >> .git/info/exclude
git config user.name "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
git add -A
git commit -m "Publish iOS 16.0 sources" || true
git push || echo "push skipped"
echo "== done =="
