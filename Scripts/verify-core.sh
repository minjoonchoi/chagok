#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift --version
swift test -j 4
swiftc -typecheck -swift-version 5 -strict-concurrency=targeted Chagok/Core/*.swift
swiftc -frontend -parse Chagok/*.swift Chagok/*/*.swift Tests/*.swift UITests/*.swift
plutil -lint -- Chagok/Info.plist Chagok.xcodeproj/project.pbxproj
python3 Scripts/check_project.py
tmpdir="$(mktemp -d)"
trap 'rm -f "$tmpdir/chagok-capture"; rmdir "$tmpdir"' EXIT
swiftc -parse-as-library Chagok/Core/*.swift Scripts/check-capture.swift -o "$tmpdir/chagok-capture"
"$tmpdir/chagok-capture"
