#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bin=${1:-.build/debug}
stage=$(mktemp -d "$PWD/.build/upgrade-probe.XXXXXX")
trap 'rm -rf "$stage"' EXIT
swiftc -target "$(uname -m)-apple-macosx13.0" -parse-as-library -swift-version 6 -I "$bin/Modules" \
    -module-cache-path "$PWD/.build/planner-cache" scripts/check-updates.swift \
    "$bin"/OWAWidget.build/*.swift.o "$bin"/KeyboardShortcuts.build/*.swift.o \
    -o "$stage/UpdateChecks"
if [[ "${2:-}" != --native-probe && "${2:-}" != --process-probe ]]; then
    "$stage/UpdateChecks"
    exit
fi
cat > "$stage/main.swift" <<'PROBE'
import AppKit
let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as! String
let marker = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("started-" + version)
try version.write(to: marker, atomically: true, encoding: .utf8)
if !CommandLine.arguments.contains("--process-probe") {
    let app = NSApplication.shared
    DispatchQueue.main.asyncAfter(deadline: .now()+2) { NSApp.terminate(nil) }
    app.run()
}
PROBE
swiftc -target "$(uname -m)-apple-macosx13.0" -module-cache-path "$PWD/.build/planner-cache" "$stage/main.swift" -o "$stage/Probe"
id="local.owa.upgrade-test.$(uuidgen)"
for v in 1.0.0 1.1.0; do
    app="$stage/$v/Probe.app"
    mkdir -p "$app/Contents/MacOS"
    cp "$stage/Probe" "$app/Contents/MacOS/Probe"
    cat > "$app/Contents/Info.plist" <<END
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Probe</string>
<key>CFBundleExecutable</key><string>Probe</string>
<key>CFBundleIdentifier</key><string>$id</string>
<key>LSUIElement</key><true/>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$v</string>
<key>CFBundleShortVersionString</key><string>$v</string>
</dict></plist>
END
    plutil -lint "$app/Contents/Info.plist"
    printf "APPL????" > "$app/Contents/PkgInfo"
    test -x "$app/Contents/MacOS/Probe"
    codesign -s - "$app"
    codesign --verify --strict "$app"
done
"$stage/UpdateChecks" "$stage/1.0.0/Probe.app" "$stage/1.1.0/Probe.app" "$2"
