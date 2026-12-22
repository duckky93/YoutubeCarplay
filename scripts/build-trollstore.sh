#!/usr/bin/env bash
# Builds an unsigned .tipa for TrollStore, fake-signed with CarPlay entitlements, so the app can
# draw the YouTube player full screen on the car display. Run on a Mac with Xcode, XcodeGen, ldid:
#   brew install xcodegen ldid
#   ./scripts/build-trollstore.sh          # car screen mode (APTV-style, iOS 26.4+)
#   ./scripts/build-trollstore.sh nav      # map window mode (CarTube-style)
# Then AirDrop build/YoutubeCarplay.tipa to the iPhone and open it with TrollStore.
# TrollStore only runs on some iOS versions (14.0 - 16.6.1, 16.7 RC, 17.0); check before trying.
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "Missing xcodegen: brew install xcodegen" >&2; exit 1; }
command -v ldid >/dev/null || { echo "Missing ldid: brew install ldid" >&2; exit 1; }

if [ "${1:-}" = "nav" ]; then
  TARGET=YoutubeCarplayNav; ENTITLEMENTS=YoutubeCarplay/Resources/CarPlayWindow.entitlements
else
  TARGET=YoutubeCarplay; ENTITLEMENTS=YoutubeCarplay/Resources/CarPlayVideoWindow.entitlements
fi

xcodegen
rm -rf build/trollstore
xcodebuild \
  -project YoutubeCarplay.xcodeproj \
  -target "$TARGET" \
  -configuration Release \
  -sdk iphoneos \
  SYMROOT="$PWD/build/trollstore" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build

APP="build/trollstore/Release-iphoneos/$TARGET.app"
# Fake-sign the binary with the entitlements; TrollStore keeps them when it installs the app.
ldid -S"$ENTITLEMENTS" "$APP/$TARGET"

rm -rf build/trollstore/Payload build/YoutubeCarplay.tipa
mkdir -p build/trollstore/Payload
cp -R "$APP" build/trollstore/Payload/
(cd build/trollstore && zip -qry ../YoutubeCarplay.tipa Payload)
echo "Done: build/YoutubeCarplay.tipa"
