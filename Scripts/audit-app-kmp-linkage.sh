#!/bin/bash
# Verifies Kotlin code is statically linked even though Xcode emits a codeless framework stub.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <app-main-binary> <bundled-WeeveShared-binary>" >&2
  exit 2
fi

APP_BINARY="$1"
STUB_BINARY="$2"
APP_SYMBOLS="$(mktemp)"
STUB_SYMBOLS="$(mktemp)"
trap 'rm -f "$APP_SYMBOLS" "$STUB_SYMBOLS"' EXIT

if otool -L "$APP_BINARY" | rg -q 'WeeveShared'; then
  echo "App unexpectedly has a dynamic WeeveShared load command." >&2
  exit 1
fi

nm -gU "$STUB_BINARY" > "$STUB_SYMBOLS" 2>/dev/null || true
if [[ -s "$STUB_SYMBOLS" ]]; then
  echo "Bundled WeeveShared stub unexpectedly exports symbols." >&2
  exit 1
fi

nm -gU "$APP_BINARY" > "$APP_SYMBOLS"
if ! rg -q 'WeeveShared' "$APP_SYMBOLS"; then
  echo "App binary does not contain statically linked WeeveShared symbols." >&2
  exit 1
fi
