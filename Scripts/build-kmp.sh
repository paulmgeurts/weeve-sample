#!/bin/bash
# Builds the local shared XCFramework consumed by Packages/WeeveKMP.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEFAULT_JAVA_HOME="$HOME/Library/Java/JavaVirtualMachines/ms-17.0.16/Contents/Home"

if [[ ! -x "${JAVA_HOME:-}/bin/java" ]]; then
  export JAVA_HOME="$DEFAULT_JAVA_HOME"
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
