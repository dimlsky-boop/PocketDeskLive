#!/bin/zsh
set -eu
cd -- "${0:A:h}"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
swiftc -whole-module-optimization -swift-version 5 -D STUDIO_TESTS -module-cache-path "${SWIFT_CACHE:-$tmp/cache}" Sources/*.swift Tests/*.swift -o "$tmp/check"
"$tmp/check" "$@"
