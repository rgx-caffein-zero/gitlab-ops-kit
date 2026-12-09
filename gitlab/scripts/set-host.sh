#!/usr/bin/env bash
# GitLab にアクセスするときのホスト名（IP アドレス）を変える。
# GitLab が画面のリンク・メール・git clone の URL に使う external_url を書き換え、GitLab を作り直して反映する（データは消えない）。
# 使い方:
#   bash scripts/set-host.sh 192.168.10.50   # 固定 IP でほかの PC からも使う（GPUPC など）
#   bash scripts/set-host.sh localhost       # 自分の PC だけで使う（元に戻す）
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

NEW_HOST="${1:-}"
if [ -z "$NEW_HOST" ]; then
  echo "使い方: bash scripts/set-host.sh <IP アドレスまたはホスト名>"
  echo "  今の設定: ${GITLAB_HOST}"
  if command -v hostname >/dev/null 2>&1; then
    echo "  この PC の IP アドレスの候補: $(hostname -I 2>/dev/null || true)"
  fi
  exit 1
fi

# http:// やポート番号は付けない（ホスト名か IP アドレスだけ）
if ! [[ "$NEW_HOST" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]]; then
  echo "エラー: 「$NEW_HOST」はホスト名・IP アドレスとして使えません。http:// や :8929 は付けずに指定してください。"
  exit 1
fi

if [ "$NEW_HOST" = "$GITLAB_HOST" ]; then
  info "すでに ${NEW_HOST} になっています。"
  exit 0
fi

info ".env の GITLAB_HOST を ${GITLAB_HOST} から ${NEW_HOST} に変えます"
env_set GITLAB_HOST "$NEW_HOST"
set_host_vars "$NEW_HOST"

info "GitLab のコンテナを作り直して設定を反映します（数分かかります。データはそのまま）"
docker compose up -d gitlab
wait_healthy

echo
print_urls
echo
echo "あわせて変えるもの:"
echo "  - ops-config/ops.env の GITLAB_API_URL を ${LAB_URL}/api/v4 にする"
echo "  - 手元に clone したリポジトリの URL: git remote set-url origin ${LAB_URL}/<グループ>/<リポジトリ>.git"
echo "  - ほかの PC から開けない場合は、この PC のファイアウォールで 8929（と必要なら 8025、2424）を許可する"
