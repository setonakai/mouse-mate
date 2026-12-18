#!/bin/bash
# ビルドして /Applications に入れ、起動する。
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

# 動いていれば終了させる（押しっぱなしのキーはアプリが終了時に離す）
osascript -e 'tell application id "io.github.setonakai.MouseVoiceButton" to quit' >/dev/null 2>&1 || true
sleep 1
pkill -x MouseVoiceButton 2>/dev/null || true
sleep 1

rm -rf /Applications/MouseVoiceButton.app
cp -R build/MouseVoiceButton.app /Applications/
echo "/Applications/MouseVoiceButton.app に入れました。起動します。"
open /Applications/MouseVoiceButton.app
