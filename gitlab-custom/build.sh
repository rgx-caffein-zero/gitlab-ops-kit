#!/usr/bin/env bash
# 改造イメージを作る。
#   bash build.sh                 画面のビルドを含めて作る（メモリ 10GB 以上、初回は20〜40分）
#   bash build.sh --no-frontend   画面のビルドを省く（Ruby の拡張と集計画面だけ。数分）
# できるイメージ: gitlab-custom:<GITLAB_VERSION>-ops<OPS_REVISION>  （例: gitlab-custom:19.6.2-ce.0-ops3）
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

TARGET=custom
if [ "${1:-}" = "--no-frontend" ]; then
  TARGET=overlay
fi

TAG="$IMAGE_TAG"

echo "==> プロキシ: ${PROXY_SUMMARY}"
if [ "${#PROXY_BUILD_ARGS[@]}" -gt 0 ]; then
  # 元にするイメージ（node、gitlab/gitlab-ce）の取得は Docker 本体（デーモン）が行うので、.env のプロキシは効かない。
  # Docker 本体にプロキシが設定されていなければ、取得の段階で失敗するので知らせる
  daemon_proxy="$(docker info --format '{{.HTTPSProxy}}{{.HTTPProxy}}' 2>/dev/null || true)"
  if [ -z "$daemon_proxy" ]; then
    echo "    注意: Docker 本体にプロキシが設定されていません。元にするイメージ（node、gitlab/gitlab-ce）がまだ手元になければ、"
    echo "          取得で失敗します。README の「社内プロキシの内側でビルドする」の手順で Docker 本体にも設定してください。"
  fi
fi

echo "==> 単体テスト"
bash tests/run_unit_tests.sh

if [ "$TARGET" = custom ]; then
  # 画面のビルドに必要なメモリ（WSL の割り当て）を確認する
  mem_gb=$(awk '/MemTotal/ { printf "%d", $2 / 1024 / 1024 }' /proc/meminfo)
  if [ "$mem_gb" -lt 9 ]; then
    echo "エラー: 画面のビルドには 10GB 以上のメモリが必要です（今は約 ${mem_gb}GB）。"
    echo "        WSL なら %UserProfile%\\.wslconfig の memory を 12GB 以上にして、wsl --shutdown してから実行してください。"
    echo "        画面のビルドを省く場合は: bash build.sh --no-frontend"
    exit 1
  fi
  echo "==> 画面のビルドを含めてイメージを作ります（初回は20〜40分）: ${TAG}"
else
  echo "==> 画面のビルドを省いてイメージを作ります: ${TAG}"
fi

DOCKER_BUILDKIT=1 docker build \
  --target "$TARGET" \
  --build-arg GITLAB_VERSION="${GITLAB_VERSION}" \
  --build-arg OPS_REVISION="${OPS_REVISION}" \
  --build-arg NODE_HEAP_MB="${NODE_HEAP_MB:-6144}" \
  ${PROXY_BUILD_ARGS[@]+"${PROXY_BUILD_ARGS[@]}"} \
  -t "${TAG}" -t "gitlab-custom:latest" .

echo
echo "==> 完成しました: ${TAG}（$( [ "$TARGET" = custom ] && echo '画面の改変あり' || echo '画面の改変なし')）"
echo "    検証環境（gitlab-lab）に適用するには: bash deploy-lab.sh ~/gitlab"
if [ "$TARGET" = custom ]; then
  echo "    社内の EC2 に画面の改変を適用するためのファイルを作るには: bash export-frontend.sh"
fi
