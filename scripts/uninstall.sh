#!/bin/bash
# MouseMate を取り除く。
set -euo pipefail
ID="io.github.setonakai.MouseMate"

osascript -e "tell application id \"$ID\" to quit" >/dev/null 2>&1 || true
sleep 1
pkill -x MouseMate 2>/dev/null || true

# ログイン項目（自動起動）は、アプリを消すと macOS が自動で外します。
rm -rf /Applications/MouseMate.app

# 許可（アクセシビリティ・入力監視）の記録を消す
tccutil reset Accessibility "$ID" >/dev/null 2>&1 || true
tccutil reset ListenEvent "$ID" >/dev/null 2>&1 || true

# 設定を消す（残したいときは --keep-settings を付けて実行）
if [[ "${1:-}" != "--keep-settings" ]]; then
  defaults delete "$ID" >/dev/null 2>&1 || true
fi
# 旧名 MouseVoiceButton の残りも消す
pkill -x MouseVoiceButton 2>/dev/null || true
rm -rf /Applications/MouseVoiceButton.app
tccutil reset Accessibility io.github.setonakai.MouseVoiceButton >/dev/null 2>&1 || true
tccutil reset ListenEvent io.github.setonakai.MouseVoiceButton >/dev/null 2>&1 || true
if [[ "${1:-}" != "--keep-settings" ]]; then
  defaults delete io.github.setonakai.MouseVoiceButton >/dev/null 2>&1 || true
fi
echo "MouseMate を取り除きました。"
