#!/bin/bash
# Build, sign and install ~/Applications/n4-touchstudio.app, and register it as a service.
# Run in Terminal on the Mac: over SSH the keychain is locked and the signature would be
# ad-hoc, which loses the camera permission on every rebuild.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP=dist/n4-touchstudio.app
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS"
cp .build/release/n4-touchstudio "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
cp -R Resources "$APP/Contents/"
ID=${N4_SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')}
sign() { codesign --force --options runtime --entitlements n4-touchstudio.entitlements --sign "$1" "$APP"; }
if [ -n "$ID" ] && sign "$ID" 2>/dev/null; then echo "signed with $ID"
else sign - && echo "signed ad-hoc: run this script in Terminal on the Mac for a lasting signature"; fi
codesign --verify --strict "$APP"
mkdir -p ~/Applications
rsync -a --delete "$APP/" ~/Applications/n4-touchstudio.app/
echo "installed ~/Applications/n4-touchstudio.app"
bash scripts/n4-touchstudio install
