#!/bin/bash
# 観察モード・お試しモードで MouseMate を起動する（/Applications には入れない）。
#   ./scripts/run-mode.sh observe   … 観察モード（何も変更しない。表示だけ）
#   ./scripts/run-mode.sh trial     … お試しモード（本番と同じ動きを 10 分だけ）
set -euo pipefail
cd "$(dirname "$0")/.."
MODE="${1:-observe}"
if [[ "$MODE" != "observe" && "$MODE" != "trial" ]]; then
  echo "使い方: $0 observe|trial"; exit 2
fi

if pgrep -x MouseMate >/dev/null; then
  echo "MouseMate がすでに動いています。二重に反応しないよう、起動をやめました。"
  echo "メニューバーの MouseMate から終了（お試し中なら「今すぐ止める」か ⌃⌥⌘.）してから、もう一度開いてください。"
  exit 1
fi

APP="build/MouseMateTrial.app"
BIN="$APP/Contents/MacOS/MouseMate"
# ソースが変わったときだけ作り直す（作り直すと macOS の許可を出し直す必要があるため）
if [[ ! -x "$BIN" ]] || [[ -n "$(find Sources Packaging Package.swift -newer "$BIN" -print -quit)" ]]; then
  echo "アプリを準備しています（初回は 1〜2 分かかります）…"
  if ! ./scripts/build-app.sh trial > build-trial.log 2>&1; then
    echo "準備に失敗しました。build-trial.log の最後:"; tail -20 build-trial.log; exit 1
  fi
fi

open -n "$APP" --args "--$MODE"
if [[ "$MODE" == "observe" ]]; then
  echo "観察モードで起動しました。画面右上の窓に「本番なら何をするか」が出ます（実際には何も変更しません）。"
else
  echo "お試しモードで起動しました。10 分で自動で終わります。止めたいときは ⌃⌥⌘.（Control+Option+Command+ピリオド）か、メニューバーの「今すぐ止める」。"
fi
