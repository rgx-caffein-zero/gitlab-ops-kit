#!/usr/bin/env bash
# 改造イメージから、ビルドした画面のファイル（public/assets/webpack）を取り出して 1 つのファイルにまとめる。
# Docker を使わない GitLab（社内の EC2 など）に画面の改変を適用するときに使う（install-omnibus.sh が読む）。
#
#   bash export-frontend.sh
#   → dist/frontend-<GITLAB_VERSION>-ops<OPS_REVISION>.tar.gz
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"
TAG="$IMAGE_TAG"
OUT="$FRONTEND_ARCHIVE"

docker image inspect "$TAG" >/dev/null 2>&1 || { echo "エラー: イメージ ${TAG} がありません。先に bash build.sh を実行してください。"; exit 1; }
if ! docker run --rm --entrypoint cat "$TAG" "$RAILS/vendor/ops_ext/BUILD_INFO" | grep -qx 'frontend=yes'; then
  echo "エラー: ${TAG} は画面のビルドなし（--no-frontend）で作られています。bash build.sh で作り直してください。"
  exit 1
fi

mkdir -p dist
echo "==> 画面のファイルを取り出します: ${OUT}"
cid=$(docker create "$TAG")
trap 'docker rm -f "$cid" >/dev/null' EXIT
docker cp "$cid:$RAILS/public/assets/webpack" - | gzip -1 > "$OUT"
echo "==> 作成しました: ${OUT}（$(du -h "$OUT" | cut -f1)）"
echo "    社内の GitLab サーバーに、このフォルダごと（dist/ を含めて）置いて install-omnibus.sh を実行してください。"
