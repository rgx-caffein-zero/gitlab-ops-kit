# 第2段階（画面の改変）の計画

第2段階では、GitLab の画面（JavaScript / Vue）を改変するため、GitLab CE のソースに差分を当てて画面をビルドし直します。

## 進み具合

| 改変 | 段階 | 状態 |
| --- | --- | --- |
| A. 集計画面 | 2a（画面のビルド不要。ファイルを追加する方式） | 済み |
| C. ボードの絞り込みの保存先（サーバー側の API） | 2a | 済み |
| C. ボードの絞り込み保存（画面） | 2b | 済み |
| B. ボードの「＋」の入力欄の拡張 | 2b | 済み |
| D. ラベル選択欄の改善 | 2b | 済み |

作業アイテム一覧の絞り込み保存は、GitLab の標準機能（「ビューを追加」、非公開・共有を選べる）で足りることを確認済み。

## 2b の改変内容

改変しているファイルの一覧と、差分が当たらないときの直し方は [upgrade.md](upgrade.md) の「画面の差分が当たらないとき」にまとめています。

| 改変 | 差分 | 主な変更箇所（19.6.2 のソース） |
| --- | --- | --- |
| 共通の処理 | 0001 | `app/assets/javascripts/ops_ext/`（設定の読み込み、排他制御、テンプレートの読み込み） |
| B. ボードの「＋」の入力欄の拡張 | 0002 | `app/assets/javascripts/boards/components/board_new_issue.vue`（種別・優先度、テンプレート入りの説明） |
| C. ボードの絞り込み保存（自分用・チーム共有） | 0003 | `app/assets/javascripts/boards/components/board_top_bar.vue` に「保存した絞り込み」を追加。保存先は 2a の API（`/groups/<グループ>/-/ops_board_filters`） |
| D. ラベル選択欄の改善 | 0004 | `app/assets/javascripts/work_items/components/work_item_labels.vue`、`shared/work_item_sidebar_dropdown_widget.vue`（分類ごとの区切り表示、同じ分類から選ぶと他が外れる） |
| 14 系の左メニュー | 0005 | `app/assets/javascripts/super_sidebar/components/`（`super_sidebar.vue`、`sidebar_menu.vue`、`menu_section.vue`） |

## ビルドの仕組み

```
Dockerfile
  frontend: Node.js のイメージ
    - gitlab-foss の VERSION のタグを取得
    - yarn install
    - patches/*.patch を順に当てる（当たらなければ、どの差分で失敗したかを表示して止める）
    - 画面のビルド（yarn build。GitLab の gitlab:assets:compile のうち画面の部分だけ。CSS は公式のものを使うので Ruby は不要）
  overlay: gitlab/gitlab-ce:<VERSION> に overlay/ を追加したもの（build.sh --no-frontend はここまで）
  custom（最終）: overlay の画面のファイルを、frontend でビルドしたものに置き換えたもの
```

## ビルドに必要な環境

| 項目 | 目安 |
| --- | --- |
| メモリ | 10GB 以上（実測で画面のビルドに Node.js が約 6GB 使う。WSL なら 12〜16GB を割り当てる） |
| ディスク | 30GB 以上 |
| 時間 | 30〜90分 |

ビルドの場所の候補（確認済み）:

- PC の WSL（PC のメモリ 32GB）: `.wslconfig` の `memory` をビルド中だけ 20GB 程度に上げる
- 社内の Ubuntu の GPU PC（メモリ 60GB）: そのままビルドできる

ビルドしたイメージは `docker save` でファイルにして、検証環境や社内の環境に持っていけます。
社内の EC2（Docker なし）には、`export-frontend.sh` で取り出した画面のファイルと Ruby のファイルを `install-omnibus.sh` で配置します。
