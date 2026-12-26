#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -f "$work/session" "$work/engine"; rmdir "$work"' EXIT

swiftc PotatoVideo/Domain/*.swift PotatoVideo/Playback/*.swift PotatoVideo/Playback/Engine/*.swift \
    Tests/PlaybackSessionTests.swift -o "$work/session"
"$work/session" "$PWD/Tests/Media/local.mp4"
swiftc PotatoVideo/Playback/Engine/*.swift Tests/OfflinePlaybackRecoveryTests.swift -o "$work/engine"
python3 Tests/serve_fixture.py "$work/engine"
