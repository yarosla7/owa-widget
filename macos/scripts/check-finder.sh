#!/bin/bash
# Run Finder update tests with a temporary key and a synthetic app.
set -euo pipefail
cd "$(dirname "$0")/.."
bin=${1:-.build/debug}
stage=$(mktemp -d "$PWD/.build/finder-check.XXXXXX")
trap 'rm -rf "$stage"' EXIT
swiftc -target "$(uname -m)-apple-macosx13.0" -parse-as-library -swift-version 6 -I "$bin/Modules" \
    -module-cache-path "$PWD/.build/planner-cache" scripts/check-finder.swift \
    "$bin"/OWAWidget.build/*.swift.o "$bin"/KeyboardShortcuts.build/*.swift.o \
    -o "$stage/FinderChecks"
"$stage/FinderChecks"
