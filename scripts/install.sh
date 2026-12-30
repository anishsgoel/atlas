#!/bin/sh
# Builds Atlas, signs it with your Apple Development certificate, and installs
# it in /Applications. Needs Xcode, Node, Bun and CocoaPods.
set -e
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export PATH="/opt/homebrew/bin:$PATH" LANG=en_US.UTF-8 SENTRY_DISABLE_AUTO_UPLOAD=true

if ! security find-identity -v -p codesigning | grep -q "Apple Development"; then
  echo "No valid Apple Development certificate. Create one in Xcode > Settings > Accounts." >&2
  exit 1
fi
team=$(security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject |
  sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p')

bun install --frozen-lockfile
(cd macos && { cmp -s Podfile.lock Pods/Manifest.lock || pod install; })

build=macos/build/install
mkdir -p "$build"
app="$build/Build/Products/Release/Atlas.app"
# Xcode does not sign again when only the JavaScript changed, so start fresh
rm -rf "$app"
echo "Building, see $build/build.log"
if ! xcodebuild -workspace macos/sol.xcworkspace -scheme release -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$build" ONLY_ACTIVE_ARCH=YES \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Development" DEVELOPMENT_TEAM="$team" \
  build > "$build/build.log" 2>&1; then
  grep -E "error:" "$build/build.log" | sort -u >&2
  exit 1
fi

codesign --verify --deep --strict "$app"
pkill -x Atlas 2>/dev/null && sleep 1
rm -rf /Applications/Atlas.app
ditto "$app" /Applications/Atlas.app
# Right after replacing the app, macOS may need a moment before it can open it
open /Applications/Atlas.app 2>/dev/null || { sleep 2; open /Applications/Atlas.app; }
echo "Installed Atlas in /Applications"
