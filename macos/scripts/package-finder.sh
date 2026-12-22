#!/bin/bash
# Prepare a local Finder build only. This command never publishes, installs or runs it.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 5 ]]; then
    echo "Usage: package-finder.sh public-pin build-number arm64-bin-dir intel-bin-dir new-output-dir" >&2
    exit 2
fi
pin=$1
build=$2
arm=$3
intel=$4
out=$5
version=$(tr -d '[:space:]' < VERSION)
[[ $version =~ ^(0|[1-9][0-9]{0,5})(\.(0|[1-9][0-9]{0,5})){2}$ ]]
[[ $build =~ ^[1-9][0-9]{0,8}$ ]]
[[ $pin =~ ^[A-Za-z0-9+/]{43}=$ ]]
[[ $pin == "$(printf '%s' "$pin" | /usr/bin/base64 -D | /usr/bin/base64)" ]]
[[ -x "$arm/OWAWidget" && -x "$intel/OWAWidget" ]]
mkdir -m 700 "$out"
app="$out/OWAWidget.app"
archive="$out/OWAWidget-v$version-macos.zip"
mkdir -p "$app/Contents/"{MacOS,Resources,Frameworks}
lipo -create "$arm/OWAWidget" "$intel/OWAWidget" -output "$app/Contents/MacOS/OWAWidget"
lipo "$app/Contents/MacOS/OWAWidget" -verify_arch arm64 x86_64
cp OWAWidget/Info.plist "$app/Contents/"
plist="$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.owawidget.MacOwaWidget' "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build" "$plist"
/usr/libexec/PlistBuddy -c "Add :OWAFinderUpdatePublicKey string $pin" "$plist"
[[ -z "$(/usr/libexec/PlistBuddy -c 'Print :OWAUpdatePublicKey' "$plist")" ]]
printf 'APPL????' >"$app/Contents/PkgInfo"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
cp -R OWAWidget/Resources/*.lproj OWAWidget/Resources/AppIcon.icns "$app/Contents/Resources/"
ditto "$arm/KeyboardShortcuts_KeyboardShortcuts.bundle" "$app/Contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle"
codesign --sign - --entitlements OWAWidget/OWAWidget-dev.entitlements --force "$app"
codesign --verify --strict --deep --all-architectures "$app"
ditto -c -k --keepParent "$app" "$archive"
(cd "$out" && shasum -a 256 "$(basename "$archive")" >SHA256SUMS.txt)
printf 'Local bundle and unsigned ZIP prepared. A Finder release also requires the detached signature.\n'
