#!/usr/bin/env bash
# 在 macOS 上一键产出未签名 ipa：./build-ipa.sh
# 前置：Xcode（16 及以上）、Homebrew
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "缺少 XcodeGen，先执行：brew install xcodegen"
  exit 1
fi

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "缺少 Xcode，请先安装 Xcode 并执行 sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi

xcodegen generate

rm -rf build Payload JiheDrive-16.0-unsigned.ipa

xcodebuild \
  -project JiheDrive.xcodeproj \
  -scheme JiheDrive \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  IPHONEOS_DEPLOYMENT_TARGET=16.0 \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build

APP=$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name 'JiheDrive.app' | head -1)
if [ -z "$APP" ]; then
  APP=$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name '*.app' | head -1)
fi
[ -n "$APP" ] || { echo "没有产物，请检查上面的编译日志"; exit 1; }

/usr/libexec/PlistBuddy -c "Print :MinimumOSVersion" "$APP/Info.plist" || true
/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Info.plist" || true

mkdir -p Payload
cp -R "$APP" Payload/
zip -qry JiheDrive-16.0-unsigned.ipa Payload

echo "已生成：$(pwd)/JiheDrive-16.0-unsigned.ipa"
