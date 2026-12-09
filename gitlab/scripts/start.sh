#!/usr/bin/env bash
# 起動する。初回はフォルダ作成から root の初期パスワード表示まで行う。
# 使い方: bash scripts/start.sh
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

init_dirs
info "コンテナを起動します（GitLab: $(env_get GITLAB_VERSION)）"
docker compose up -d
wait_healthy

print_root_password

echo
print_urls
