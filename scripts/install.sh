#!/bin/bash
# ビルドして /Applications に入れ、起動する。
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

# 旧名「MouseVoiceButton」が入っていれば取り除く（設定は MouseMate が初回起動時に引き継ぐ）
remove_old_name() {
  local OLD_ID="io.github.setonakai.MouseVoiceButton"
  if [[ -d /Applications/MouseVoiceButton.app ]] || pgrep -x MouseVoiceButton >/dev/null; then
    osascript -e "tell application id \"$OLD_ID\" to quit" >/dev/null 2>&1 || true
    sleep 1
    pkill -x MouseVoiceButton 2>/dev/null || true
    rm -rf /Applications/MouseVoiceButton.app
    tccutil reset Accessibility "$OLD_ID" >/dev/null 2>&1 || true
    tccutil reset ListenEvent "$OLD_ID" >/dev/null 2>&1 || true
    echo "旧名の MouseVoiceButton.app を取り除きました。"
  fi
}

# 動いていれば終了させる（押しっぱなしのキーはアプリが終了時に離す）
osascript -e 'tell application id "io.github.setonakai.MouseMate" to quit' >/dev/null 2>&1 || true
sleep 1
pkill -x MouseMate 2>/dev/null || true
sleep 1

remove_old_name
rm -rf /Applications/MouseMate.app
cp -R build/MouseMate.app /Applications/
echo "/Applications/MouseMate.app に入れました。起動します。"
open /Applications/MouseMate.app
