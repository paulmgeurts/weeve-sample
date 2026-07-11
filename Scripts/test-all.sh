#!/bin/bash
# Runs every package's test suite on the Mac host — the fast pre-commit gate.
# App-target build verification: see AGENTS.md.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "=== Kotlin/Android/XCFramework/Swift interop ==="
./Scripts/test-kmp.sh

PACKAGES=(WeeveCore WeeveSync WeeveAI WeeveKMPBridge WeeveFeatures)

for package in "${PACKAGES[@]}"; do
  echo "=== swift test: $package ==="
  (cd "Packages/$package" && swift test)
done

echo "=== swift build: WeeveDesignSystem (no tests yet) ==="
(cd Packages/WeeveDesignSystem && swift build)

echo "All package suites passed."
