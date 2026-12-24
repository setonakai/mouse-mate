#!/bin/bash
# 観察・お試しの片付け: 動いていれば止め、お試し用アプリが受けた許可（アクセシビリティ・入力監視）を消す。
# 本番の MouseMate（/Applications）の許可や設定には触らない。
set -uo pipefail
cd "$(dirname "$0")/.."
ID="io.github.setonakai.MouseMate.trial"

# 動いていれば止める（終了時に押し続けのキーはすべて離す）
osascript -e "tell application id \"$ID\" to quit" >/dev/null 2>&1 || true
sleep 1
pkill -f "MouseMateTrial.app/Contents/MacOS/MouseMate" 2>/dev/null || true

tccutil reset Accessibility "$ID" >/dev/null 2>&1 && echo "アクセシビリティの許可を消しました。" || echo "アクセシビリティの許可はありませんでした。"
tccutil reset ListenEvent "$ID" >/dev/null 2>&1 && echo "入力監視の許可を消しました。" || echo "入力監視の許可はありませんでした。"

if [[ "${1:-}" == "--all" ]]; then
  defaults delete "$ID" >/dev/null 2>&1 || true
  rm -rf build/MouseMateTrial.app
  echo "お試し用の設定とアプリ（build/MouseMateTrial.app）も消しました。"
fi
echo "片付けが終わりました。システム設定の一覧に「MouseMate（お試し）」や「MouseMateTrial」が残っていたら「−」で消して構いません。"
