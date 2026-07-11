#!/bin/bash
# Prepares a fresh checkout for Xcode in dependency-safe order.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is required. Install it with: brew install xcodegen" >&2
  exit 1
fi

echo "=== Build shared KMP XCFramework ==="
./Scripts/build-kmp.sh release

echo "=== Audit generated Swift interface ==="
./Scripts/audit-kmp-interface.sh

echo "=== Generate Xcode project ==="
xcodegen generate

echo "=== Resolve local Swift packages ==="
xcodebuild \
  -resolvePackageDependencies \
  -project Weeve.xcodeproj \
  -scheme WeeveMac

echo "Xcode workspace is ready: open Weeve.xcodeproj"
