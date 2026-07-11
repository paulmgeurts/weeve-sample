#!/bin/bash
# Builds the local shared XCFramework consumed by Packages/WeeveKMP.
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

CONFIGURATION="${1:-release}"
case "$CONFIGURATION" in
  debug)
    TASK=assembleWeeveSharedDebugXCFramework
    ;;
  release)
    TASK=assembleWeeveSharedReleaseXCFramework
    ;;
  *)
    echo "Usage: $0 [debug|release]" >&2
    exit 2
    ;;
esac

"$ROOT/KMP/gradlew" -p "$ROOT/KMP" ":shared:$TASK"

SOURCE="$ROOT/KMP/shared/build/XCFrameworks/$CONFIGURATION/WeeveShared.xcframework"
DESTINATION="$ROOT/Packages/WeeveKMP/Artifacts/WeeveShared.xcframework"
mkdir -p "$(dirname "$DESTINATION")"
rsync -a --delete "$SOURCE/" "$DESTINATION/"
