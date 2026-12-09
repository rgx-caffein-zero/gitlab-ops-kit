#!/usr/bin/env bash
# Runner を登録する。
# 事前に GitLab の「管理エリア > CI/CD > Runner > インスタンス Runner を作成」で
# 「タグのないジョブを実行」にチェックを入れて作成し、表示された glrt- で始まるトークンを控えておく。
# 使い方: bash scripts/register-runner.sh glrt-xxxxxxxx
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

TOKEN="${1:-}"
if [ -z "$TOKEN" ]; then
  echo "使い方: bash scripts/register-runner.sh glrt-xxxxxxxx"
  exit 1
fi

info "Runner を登録します"
docker compose exec -T runner gitlab-runner register \
  --non-interactive \
  --url "http://gitlab:8929" \
  --token "$TOKEN" \
  --executor "docker" \
  --docker-image "alpine:latest" \
  --docker-network-mode "gitlab-net" \
  --clone-url "http://gitlab:8929" \
  --request-concurrency 4 \
  --description "local-docker"

info "登録しました。GitLab の Runner 一覧で「オンライン」になっていることを確認してください。"
echo "    ジョブが「保留」のまま動かない場合は、Runner の編集画面で「タグのないジョブを実行」にチェックが入っているか確認してください。"
echo "    動作確認には samples/.gitlab-ci.yml をテスト用プロジェクトにコミットしてください。"
