#!/usr/bin/env bash
# 停止する（データは残る）。
# 使い方: bash scripts/stop.sh
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

info "コンテナを停止します"
docker compose down
