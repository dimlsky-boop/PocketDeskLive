#!/bin/zsh
set -eu
cd -- "${0:A:h}"
mkdir -p PocketDesk514.app/Contents/MacOS
cp Info.plist PocketDesk514.app/Contents/Info.plist
mkdir -p PocketDesk514.app/Contents/Resources
cp Samples/园区知识模板.csv PocketDesk514.app/Contents/Resources/hangzhou.csv
cp Samples/show.png PocketDesk514.app/Contents/Resources/show.png
cache="$(mktemp -d)"
trap 'rm -rf -- "$cache"' EXIT
swiftc -whole-module-optimization -swift-version 5 -module-cache-path "${SWIFT_CACHE:-$cache}" -Onone -parse-as-library Sources/*.swift -o PocketDesk514.app/Contents/MacOS/PocketDesk
codesign --force --sign - PocketDesk514.app
codesign --verify --strict PocketDesk514.app
echo "PocketDesk514.app 已构建。"
