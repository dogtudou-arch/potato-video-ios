#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -f "$work/Models.swift" "$work/test-groups"; rmdir "$work"' EXIT

# Use the production models without compiling the iOS-only networking and device code on macOS.
awk '
  /^import Foundation$/ { print }
  /^struct Source:/ { keep=1 }
  /^enum UsageWindow / { keep=0 }
  /^\/\/ MARK: - Video source groups/ { keep=1 }
  keep { print }
' PotatoVideo/VideoService.swift > "$work/Models.swift"
swiftc "$work/Models.swift" Tests/VideoGroupTests.swift -o "$work/test-groups"
"$work/test-groups"
