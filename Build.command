#!/bin/zsh
set -eu
cd -- "${0:A:h}"
mkdir -p PocketDesk56.app/Contents/MacOS
cp Info.plist PocketDesk56.app/Contents/Info.plist
mkdir -p PocketDesk56.app/Contents/Resources
cp Samples/园区演练问答.csv PocketDesk56.app/Contents/Resources/park-demo.csv
cache="$(mktemp -d)"
trap 'rm -rf -- "$cache"' EXIT
swiftc -j 4 -swift-version 5 -module-cache-path "${SWIFT_CACHE:-$cache}" -Onone -parse-as-library Sources/*.swift -o PocketDesk56.app/Contents/MacOS/PocketDesk
codesign --force --sign - PocketDesk56.app
codesign --verify --strict PocketDesk56.app
echo "PocketDesk56.app 已构建。"
