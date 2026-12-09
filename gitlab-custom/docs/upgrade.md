# バージョンアップ時の確認項目

改造は GitLab の次の箇所に差し込んでいます。新しいバージョンのソースで、これらが変わっていないかを確認します。
ソースは GitLab CE（gitlab-foss）の該当バージョンのタグで見られます。

```bash
git clone --depth 1 --branch v<新しいバージョン> https://gitlab.com/gitlab-org/gitlab-foss.git
```

| 差し込み先 | ファイル | 確認すること |
| --- | --- | --- |
| `Issuable::Callbacks::Labels#compute_new_label_ids` | `app/services/issuable/callbacks/labels.rb` | メソッドがあり、保存するラベル ID の配列を返すこと。`params[:label_ids]` `params[:add_label_ids]` を使っていること |
| `Issuable::Callbacks::Base#before_create` | `app/services/issuable/callbacks/base.rb` | メソッドがあること |
| イシュー作成時の呼び出し順 | `app/services/issuable_base_service.rb` の `create` | `initialize_callbacks!` → 属性の反映 → `@callbacks.each(&:before_create)` → 保存、の順であること |
| `Sidebars::Groups::SuperSidebarMenus::PlanMenu#configure_menu_items` | `lib/sidebars/groups/super_sidebar_menus/plan_menu.rb` | クラスとメソッドがあること |
| `Sidebars::Projects::SuperSidebarMenus::PlanMenu#configure_menu_items` | `lib/sidebars/projects/super_sidebar_menus/plan_menu.rb` | 同上 |
| `Sidebars::Projects::SuperSidebarPanel#configure_menus`、`Sidebars::Groups::SuperSidebarPanel#configure_menus` | `lib/sidebars/{projects,groups}/super_sidebar_panel.rb` | `super` で 14 系のころのメニュー（`Sidebars::{Projects,Groups}::Panel#configure_menus`）を作ってから 19 系の分類に移し替える、という作りが変わっていないこと。`@menus`、`@scope_menu`、`transform_old_menus` があること |
| 14 系のころのメニューのクラス名 | `lib/sidebars/{projects,groups}/menus/` | `classic_nav.rb` の `PROJECT_ORDER`、`GROUP_ORDER` に書いた名前のクラスがあること（なくなったものは末尾に並ぶだけで、エラーにはならない） |
| `SidebarsHelper#super_sidebar_shared_context` | `app/helpers/sidebars_helper.rb` | `(panel:, panel_type:)` の形で、左メニューのデータ（ハッシュ）を返すこと |
| `Sidebars::MenuItem.new` の引数 | `lib/sidebars/menu_item.rb` | `title` `link` `active_routes` `item_id` `sprite_icon` を受け取ること |
| `Groups::ApplicationController` | `app/controllers/groups/application_controller.rb` | クラスがあり、`group` メソッドでグループを取得し、`layout 'group'` を使っていること |
| グループの URL の書き方 | `config/routes/group.rb` | `scope(path: 'groups/*group_id/-', constraints: { group_id: Gitlab::PathRegex.full_namespace_route_regex })` の形が変わっていないこと |
| グループの API | `GET /api/v4/groups/:id/issues`、`/projects/:id/issues/:iid/links`、`/notes` | 集計画面が使う項目（labels、created_at、closed_at、references.full など）が変わっていないこと |
| 画面のレイアウト | `app/views/layouts/group.html.haml` | `page_title`、`add_to_breadcrumbs` が使えること |
| `Labels::AvailableLabelsService#find_or_create_by_titles` | `app/services/labels/available_labels_service.rb` | `(key, find_only:)` の形で呼べること |

確認できたら、検証環境で `smoke_test.py` を実行し、すべて OK になることを確かめてから社内に適用します。

差し込み先のクラスがなくなっていた場合、GitLab は起動しますが、その拡張は無効になり、GitLab のログ（`/var/log/gitlab/gitlab-rails/application_json.log`）に
`ops_ext: ... が見つからないため、この拡張は無効です` と出ます。

## 画面の差分が当たらないとき

`build.sh` が「差分 0002-... が GitLab <バージョン> のソースに当たりません」で止まった場合は、GitLab 側でそのファイルが変わっています。
次の手順で、新しいバージョンのソースに合わせて差分を作り直します。

```bash
git clone --depth 1 --branch v<新しいバージョン> https://gitlab.com/gitlab-org/gitlab-foss.git
cd gitlab-foss
git apply --3way ~/gitlab-custom/patches/0002-board-new-issue-fields.patch   # 当たらない箇所に印が付く
# 印の付いた箇所を手で直す（改変の内容は、差分ファイルの中の「gitlab-custom（ops_ext）」のコメントの部分）
git diff -- <改変したファイル> > ~/gitlab-custom/patches/0002-board-new-issue-fields.patch
```

差分を作り直したら、テストで確かめます（Node.js と依存パッケージが必要）。

```bash
yarn install --frozen-lockfile
git apply ~/gitlab-custom/patches/specs/0100-specs.patch
yarn jest spec/frontend/ops_ext/ spec/frontend/boards/components/board_new_issue_spec.js \
  spec/frontend/boards/components/board_top_bar_spec.js spec/frontend/work_items/components/work_item_labels_spec.js \
  spec/frontend/work_items/components/shared/work_item_sidebar_dropdown_widget_spec.js \
  spec/frontend/super_sidebar/components/menu_section_spec.js spec/frontend/super_sidebar/components/sidebar_menu_spec.js
```

| 差分 | 改変しているファイル | 改変している箇所 |
| --- | --- | --- |
| 0002 | `app/assets/javascripts/boards/components/board_new_issue.vue` | 入力欄の追加、`submit` で種別・優先度のラベルと説明をイシューの作成内容に足す |
| 0003 | `app/assets/javascripts/boards/components/board_top_bar.vue` | 絞り込み欄の横に「保存した絞り込み」を置く |
| 0004 | `app/assets/javascripts/work_items/components/work_item_labels.vue` | 一覧の組み立て（`listboxItems`）、選択の変更（`setLabels`）、保存（`submitLabels`） |
| 0004 | `app/assets/javascripts/work_items/components/shared/work_item_sidebar_dropdown_widget.vue` | `syncWhileEditing` の追加（`itemValue` の監視） |
| 0005 | `app/assets/javascripts/super_sidebar/components/super_sidebar.vue` | `sidebar-menu` に `ops-classic-nav` を渡す |
| 0005 | `app/assets/javascripts/super_sidebar/components/sidebar_menu.vue` | `opsClassicNav` のときの表示（テンプレートの先頭の `v-if`）、ピン留めと機能の一覧を出さない（`supportsPins`、`showFeatureLibrary`） |
| 0005 | `app/assets/javascripts/super_sidebar/components/menu_section.vue` | `opsClassic` のときの動き（見出しを `href` 付きのリンクにする、開くのは今いる見出しだけ、クリックで開閉しない） |

左メニューは GitLab が頻繁に作り直す場所です。0005 が当たらないときは、まず `patches/` から 0005 を外してビルドしてください。
サーバー側（`classic_nav.rb`）だけが効いた状態でも、左メニューは 14 系の並びになります（見出しは 19 系と同じく開閉式で、ピン留めの欄も出ます）。

差分の当て直しが難しい場合は、`patches/` から該当の差分を外して `build.sh` を実行すれば、その改変だけを外したイメージを作れます
（設定 API が返す内容は変わらないので、ほかの改変はそのまま動きます）。

### 画面のビルドで止まるときのよくある原因

| 表示 | 原因と対処 |
| --- | --- |
| `[vue3-infection-scanner] Duplicated modules detected` | 改変したファイルに、Vue 2 と Vue 3 で二重に作られる状態（モジュール直下の `let` など）がある。状態は何も import しない別のファイルに分ける（`ops_ext/config_cache.js` と同じ形） |
| `manifest.rspack.json` がない | GitLab 側で画面の一覧ファイルの名前が変わった。`lib/gitlab/webpack/manifest.rb` の `RSPACK_MANIFEST_FILENAME` を見て、`Dockerfile` と `install-omnibus.sh` の確認箇所を合わせる |
| `JavaScript heap out of memory` | `NODE_HEAP_MB=8192 bash build.sh` のように Node.js のメモリを増やす（WSL の割り当てもその分増やす） |
