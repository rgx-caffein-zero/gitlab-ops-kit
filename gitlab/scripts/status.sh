#!/usr/bin/env bash
# 状態をまとめて表示する（不調時の確認用）。
# 使い方: bash scripts/status.sh
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

info "コンテナ"
docker compose ps
echo
info "WSL のメモリ"
free -h
echo
info "ディスク使用量"
sudo du -sh gitlab runner snapshots 2>/dev/null || true
echo
if docker ps --format '{{.Names}}' | grep -qx gitlab; then
  info "GitLab 内部サービス"
  docker exec gitlab gitlab-ctl status || true
fi
