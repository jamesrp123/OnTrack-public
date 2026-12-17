#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/ontrack-home.XXXXXX")
trap 'rm -rf "$work"' EXIT
cp Tests/home.swift "$work/main.swift"
swiftc -module-cache-path "${TMPDIR:-/tmp}/ontrack-swift-cache" \
  Shared/{HomeLaunch,Govee,GoveeNearby,TVRemote,Spotify}.swift "$work/main.swift" -o "$work/check"
"$work/check" Shared/lg-webos-pairing.json
