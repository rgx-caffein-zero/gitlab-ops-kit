#!/usr/bin/env bash
# 停止して、データ一式を snapshots/ に固めてから再起動する。
# 使い方: bash scripts/snapshot.sh
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

snapshot
info "再起動します"
docker compose up -d
wait_healthy
