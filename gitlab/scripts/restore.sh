#!/usr/bin/env bash
# スナップショットの状態に戻す（.env と docker-compose.yml、改造イメージの docker-compose.override.yml もその時点のものに戻る）。
# 使い方: bash scripts/restore.sh snapshots/lab-YYYYMMDD-HHMMSS.tgz
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

FILE="${1:-}"
if [ -z "$FILE" ] || [ ! -f "$FILE" ]; then
  echo "使い方: bash scripts/restore.sh snapshots/lab-YYYYMMDD-HHMMSS.tgz"
  echo
  echo "利用できるスナップショット:"
  ls -1t snapshots/*.tgz 2>/dev/null || echo "  （なし）"
  exit 1
fi

confirm "現在のデータを破棄して $FILE の状態に戻します。"

info "停止します"
docker compose down
info "現在のデータを削除して復元します"
sudo rm -rf gitlab runner
# override はスナップショットに入っていれば戻り、入っていなければ公式イメージで起動する（スナップショットの時点と同じ）
rm -f docker-compose.override.yml
sudo tar xzf "$FILE"
info "起動します"
docker compose up -d
wait_healthy
