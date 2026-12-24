#!/bin/bash
# ダブルクリックでお試しモードを起動（本番と同じ動きを 10 分だけ。⌃⌥⌘S で即終了）
cd "$(dirname "$0")/.." && ./scripts/run-mode.sh trial
