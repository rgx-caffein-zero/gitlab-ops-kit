#!/usr/bin/env bash
# GitLab をバージョンアップする。直前にスナップショットを取る。
# 事前に GitLab 19 のアップグレードノートで、飛ばしてはいけない中間バージョンがないか確認すること。
#   https://docs.gitlab.com/update/versions/gitlab_19_changes/
# 使い方: bash scripts/upgrade.sh 19.7.0-ce.0
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

NEW="${1:-}"
CURRENT="$(env_get GITLAB_VERSION)"
if [ -z "$NEW" ]; then
  echo "使い方: bash scripts/upgrade.sh <新しいタグ>   例: bash scripts/upgrade.sh 19.7.0-ce.0"
  echo "現在のバージョン: $CURRENT"
  exit 1
fi

confirm "GitLab を $CURRENT から $NEW に上げます（ダウングレードはできません）。"

snapshot
info "イメージを取得します: gitlab/gitlab-ce:$NEW"
env_set GITLAB_VERSION "$NEW"
if ! docker compose pull gitlab; then
  echo "エラー: イメージを取得できませんでした。タグ名を確認してください。.env を元に戻します。"
  env_set GITLAB_VERSION "$CURRENT"
  docker compose up -d
  exit 1
fi
docker compose up -d
wait_healthy

echo
info "管理エリア > モニタリング >「バックグラウンド移行」がすべて完了してから、次のバージョンアップに進んでください。"
