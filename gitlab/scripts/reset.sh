#!/usr/bin/env bash
# まっさらな状態に戻す（社用環境への適用リハーサル用）。
# 直前の状態は念のためスナップショットとして残す。
# 使い方: bash scripts/reset.sh
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

confirm "GitLab と Runner のデータをすべて削除し、初期状態から起動し直します（直前の状態はスナップショットに残します）。"

snapshot
info "データを削除します"
sudo rm -rf gitlab runner
init_dirs
info "初期状態で起動します"
docker compose up -d
wait_healthy

print_root_password
echo "    Runner は再登録が必要です（bash scripts/register-runner.sh）。"
