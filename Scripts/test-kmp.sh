#!/bin/bash
# Verifies Kotlin tests, Android compilation, XCFramework generation, and Swift consumption.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULT_JAVA_HOME="$HOME/Library/Java/JavaVirtualMachines/ms-17.0.16/Contents/Home"

if [[ ! -x "${JAVA_HOME:-}/bin/java" ]]; then
  export JAVA_HOME="$DEFAULT_JAVA_HOME"
fi

"$ROOT/KMP/gradlew" -p "$ROOT/KMP" \
  :shared:macosArm64Test \
  :shared:compileAndroidMain
"$ROOT/Scripts/build-kmp.sh" release
"$ROOT/Scripts/audit-kmp-interface.sh"
swift test --package-path "$ROOT/Packages/WeeveKMP"
