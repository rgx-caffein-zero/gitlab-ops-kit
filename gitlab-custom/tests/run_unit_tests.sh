#!/usr/bin/env bash
# 改造ファイルの構文チェックと単体テスト。
# Ruby があればそれを使い、なければ GitLab の公式イメージに入っている Ruby で実行する。
# shellcheck source=SCRIPTDIR/../lib.sh
source "$(dirname "$0")/../lib.sh"

run_ruby() {
  if command -v ruby >/dev/null 2>&1; then
    ruby "$@"
  else
    docker run --rm -v "$(pwd)":/work -w /work --entrypoint /opt/gitlab/embedded/bin/ruby \
      "gitlab/gitlab-ce:${GITLAB_VERSION}" "$@"
  fi
}

echo "  - 構文チェック"
while IFS= read -r -d '' f; do
  run_ruby -c "$f" >/dev/null || { echo "構文エラー: $f"; exit 1; }
done < <(find overlay -name '*.rb' -print0)

echo "  - 単体テスト（Ruby）"
run_ruby tests/unit_test.rb

if command -v node >/dev/null 2>&1; then
  echo "  - 単体テスト（集計画面の JavaScript）"
  node --check overlay/public/ops-dashboard/aggregate.js
  node --check overlay/public/ops-dashboard/dashboard.js
  node --test tests/js/aggregate.test.js
  # 画面の描画テストは jsdom があるときだけ（npm install jsdom、または JSDOM_PATH で場所を指定）
  node --test tests/js/dashboard.render.test.js
else
  echo "  - Node.js がないため、集計画面の JavaScript のテストは飛ばします"
fi
