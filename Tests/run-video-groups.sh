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
# Exercise the exact playback geometry, navigation and watch-history model
# without instantiating the UIKit screen or touching any real watch history.
echo 'import SwiftUI' >> "$work/Models.swift"
awk '/^struct EpisodeQueue /{keep=1} /^struct PlayerScreen:/{keep=0} keep{print}' PotatoVideo/PlayerScreen.swift >> "$work/Models.swift"
awk '/^struct Watched:/{keep=1} /^@MainActor final class LocalLibrary:/{keep=0} keep{print}' PotatoVideo/Library.swift >> "$work/Models.swift"
swiftc "$work/Models.swift" Tests/VideoGroupTests.swift -o "$work/test-groups"
"$work/test-groups"
