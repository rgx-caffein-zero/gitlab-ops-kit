#!/usr/bin/env bash
# 検証環境（gitlab-lab）を改造イメージに切り替える。
# 使い方: bash deploy-lab.sh ~/gitlab
#
# やること
#   1. gitlab-lab に docker-compose.override.yml を置き、gitlab のイメージを改造イメージに差し替える
#   2. config/ops_ext.yml を gitlab-lab/gitlab/config/ops_ext.yml（コンテナ内の /etc/gitlab/ops_ext.yml）に置く
#   3. gitlab コンテナを作り直す
#
# 元の公式イメージに戻すには: bash deploy-lab.sh ~/gitlab --revert
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

LAB="${1:-}"
MODE="${2:-}"
if [ -z "$LAB" ] || [ ! -f "$LAB/docker-compose.yml" ]; then
  echo "使い方: bash deploy-lab.sh <gitlab-lab のフォルダ> [--revert]"
  exit 1
fi

TAG="$IMAGE_TAG"
LAB_VERSION="$(grep '^GITLAB_VERSION=' "$LAB/.env" | cut -d= -f2 | tr -d '[:space:]')"

if [ "$MODE" = "--revert" ]; then
  echo "==> 公式イメージに戻します"
  rm -f "$LAB/docker-compose.override.yml"
  (cd "$LAB" && docker compose up -d gitlab)
  echo "    戻しました。/etc/gitlab/ops_ext.yml は残っていますが、公式イメージでは使われません。"
  exit 0
fi

if [ "$LAB_VERSION" != "$GITLAB_VERSION" ]; then
  echo "エラー: gitlab-lab の GitLab（${LAB_VERSION}）と改造イメージの元（${GITLAB_VERSION}）のバージョンが違います。"
  echo "        バージョンを揃えてから実行してください（データベースの移行の都合で、違うバージョンには切り替えられません）。"
  exit 1
fi

if ! docker image inspect "$TAG" >/dev/null 2>&1; then
  echo "エラー: イメージ ${TAG} がありません。先に bash build.sh を実行してください。"
  exit 1
fi

echo "==> 切り替える前にスナップショットを取ります"
(cd "$LAB" && bash scripts/snapshot.sh)

echo "==> 設定ファイルを置きます: $LAB/gitlab/config/ops_ext.yml"
sudo cp "$CUSTOM_DIR/config/ops_ext.yml" "$LAB/gitlab/config/ops_ext.yml"
sudo chmod 644 "$LAB/gitlab/config/ops_ext.yml"

echo "==> イメージを差し替えます: ${TAG}"
cat > "$LAB/docker-compose.override.yml" <<EOF
# gitlab-custom の deploy-lab.sh が作成。削除すると公式イメージに戻る（deploy-lab.sh --revert）
services:
  gitlab:
    image: ${TAG}
EOF

(cd "$LAB" && docker compose up -d gitlab)
# shellcheck source=/dev/null
(source "$LAB/scripts/lib.sh" && wait_healthy)

echo
echo "==> 切り替えました。動作確認: python3 tests/smoke_test.py --env-file ~/ops-config/ops.env（README の「画面での確認」も参照）"
