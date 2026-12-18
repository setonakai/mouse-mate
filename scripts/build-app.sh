#!/bin/bash
# MouseMate.app を build/ に作る。
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product MouseMate
BIN="$(swift build -c release --show-bin-path)/MouseMate"

APP="build/MouseMate.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MouseMate"
cp Packaging/Info.plist "$APP/Contents/Info.plist"

# 自分の Mac で使うための署名（Apple の開発者証明書は使わない「アドホック署名」）。
codesign --force --sign - --options runtime --timestamp=none "$APP"
codesign --verify --verbose "$APP"
echo "作成しました: $APP"
