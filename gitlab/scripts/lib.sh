#!/usr/bin/env bash
# 各スクリプト共通の処理。直接は実行しない（source scripts/lib.sh で読み込む）。
set -euo pipefail

# このフォルダ（検証環境。~/gitlab など）を作業ディレクトリにする
LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$LAB_DIR"

# WSL の Windows ドライブ上では動かさない（権限エラー・速度低下の原因になる）
case "$LAB_DIR" in
  /mnt/*)
    echo "エラー: このフォルダは Windows 側のドライブ（$LAB_DIR）にあります。"
    echo "        WSL のホーム配下（例: ~/gitlab）に置き直してから実行してください。"
    exit 1
    ;;
esac

command -v docker >/dev/null 2>&1 || { echo "エラー: docker コマンドが見つかりません。"; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "エラー: docker compose プラグインが見つかりません。"; exit 1; }

info() { echo "==> $*"; }

# .env の値を読む（なければ第 2 引数の値）
#   env_get GITLAB_VERSION
env_get() {
  local value
  value="$(grep -E "^$1=" .env 2>/dev/null | tail -1 | cut -d= -f2- | tr -d '[:space:]' || true)"
  echo "${value:-${2:-}}"
}

# .env の値を書き換える（なければ末尾に足す）
#   env_set GITLAB_VERSION 19.7.0-ce.0
env_set() {
  if grep -qE "^$1=" .env; then
    sed -i "s|^$1=.*|$1=$2|" .env
  else
    printf '\n%s=%s\n' "$1" "$2" >> .env
  fi
}

# アクセスに使うホスト名と URL（.env の GITLAB_HOST。なければ localhost）
set_host_vars() {
  GITLAB_HOST="$1"
  LAB_URL="http://${GITLAB_HOST}:8929"
}
set_host_vars "$(env_get GITLAB_HOST localhost)"

# 各サービスの URL を表示する
print_urls() {
  echo "  GitLab        : ${LAB_URL}  （ユーザー名 root）"
  echo "  メール確認画面: http://${GITLAB_HOST}:8025"
  echo "  Git (SSH)     : ssh://git@${GITLAB_HOST}:2424"
}

# root の初期パスワードを表示する（GitLab が 24 時間後に自動で消すので、ないときは何も出さない）
print_root_password() {
  if docker exec gitlab test -f /etc/gitlab/initial_root_password 2>/dev/null; then
    echo
    info "root の初期パスワード（24 時間後に自動削除されます。ログイン後すぐに変更してください）"
    docker exec gitlab grep 'Password:' /etc/gitlab/initial_root_password
  fi
}

confirm() {
  local answer
  read -r -p "$1 よろしければ yes と入力してください: " answer
  [ "$answer" = "yes" ] || { echo "中止しました。"; exit 1; }
}

init_dirs() {
  mkdir -p gitlab/config gitlab/logs gitlab/data runner/config snapshots
}

# gitlab コンテナが healthy になるまで待つ（最大 15 分）
wait_healthy() {
  info "GitLab の起動を待っています（初回は 3〜10 分かかります）"
  local status
  for _ in $(seq 1 90); do
    status="$(docker inspect -f '{{.State.Health.Status}}' gitlab 2>/dev/null || echo "none")"
    if [ "$status" = "healthy" ]; then
      echo
      info "GitLab が起動しました: ${LAB_URL}"
      return 0
    fi
    printf '.'
    sleep 10
  done
  echo
  echo "エラー: 15 分待っても起動しませんでした。docker compose logs gitlab で確認してください。"
  return 1
}

# スナップショットに含める設定ファイル（改造イメージに切り替えている場合は docker-compose.override.yml も）
SNAPSHOT_CONFIG_FILES=(.env docker-compose.yml docker-compose.override.yml)

snapshot() {
  local file files=(gitlab runner) f
  file="snapshots/lab-$(date +%Y%m%d-%H%M%S).tgz"
  for f in "${SNAPSHOT_CONFIG_FILES[@]}"; do
    [ -e "$f" ] && files+=("$f")
  done
  info "停止してスナップショットを作成します: $file"
  docker compose down
  sudo tar czf "$file" "${files[@]}"
  sudo chown "$(id -u):$(id -g)" "$file"
  info "作成しました: $file"
}
