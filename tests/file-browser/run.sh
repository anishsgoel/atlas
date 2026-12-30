#!/bin/sh
# Compiles the real file engine sources with the Command Line Tools and tests them.
set -e
cd "$(dirname "$0")/../.."
lib=macos/sol-macOS/lib
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -O -o "$out/test" tests/file-browser/main.swift \
  $lib/FileMatcher.swift $lib/FileEntry.swift $lib/FileSearchIndex.swift \
  $lib/FileSearchIndexer.swift $lib/SpotlightSearch.swift $lib/FileOperations.swift
"$out/test"
