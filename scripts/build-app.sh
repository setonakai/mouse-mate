#!/bin/bash
# MouseMate.app を build/ に作る。
#   ./scripts/build-app.sh         … 本番用 build/MouseMate.app
#   ./scripts/build-app.sh trial   … 観察・お試し用 build/MouseMateTrial.app
#     （本番とは別の名前・別の ID。許可や設定が本番と混ざらず、ログイン時の自動起動にも登録しない）
set -euo pipefail
cd "$(dirname "$0")/.."
KIND="${1:-normal}"

swift build -c release --product MouseMate
BIN="$(swift build -c release --show-bin-path)/MouseMate"

if [[ "$KIND" == "trial" ]]; then
  APP="build/MouseMateTrial.app"
else
  APP="build/MouseMate.app"
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MouseMate"
cp Packaging/Info.plist "$APP/Contents/Info.plist"
if [[ "$KIND" == "trial" ]]; then
  PB=/usr/libexec/PlistBuddy
  $PB -c "Set :CFBundleIdentifier io.github.setonakai.MouseMate.trial" "$APP/Contents/Info.plist"
  $PB -c "Set :CFBundleName MouseMateTrial" "$APP/Contents/Info.plist"
  $PB -c "Set :CFBundleDisplayName MouseMate（お試し）" "$APP/Contents/Info.plist"
fi

# 自分の Mac で使うための署名（Apple の開発者証明書は使わない「アドホック署名」）。
codesign --force --sign - --options runtime --timestamp=none "$APP"
codesign --verify --verbose "$APP"
echo "作成しました: $APP"
