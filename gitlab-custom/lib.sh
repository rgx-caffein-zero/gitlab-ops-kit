#!/usr/bin/env bash
# shellcheck disable=SC2034  # ここで決めた変数は、読み込んだ側のスクリプトで使う
# gitlab-custom のスクリプト共通の値。直接は実行しない（source lib.sh で読み込む）。
#
# 読み込むと、このフォルダに移動し、VERSION から次の変数を決める。
#   GITLAB_VERSION   元にする GitLab の公式イメージのタグ（例: 19.6.2-ce.0）
#   OPS_REVISION     改造の版数
#   GITLAB_SEMVER    GitLab のバージョン番号だけ（例: 19.6.2。サーバーの /opt/gitlab/.../VERSION と同じ形）
#   IMAGE_TAG        改造イメージのタグ（例: gitlab-custom:19.6.2-ce.0-ops4）
#   FRONTEND_ARCHIVE 画面のファイルをまとめたもの（export-frontend.sh が作り、install-omnibus.sh が読む）
#   PROXY_BUILD_ARGS docker build に渡すプロキシの指定（.env に HTTP_PROXY などがあるときだけ。なければ空）
#   PROXY_SUMMARY    画面に出すプロキシの説明（認証情報は伏せる）
set -euo pipefail

CUSTOM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$CUSTOM_DIR"

# GitLab（Omnibus・公式イメージ）の中の Rails のフォルダ
RAILS=/opt/gitlab/embedded/service/gitlab-rails

read_version() {
  local key="$1" value
  value="$(grep -E "^${key}=" VERSION | tail -1 | cut -d= -f2- | tr -d '[:space:]')"
  [ -n "$value" ] || { echo "エラー: VERSION に ${key} がありません"; exit 1; }
  echo "$value"
}

GITLAB_VERSION="$(read_version GITLAB_VERSION)"
OPS_REVISION="$(read_version OPS_REVISION)"
GITLAB_SEMVER="${GITLAB_VERSION%%-*}"
IMAGE_TAG="gitlab-custom:${GITLAB_VERSION}-ops${OPS_REVISION}"
FRONTEND_ARCHIVE="dist/frontend-${GITLAB_VERSION}-ops${OPS_REVISION}.tar.gz"

# ---- 社内プロキシ（.env。なければ何もしない）
# .env はシェルとして読み込まず、決まった名前の行だけを取り出す（ほかの行は無視する）
read_env() {
  local key="$1"
  [ -f .env ] || return 0
  { grep -E "^${key}=" .env || true; } | tail -1 | cut -d= -f2- | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'$/\1/"
}

# 認証情報（ユーザー名:パスワード@）を伏せて表示する
mask_proxy() {
  echo "$1" | sed -E 's#(://)[^/@]+@#\1***@#'
}

PROXY_BUILD_ARGS=()
PROXY_SUMMARY="なし"
HTTP_PROXY_VALUE="$(read_env HTTP_PROXY)"
HTTPS_PROXY_VALUE="$(read_env HTTPS_PROXY)"
NO_PROXY_VALUE="$(read_env NO_PROXY)"
# HTTPS_PROXY だけ・HTTP_PROXY だけを書いた場合は、もう一方にも同じ値を使う
HTTP_PROXY_VALUE="${HTTP_PROXY_VALUE:-$HTTPS_PROXY_VALUE}"
HTTPS_PROXY_VALUE="${HTTPS_PROXY_VALUE:-$HTTP_PROXY_VALUE}"

if [ -n "$HTTP_PROXY_VALUE" ]; then
  # Docker が最初から用意している引数（HTTP_PROXY など）。ビルド中のコマンドに環境変数として渡り、
  # できあがったイメージには残らない。ツールによって大文字・小文字のどちらを読むかが違うので両方渡す
  PROXY_BUILD_ARGS=(
    --build-arg "HTTP_PROXY=${HTTP_PROXY_VALUE}" --build-arg "http_proxy=${HTTP_PROXY_VALUE}"
    --build-arg "HTTPS_PROXY=${HTTPS_PROXY_VALUE}" --build-arg "https_proxy=${HTTPS_PROXY_VALUE}"
  )
  if [ -n "$NO_PROXY_VALUE" ]; then
    PROXY_BUILD_ARGS+=(--build-arg "NO_PROXY=${NO_PROXY_VALUE}" --build-arg "no_proxy=${NO_PROXY_VALUE}")
  fi
  PROXY_SUMMARY="$(mask_proxy "$HTTPS_PROXY_VALUE")（.env）"
fi
