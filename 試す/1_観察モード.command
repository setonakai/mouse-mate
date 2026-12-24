#!/bin/bash
# ダブルクリックで観察モードを起動（何も変更せず、本番なら何をするかを表示するだけ）
cd "$(dirname "$0")/.." && ./scripts/run-mode.sh observe
