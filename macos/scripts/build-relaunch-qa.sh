#!/bin/bash
# Build a temporary GUI runner. Launch the printed .app in Finder, in an ordinary login session.
set -euo pipefail
cd "$(dirname "$0")/.."
bin=${1:-.build/debug}
stage=$(mktemp -d "$PWD/.build/OWA-QA-XXXXXX")
id="local.owa.qa.$(uuidgen)"
cat > "$stage/main.swift" <<'PROBE'
import Foundation
import AppKit
let app = NSApplication.shared
let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as! String
guard Bundle.main.bundleIdentifier?.hasPrefix("local.owa.qa.") == true else { exit(2) }
let settings = UserDefaults.standard
if version == "1.0.0" {
    settings.set("teal", forKey: "planner.tint")
    settings.set(false, forKey: "planner.showUnanswered")
    guard settings.synchronize() else { exit(3) }
}
let tint = settings.string(forKey: "planner.tint") ?? "missing"
let counters = settings.object(forKey: "planner.showUnanswered") as? Bool ?? true
let receipt = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("receipt")
let line = [version, tint, String(counters), String(ProcessInfo.processInfo.processIdentifier)].joined(separator: "|")
try line.write(to: receipt, atomically: true, encoding: .utf8)
if version == "1.2.0" { exit(4) }
DispatchQueue.main.asyncAfter(deadline: .now()+3) { NSApp.terminate(nil) }
app.run()
PROBE
swiftc -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$PWD/.build/planner-cache" "$stage/main.swift" -o "$stage/Probe"
swiftc -target "$(uname -m)-apple-macosx13.0" -parse-as-library -swift-version 6 -I "$bin/Modules" \
    -module-cache-path "$PWD/.build/planner-cache" scripts/relaunch-qa.swift \
    "$bin"/OWAWidget.build/*.swift.o "$bin"/KeyboardShortcuts.build/*.swift.o \
    -o "$stage/RelaunchQA"
bundle() {
    local app="$stage/$1.app" exe=$2 identity=$3 version=$4 agent=$5
    mkdir -p "$app/Contents/MacOS"
    cp "$stage/$exe" "$app/Contents/MacOS/$exe"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$exe</string>
<key>CFBundleExecutable</key><string>$exe</string>
<key>CFBundleIdentifier</key><string>$identity</string>
<key>LSUIElement</key><$agent/>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleShortVersionString</key><string>$version</string>
</dict></plist>
PLIST
    printf "APPL????" > "$app/Contents/PkgInfo"
    codesign -s - "$app"
    codesign --verify --strict "$app"
}
bundle Live/Probe Probe "$id.probe" 1.0.0 true
bundle Next/Probe Probe "$id.probe" 1.1.0 true
bundle Fail/Probe Probe "$id.probe" 1.2.0 true
bundle RelaunchQA RelaunchQA "$id" 1.0.0 false
echo "$stage/RelaunchQA.app"
