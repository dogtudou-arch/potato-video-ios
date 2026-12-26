#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -f "$work"/test-*; rmdir "$work"' EXIT

# Compile the production sources directly. Stores receive throwaway defaults.
check() {
  local target="$1"
  shift
  swiftc PotatoVideo/Domain/*.swift "$@" "Tests/$target"Tests.swift -o "$work/test-$target"
  "$work/test-$target"
}

check VideoGroup PotatoVideo/Features/Player/PlaybackCanvas.swift
check FavoritesStore PotatoVideo/Features/Favorites/FavoritesStore.swift
check HistoryStore PotatoVideo/Features/History/LocalLibrary.swift
check DownloadIndex PotatoVideo/Features/Downloads/{DownloadIndex,LocalMedia}.swift
check DetailViewModel PotatoVideo/Features/Details/DetailViewModel.swift
