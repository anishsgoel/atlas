#!/bin/sh
# Builds the Atlas download for Apple silicon: scripts/release.sh 1.0.0
# Signs with the certificate in ~/.config/atlas-release. Keep that certificate:
# scripts/get.sh only accepts it, and with it people keep the permissions they
# gave Atlas when they update.
set -e
cd "$(dirname "$0")/.."
version="${1:?Usage: scripts/release.sh <version>}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export PATH="/opt/homebrew/bin:$PATH" LANG=en_US.UTF-8 SENTRY_DISABLE_AUTO_UPLOAD=true
keys="$HOME/.config/atlas-release"
build=macos/build/release
app="$build/Atlas.app"

bun install --frozen-lockfile
(cd macos && { cmp -s Podfile.lock Pods/Manifest.lock || pod install; })
mkdir -p "$build"
rm -rf "$app" "$build/Build/Products/Release/Atlas.app"
echo "Building, see $build/build.log"
if ! xcodebuild -workspace macos/sol.xcworkspace -scheme release -configuration Release \
  -destination "platform=macOS,arch=arm64" -derivedDataPath "$build" ONLY_ACTIVE_ARCH=YES \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO build > "$build/build.log" 2>&1; then
  grep -E "error:" "$build/build.log" | sort -u >&2
  exit 1
fi
ditto "$build/Build/Products/Release/Atlas.app" "$app"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"

# A temporary keychain, so the certificate never has to be in the login one
keychain="$(mktemp -d)/release.keychain-db"
password="$(cat "$keys/password")"
cleanup() { security delete-keychain "$keychain" 2>/dev/null || true; }
trap cleanup EXIT
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$keys/signing.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" > /dev/null
identity="$(openssl x509 -in "$keys/cert.pem" -noout -fingerprint -sha1 | sed 's/.*=//;s/://g')"

# The build leaves a "downloaded from the internet" mark on one file
xattr -cr "$app"
# Debug symbols hold paths from this Mac and are not needed to run
strip -S -x "$app/Contents/MacOS/Atlas"
# Inner code first. No hardened runtime: it only loads libraries signed by an
# Apple team, and is only required for notarization.
for code in "$app"/Contents/Resources/*.bundle "$app/Contents/Frameworks/hermes.framework" \
  "$app/Contents/Library/LoginItems/LaunchAtLoginHelper.app" "$app"; do
  [ -e "$code" ] || continue
  codesign --force --options 0 --timestamp=none --preserve-metadata=identifier,entitlements \
    --keychain "$keychain" --sign "$identity" "$code"
done
codesign --verify --deep --strict "$app"

rm -f "$build/Atlas.zip"
ditto -c -k --keepParent "$app" "$build/Atlas.zip"
echo "Built $build/Atlas.zip ($version). To publish it:"
echo "  gh release create v$version $build/Atlas.zip --repo anishsgoel/atlas"
