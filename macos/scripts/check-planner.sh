#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
bin=$1
frameworks=$2
swiftc -parse-as-library -swift-version 6 -I "$bin/Modules" -F "$frameworks" \
    -module-cache-path "$PWD/.build/planner-cache" \
    -Xlinker -rpath -Xlinker "$frameworks" scripts/check-planner.swift \
    "$bin"/OWAWidget.build/*.swift.o "$bin"/KeyboardShortcuts.build/*.swift.o \
    -o "$bin/PlannerChecks"
"$bin/PlannerChecks"
