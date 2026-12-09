#!/usr/bin/env bash
# Docker を使わずにインストールした GitLab（Omnibus パッケージ。社内の EC2 など）に改造を適用する。
# GitLab サーバー上で root で実行する。
#
#   sudo bash install-omnibus.sh            # 適用（または更新）
#   sudo bash install-omnibus.sh --uninstall  # 取り外し
#
# 画面の改変（ボードの入力欄・絞り込み保存・ラベル選択欄・左メニュー）は、export-frontend.sh で作った
# dist/frontend-<GITLAB_VERSION>-ops<OPS_REVISION>.tar.gz があるときだけ適用する。
# その場合、公式の画面のファイル（public/assets/webpack）は /var/opt/gitlab/ops_ext/webpack.orig に退避し、
# 取り外すときに戻す。
#
# 注意
#   - GitLab のパッケージを更新（apt upgrade など）したら、必ずこのスクリプトを実行し直すこと
#     （パッケージの更新で改造ファイルが残ったままになるか消えるかは、更新の内容次第のため）
#   - 改造の元にした GitLab のバージョン（VERSION）と、サーバーの GitLab のバージョンが違う場合は中止する
# shellcheck source=SCRIPTDIR/lib.sh
source "$(dirname "$0")/lib.sh"

STATE=/var/opt/gitlab/ops_ext
MANIFEST="$STATE/installed_files.txt"       # 配置した改造ファイルの一覧（RAILS からの相対パス）
CONFIG=/etc/gitlab/ops_ext.yml
WEBPACK="$RAILS/public/assets/webpack"
WEBPACK_ORIG="$STATE/webpack.orig"           # 退避した公式の画面のファイル
WEBPACK_ORIG_VERSION="$STATE/webpack.orig.version"
FRONTEND_INSTALLED="$STATE/frontend_installed"
BUILD_INFO="$RAILS/vendor/ops_ext/BUILD_INFO"

restart_rails() {
  echo "==> Puma と Sidekiq を再起動します（数十秒、画面が使えなくなります）"
  gitlab-ctl restart puma
  gitlab-ctl restart sidekiq
}

# 画面のファイルを公式のものに戻す
restore_frontend() {
  if [ -d "$WEBPACK_ORIG" ]; then
    echo "==> 画面のファイルを公式のものに戻します"
    rm -rf "$WEBPACK"
    mv "$WEBPACK_ORIG" "$WEBPACK"
    rm -f "$WEBPACK_ORIG_VERSION"
  fi
  rm -f "$FRONTEND_INSTALLED"
}

uninstall() {
  [ -f "$MANIFEST" ] || { echo "改造は適用されていません。"; exit 0; }
  echo "==> 改造ファイルを削除します"
  while IFS= read -r f; do
    [ -n "$f" ] && rm -f "${RAILS:?}/$f"
  done < "$MANIFEST"
  for d in "$RAILS/vendor/ops_ext" "$RAILS/public/ops-dashboard"; do
    [ -d "$d" ] && find "$d" -type d -empty -delete
  done
  rm -f "$MANIFEST"
  restore_frontend
  restart_rails
  echo "==> 取り外しました（$CONFIG は残しています）"
}

check_version() {
  local have
  have="$(cat "$RAILS/VERSION")"
  if [ "$GITLAB_SEMVER" != "$have" ]; then
    echo "エラー: サーバーの GitLab は ${have}、改造の元は ${GITLAB_SEMVER} です。"
    echo "        検証環境で ${have} 向けに改造を確認し、VERSION を更新してから実行してください。"
    exit 1
  fi
}

# overlay/ のファイルを配置する。以前の版にあって今回の版にないファイル（廃止したファイル）は削除する
install_overlay() {
  local files f
  mapfile -t files < <(cd overlay && find . -type f | sed 's#^\./##' | sort)

  # 先に全部確かめてから書き込む（途中で止まって半端な状態にならないように）
  for f in "${files[@]}"; do
    if [ -e "$RAILS/$f" ] && ! grep -qxF "$f" "$MANIFEST" 2>/dev/null; then
      echo "エラー: $RAILS/$f は GitLab 本体のファイルです。上書きしないため中止します。"
      exit 1
    fi
  done

  echo "==> 改造ファイルを配置します（GitLab ${GITLAB_SEMVER}、改造 ops${OPS_REVISION}）"
  mkdir -p "$STATE"
  : > "$MANIFEST.new"
  for f in "${files[@]}"; do
    install -D -m 644 "overlay/$f" "$RAILS/$f"
    echo "$f" >> "$MANIFEST.new"
  done
  printf 'gitlab_version=%s\nops_revision=%s\nfrontend=no\n' "$GITLAB_VERSION" "$OPS_REVISION" > "$BUILD_INFO"
  echo "vendor/ops_ext/BUILD_INFO" >> "$MANIFEST.new"

  if [ -f "$MANIFEST" ]; then
    while IFS= read -r f; do
      if [ -n "$f" ] && ! grep -qxF "$f" "$MANIFEST.new"; then
        echo "    廃止したファイルを削除: $f"
        rm -f "${RAILS:?}/$f"
      fi
    done < "$MANIFEST"
  fi
  mv "$MANIFEST.new" "$MANIFEST"
}

# 今の公式の画面のファイルを退避する（退避済みなら何もしない）
backup_official_frontend() {
  local orig_version
  orig_version="$(cat "$WEBPACK_ORIG_VERSION" 2>/dev/null || true)"
  if [ "$orig_version" = "$GITLAB_SEMVER" ]; then
    # このバージョンの公式のファイルは退避済み。
    # 退避先がなくても改変済みなら、今の webpack は改変版なので退避し直さない
    if [ -d "$WEBPACK_ORIG" ] || [ -f "$FRONTEND_INSTALLED" ]; then
      return
    fi
  fi
  # 初めて適用するとき、または GitLab のパッケージ更新後（今あるものが新しい公式のもの）
  rm -rf "$WEBPACK_ORIG"
  cp -a "$WEBPACK" "$WEBPACK_ORIG"
  echo "$GITLAB_SEMVER" > "$WEBPACK_ORIG_VERSION"
}

install_frontend() {
  local archive="$CUSTOM_DIR/$FRONTEND_ARCHIVE" tmp
  if [ ! -f "$archive" ]; then
    if [ -f "$FRONTEND_INSTALLED" ]; then
      echo "==> 画面の改変のファイル（dist/）がないため、画面は公式のものに戻します"
      restore_frontend
    else
      echo "==> 画面の改変のファイル（dist/）がないため、画面の改変は適用しません（Ruby の拡張と集計画面だけ）"
    fi
    return
  fi

  echo "==> 画面の改変を適用します: $(basename "$archive")"
  backup_official_frontend
  tmp="$(mktemp -d)"
  tar xzf "$archive" -C "$tmp"
  if [ ! -f "$tmp/webpack/manifest.rspack.json" ]; then
    echo "エラー: $archive の中身が想定と違います"
    rm -rf "$tmp"
    exit 1
  fi
  rm -rf "$WEBPACK"
  mv "$tmp/webpack" "$WEBPACK"
  chmod -R a+rX "$WEBPACK"
  rm -rf "$tmp"
  basename "$archive" > "$FRONTEND_INSTALLED"
  sed -i 's/^frontend=.*/frontend=yes/' "$BUILD_INFO"
}

install_config() {
  if [ ! -f "$CONFIG" ]; then
    echo "==> 設定ファイルを置きます: $CONFIG"
    install -m 644 "$CUSTOM_DIR/config/ops_ext.yml" "$CONFIG"
  else
    echo "==> 設定ファイル $CONFIG は既にあるので、そのままにします（更新する場合は手で置き換える）"
  fi
}

[ "$(id -u)" -eq 0 ] || { echo "エラー: root で実行してください（sudo bash install-omnibus.sh）"; exit 1; }
[ -d "$RAILS" ] || { echo "エラー: $RAILS がありません。Omnibus 版の GitLab サーバーで実行してください。"; exit 1; }

if [ "${1:-}" = "--uninstall" ]; then
  uninstall
  exit 0
fi

check_version
install_overlay
install_frontend
install_config
restart_rails
echo "==> 適用しました。動作確認は README の「画面での確認」を参照してください。"
