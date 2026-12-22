#!/usr/bin/env bash
# Package only. The caller must explicitly request notarization with a local profile.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${OWA_UPDATE_PRIVATE_KEY:?Missing Ed25519 signing key}"
: "${OWA_UPDATE_PUBLIC_KEY:?Missing release pin}"
: "${NOTARY_PROFILE:?Missing Apple notarytool profile}"
[[ "${CODE_SIGN_IDENTITY:-}" == "Developer ID Application: "* ]] || exit 1
version=$(tr -d '[:space:]' < VERSION)
[[ "$version" =~ ^(0|[1-9][0-9]{0,5})(\.(0|[1-9][0-9]{0,5})){2}$ ]] || exit 1
archive="dist/OWAWidget-v$version-macos.zip"
mkdir -p dist
[[ ! -e "$archive" && ! -e "$archive.sig" ]] || exit 1
key="$OWA_UPDATE_PRIVATE_KEY"
unset OWA_UPDATE_PRIVATE_KEY
make release-bundle
app=Build/Live/OWAWidget.app
lipo "$app/Contents/MacOS/OWAWidget" -verify_arch arm64 x86_64
codesign --verify --strict --deep --all-architectures "$app"
test "$(/usr/libexec/PlistBuddy -c 'Print :OWAUpdatePublicKey' "$app/Contents/Info.plist")" = "$OWA_UPDATE_PUBLIC_KEY"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")" = com.owawidget.MacOwaWidget
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" = "$version"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto -c -k --keepParent "$app" "$stage/notary.zip"
xcrun notarytool submit "$stage/notary.zip" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute "$app"
ditto -c -k --keepParent "$app" "$archive"
OWA_UPDATE_PRIVATE_KEY="$key" node ../updates/sign.mjs "macos-v$version" "$archive"
echo "Prepared macos-v$version: $archive and $archive.sig"
