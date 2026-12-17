#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp Tests/read-aloud-text.swift "$work/main.swift"
swiftc -module-cache-path "${TMPDIR:-/tmp}/ontrack-swift-cache" Shared/ReadAloudText.swift Shared/ReadAloudPronunciation.swift Shared/ReadAloudLayout.swift "$work/main.swift" -o "$work/check"
"$work/check"
