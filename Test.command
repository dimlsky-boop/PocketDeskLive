#!/bin/zsh
set -eu
cd -- "${0:A:h}"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
swiftc -j 4 -swift-version 5 -D STUDIO_TESTS -module-cache-path "${SWIFT_CACHE:-$tmp/cache}" Sources/*.swift Tests/Checks.swift -o "$tmp/check"
"$tmp/check" "$@"
