# gitlab-custom: GitLab CE の公式イメージに、保守運用向けの改造を加えたイメージ
#
# 直接 docker build せず、build.sh を使う（バージョンとタグを VERSION ファイルから決めるため）。
#
# ステージ
#   frontend : GitLab CE のソース（gitlab-foss）を取得し、patches/ の差分を当てて画面（JavaScript）をビルドする
#              Node.js だけで動く（Ruby は不要）。メモリを約 6〜7GB 使う
#   overlay  : 公式イメージに overlay/（Ruby の拡張・集計画面）を追加したもの。画面のビルドはしない
#   custom   : overlay に、frontend でビルドした画面のファイルを上書きしたもの（最終のイメージ）
#
# build.sh は通常 custom を作る。build.sh --no-frontend なら overlay だけを作る（画面のビルドを省く）。

ARG GITLAB_VERSION
ARG NODE_VERSION=22.23.1

# ------------------------------------------------------------------------------ frontend
FROM node:${NODE_VERSION}-bookworm AS frontend

ARG GITLAB_VERSION
ARG GITLAB_SOURCE_URL=https://gitlab.com/gitlab-org/gitlab-foss.git
ARG NODE_HEAP_MB=6144

RUN apt-get update \
 && apt-get install -y --no-install-recommends git ca-certificates \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /src
# 19.6.2-ce.0 → v19.6.2
RUN TAG="v${GITLAB_VERSION%%-*}" \
 && echo "==> GitLab CE のソースを取得します: ${TAG}" \
 && git clone --quiet --depth 1 --branch "${TAG}" "${GITLAB_SOURCE_URL}" gitlab

WORKDIR /src/gitlab
# 依存パッケージ（差分を変えても、ここはキャッシュが使われる）
# 社内プロキシ: build.sh が .env の値を HTTP_PROXY・HTTPS_PROXY として渡したときだけ yarn に設定する
# （apt-get と git は、渡された環境変数をそのまま使う。プロキシの値はイメージには残らない）
RUN set -e; \
    if [ -n "${HTTPS_PROXY:-}" ]; then \
      yarn config set proxy "${HTTP_PROXY:-$HTTPS_PROXY}" >/dev/null; \
      yarn config set https-proxy "${HTTPS_PROXY}" >/dev/null; \
    fi; \
    yarn install --frozen-lockfile --non-interactive --network-timeout 600000; \
    yarn config delete proxy >/dev/null; \
    yarn config delete https-proxy >/dev/null

# 差分を当てる（当たらなければ、どの差分で失敗したかを表示して止める）
COPY patches/ /patches/
RUN set -e; \
    for p in /patches/*.patch; do \
      [ -e "$p" ] || continue; \
      echo "==> 差分を当てます: $(basename "$p")"; \
      if ! git apply --whitespace=nowarn "$p"; then \
        echo "エラー: 差分 $(basename "$p") が GitLab ${GITLAB_VERSION} のソースに当たりません。docs/upgrade.md の「画面の差分が当たらないとき」を参照してください。"; \
        exit 1; \
      fi; \
    done

# 画面のビルド（GitLab の rake gitlab:assets:compile のうち、画面の部分だけ）
RUN echo "==> 画面をビルドします（30分ほどかかります）" \
 && NODE_OPTIONS="--max-old-space-size=${NODE_HEAP_MB}" NODE_ENV=production yarn build \
 && test -f public/assets/webpack/manifest.rspack.json \
 && test -f public/assets/webpack/vue3_migration.json

# ------------------------------------------------------------------------------ overlay
FROM gitlab/gitlab-ce:${GITLAB_VERSION} AS overlay

ARG GITLAB_VERSION
ARG OPS_REVISION
ENV GITLAB_RAILS_DIR=/opt/gitlab/embedded/service/gitlab-rails

# 改造ファイル（既存のファイルは上書きしない。追加するだけ）
COPY overlay/ ${GITLAB_RAILS_DIR}/

RUN printf 'gitlab_version=%s\nops_revision=%s\nfrontend=no\n' "${GITLAB_VERSION}" "${OPS_REVISION}" \
      > ${GITLAB_RAILS_DIR}/vendor/ops_ext/BUILD_INFO

LABEL org.opencontainers.image.title="gitlab-custom" \
      org.opencontainers.image.description="GitLab CE with ops extensions" \
      gitlab.version="${GITLAB_VERSION}" \
      ops.revision="${OPS_REVISION}"

# ------------------------------------------------------------------------------ custom
FROM overlay AS custom

# 公式の画面のファイルを、差分を当ててビルドしたものに置き換える
RUN rm -rf ${GITLAB_RAILS_DIR}/public/assets/webpack
COPY --from=frontend /src/gitlab/public/assets/webpack/ ${GITLAB_RAILS_DIR}/public/assets/webpack/

# BUILD_INFO（overlay で作ったもの）に、画面の改変ありと記録する（export-frontend.sh が確かめる）
RUN sed -i 's/^frontend=no$/frontend=yes/' ${GITLAB_RAILS_DIR}/vendor/ops_ext/BUILD_INFO \
 && grep -qx 'frontend=yes' ${GITLAB_RAILS_DIR}/vendor/ops_ext/BUILD_INFO
