#!/bin/bash
# Verifies Kotlin tests, Android compilation, XCFramework generation, and Swift consumption.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [[ ! -x "${JAVA_HOME:-}/bin/java" ]]; then
  JAVA_17_HOME="$(/usr/libexec/java_home -v 17 2>/dev/null || true)"
  if [[ ! -x "$JAVA_17_HOME/bin/java" ]]; then
    echo "JDK 17 is required. Set JAVA_HOME to a JDK 17 installation." >&2
    exit 1
  fi
  export JAVA_HOME="$JAVA_17_HOME"
fi

"$ROOT/KMP/gradlew" -p "$ROOT/KMP" \
  :shared:macosArm64Test \
  :shared:compileAndroidMain
"$ROOT/Scripts/build-kmp.sh" release
"$ROOT/Scripts/audit-kmp-interface.sh"
swift test --package-path "$ROOT/Packages/WeeveKMP"
