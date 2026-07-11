#!/bin/bash
# Checks the generated application-facing Swift API for required interop shape.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INTERFACE="$ROOT/Packages/WeeveKMP/Artifacts/WeeveShared.xcframework/macos-arm64/WeeveShared.framework/Versions/A/Modules/WeeveShared.swiftmodule/arm64-apple-macos.swiftinterface"
GENERATED_APP_SWIFT="$ROOT/KMP/shared/build/skie/binaries/releaseFramework/RELEASE/macosArm64/swift/generated/Shared"

if [[ ! -f "$INTERFACE" ]]; then
  echo "Missing generated Swift interface. Run ./Scripts/build-kmp.sh release first." >&2
  exit 1
fi

rg -q 'public func runInteropProbeUntilCancelled\(\) async throws' "$INTERFACE"
rg -q 'public func echoInteropRequest\(request: WeeveShared.InteropRequestDTO\) async throws -> WeeveShared.InteropOutcomeDTO' "$INTERFACE"
rg -q 'public func summarizeTranscript\(handle: Swift.String, configuration: WeeveShared.SummaryConfigurationDTO, request: WeeveShared.SummaryRequestDTO\) async throws -> WeeveShared.SummaryOutcomeDTO' "$INTERFACE"
rg -q 'public func closeSummaryClient\(handle: Swift.String\) async throws' "$INTERFACE"

if rg -q 'Kotlinx_coroutines_coreFlow' "$GENERATED_APP_SWIFT"; then
  echo "Application API unexpectedly exports a raw Kotlin Flow." >&2
  exit 1
fi
