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
