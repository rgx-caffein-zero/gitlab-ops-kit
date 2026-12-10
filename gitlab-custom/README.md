# gitlab-custom（改造版 GitLab CE）

GitLab CE の公式イメージに、保守運用向けの改造を加えたイメージを作るためのテンプレートです。
改造の中身は ops-config のラベル・ボードの設計と対になっています。

| 段階 | 改造 | 画面のビルド | 状態 |
| --- | --- | --- | --- |
| 第1段階 | ラベルの排他制御、ボードの「＋」で作ったイシューの補完、サイドバーに「集計」 | 不要 | 済み |
| 第2段階 2a | 集計画面、ボードの絞り込みの保存先（サーバー側） | 不要 | 済み |
| 第2段階 2b | ボードの「＋」の入力欄の拡張、ボードの絞り込み保存（画面）、ラベル選択欄の分類表示と排他 | 必要 | このリポジトリ |

作業アイテム一覧の絞り込み保存は、GitLab の標準機能（「ビューを追加」、非公開・共有を選べる）を使います。

## できること

### ラベルの排他制御

同じ分類のラベルは1つしか付かず、**新しく付けたほうが残ります**（Premium のスコープ付きラベルと同じ動き）。

| 分類 | 対象 |
| --- | --- |
| 状態 | すべてのボードの列のラベル（アラート受付〜完了の16個） |
| 種別 | `種別:` で始まるラベル |
| 優先度 | `優先度:` で始まるラベル |

画面（イシュー・作業アイテム・ボード）、API、クイックアクション、一括編集のどこから付けても効きます。

### ボードの「＋」で作ったイシューの補完

| ボードの列 | 付けるラベル | 説明欄（空のとき） | 機密 |
| --- | --- | --- | --- |
| アラート対応ボード | 種別:アラート | Alert テンプレート | しない |
| 問い合わせボード | 種別:問い合わせ | Inquiry テンプレート | する |
| 開発・作業ボード | （種別が1つに決まらないので補完しない） | ― | ― |

### ボードの「＋」の入力欄（画面の改変）

ボードの列の「＋」に、タイトルのほかに次の入力欄が出ます。

| 項目 | 内容 |
| --- | --- |
| 種別 | 開発・作業ボード、共通作業ボードだけ。選ぶと、その種別のテンプレート（Bug、Feature など）が説明欄に入る |
| 優先度 | 未設定、優先度:緊急〜低 |
| 説明 | ボードに対応するテンプレートの本文（クイックアクションの行は除く）が最初から入っていて、その場で書き換えられる |

説明を空にして作った場合は、今までどおりサーバー側の補完が効きます。

### ボードの絞り込み保存（画面の改変）

ボード上部の絞り込み欄の横に「保存した絞り込み」が出ます。

- 選ぶと、その絞り込みでボードを開き直します
- 「今の絞り込みを保存…」で、名前と公開範囲（自分だけ／共有）を指定して保存します（共有は Developer 以上）
- 「保存した絞り込みを管理…」で削除できます（自分のもの。共有のものはメンテナー以上なら誰のものでも）
- 保存先は、2a で作ったサーバー側の API です

### ラベル選択欄（画面の改変）

イシュー（作業アイテム）の画面と、ボードから開いた詳細画面のラベル選択欄が変わります。

- 一覧を「状態」「種別」「優先度」「その他」の見出しで区切って表示します
- 同じ分類のラベルを選ぶと、それまで選んでいた同じ分類のラベルが一覧上ですぐに外れます（保存するときも、サーバー側で同じ排他制御がかかります）

### 14 系の左メニュー（画面の改変＋サーバー側）

プロジェクトとグループの左メニューを、GitLab 14 系の並びと動きにします（全員に適用）。

| 14 系の並び（プロジェクト） | 中身 |
| --- | --- |
| プロジェクト情報 | アクティビティ、ラベル、メンバー |
| リポジトリ | ファイル、コミット、ブランチ、タグ、コントリビューター、グラフ、比較 |
| イシュー | リスト（作業アイテムの一覧）、ボード、サービスデスク、マイルストーン、集計 |
| マージリクエスト | （見出しがそのまま一覧へのリンク） |
| CI/CD | パイプライン、エディタ、ジョブ、アーティファクト、スケジュール |
| セキュリティとコンプライアンス／デプロイ／モニタリング／インフラストラクチャ／パッケージとレジストリ／分析 | 19 系の同じ機能 |
| Wiki、スニペット | （見出しがそのままリンク） |
| 設定 | 一般、連携、Webhook、アクセストークン、リポジトリ、CI/CD など |

- 見出しをクリックすると、その中の最初のページへ移動します（19 系のように開閉はしません）
- 今いるページを含む見出しだけが開き、ほかは閉じています。閉じた見出しにマウスを乗せると中身が出ます
- ピン留めと「Browse all features」は出しません
- グループの左メニューも、グループ情報、イシュー、マージリクエスト、CI/CD、Kubernetes、パッケージとレジストリ、設定の並びになります
- 19 系の左メニューに戻すには、ops-config の `config/boards.yml` で `gitlab_ui.classic_navigation: false` にして ops_ext.yml を生成し直し、
  サーバーの `/etc/gitlab/ops_ext.yml` を置き換えます（再起動は不要。画面を開き直すと戻ります）

### 集計画面

サイドバーの「計画 > 集計」から開きます。GitLab の画面の枠（ヘッダー・サイドバー）の中に表示されます。

- URL: `/groups/<グループ>/-/ops_dashboard`（リポジトリから開くと、そのリポジトリで絞り込んだ状態で開く）
- **絞り込み**: 期間（月単位）、リポジトリ、種別、優先度、状態。絞り込みは URL に入るので、ブックマークや共有ができる。前回の絞り込みはブラウザに保存され、次に開いたときに使われる
- **表示**: 期間の合計、月別の起票件数（種別ごとの積み上げグラフ）、月別のクローズ件数と月末の未完了件数（折れ線グラフ）、種別ごとの件数（アラートの開発で恒久対策・再発、問い合わせの開発イシューありの内訳つき）、優先度の内訳、リポジトリ別、個別起票しなかったアラート（週次アラートログのコメント数）、イシュー一覧
- **CSV 出力**: 集計と、イシュー一覧（Excel で文字化けしない形式。`=` `+` `-` `@` で始まるタイトルなどは、Excel で数式として実行されないよう先頭に `'` を付ける）
- **権限**: 見ている人の権限で GitLab の API からデータを取るので、見られないリポジトリや機密のイシューは数字にも出ない

数え方は ops-config の `scripts/report.py` と同じです。起票・クローズの件数は日付で数えるので後から変わりません。種別・優先度・状態の分類は今のラベルで数えます。
グラフはブラウザ側で描いており、外部のライブラリやサービスは使っていません。

### ボードの絞り込みの保存先（サーバー側）

第2段階 2b でボードの画面に「絞り込みを保存」を付けるための、保存先の API です。2a の時点では画面からは使いません。

| 操作 | URL | 権限 |
| --- | --- | --- |
| 一覧 | `GET /groups/<グループ>/-/ops_board_filters?board=<ボード>` | グループを見られる人（共有のものと、自分の非公開のもの） |
| 保存 | `POST /groups/<グループ>/-/ops_board_filters`（name, visibility=private/shared, board, query） | 非公開: グループを見られる人 / 共有: Developer 以上 |
| 削除 | `DELETE /groups/<グループ>/-/ops_board_filters/<id>` | 自分のもの。共有のものはメンテナー以上なら誰のものでも |

保存先はトップレベルのグループごとの JSON ファイルです（`/var/opt/gitlab/gitlab-rails/shared/ops_ext/board_filters/`）。
**GitLab のバックアップ（gitlab-backup）には含まれない**ので、社内の環境ではこのフォルダもバックアップの対象に加えてください。
検証環境では gitlab-lab のスナップショットに含まれます。

## 仕組み

GitLab 本体のファイルは**1つも書き換えていません**。次のファイルを追加し、GitLab の既存の処理に後から差し込んでいます（Ruby の `prepend`）。

```
overlay/                                   → /opt/gitlab/embedded/service/gitlab-rails/ に追加
├── config/initializers/zz_ops_ext.rb      拡張の読み込み、GitLab のクラスへの差し込み、独自の URL の追加
├── vendor/ops_ext/
│   ├── ops_ext.rb                         設定ファイルの読み込み
│   ├── exclusive_labels.rb                排他制御のロジック
│   ├── issue_completion.rb                起票時の補完のロジック
│   ├── labels_callback.rb                 ラベル保存処理（Issuable::Callbacks::Labels）への差し込み
│   ├── sidebar.rb                         「計画」メニュー（Sidebars::*::PlanMenu）への差し込み
│   ├── classic_nav.rb                     14 系の左メニュー（Sidebars::*::SuperSidebarPanel、SidebarsHelper への差し込み）
│   ├── routes.rb                          独自の URL
│   ├── board_filter_store.rb              ボードの絞り込みの保存（JSON ファイル）
│   ├── controllers/dashboard_controller.rb      集計画面（Groups::ApplicationController を継承）
│   ├── controllers/board_filters_controller.rb  絞り込みの保存先 API
│   └── views/ops_ext/dashboard/show.html.erb   集計画面の枠
└── public/ops-dashboard/                  集計画面のスクリプトと見た目（aggregate.js、dashboard.js、dashboard.css）

lib.sh                                     build.sh などのスクリプト共通の値（VERSION の読み込み、イメージのタグ、dist/ のファイル名）

patches/                                   GitLab CE のソースへの差分（画面の改変。画面のビルド時に当てる）
├── 0001-ops-ext-common.patch              改変した画面が共通で使う処理（app/assets/javascripts/ops_ext/config.js、config_cache.js）
├── 0002-board-new-issue-fields.patch      ボードの「＋」の入力欄
├── 0003-saved-board-filters.patch         ボードの絞り込み保存
├── 0004-label-picker-categories.patch     ラベル選択欄の分類表示と排他
├── 0005-classic-left-menu.patch           14 系の左メニューの動き（見出しをリンクにする、ピン留めを出さない）
└── specs/0100-specs.patch                 上記のテスト（イメージには入れない。改変を確かめるときに使う）
```

画面の改変は、GitLab の既存のファイル7つ（`board_new_issue.vue`、`board_top_bar.vue`、`work_item_labels.vue`、
`work_item_sidebar_dropdown_widget.vue`、`super_sidebar.vue`、`sidebar_menu.vue`、`menu_section.vue`）に手を入れ、
新しい部品を `app/assets/javascripts/ops_ext/` に追加しています。
左メニューは、サーバーが「14 系の並びで表示する」印（`ops_classic_nav`）を付けたときだけ 14 系の動きになり、印がなければ 19 系の左メニューのままです。
改変した画面は、サーバー側の `/-/ops_ext/config.json` から設定を読み、読めない・無効のときは GitLab 本来の動きに戻ります。

**安全策**

- 設定ファイル（`/etc/gitlab/ops_ext.yml`）がない、または `enabled: false` なら何もしません（集計画面と API は 404 になります）
- 設定ファイルは更新すると自動で読み直します（GitLab の再起動は不要）
- 拡張の処理でエラーが起きても、ラベルの保存やイシューの作成は止めず、GitLab の通常の動きになります（エラーは GitLab のログに残ります）
- バージョンアップで差し込み先のクラスがなくなった場合は、その拡張だけ無効にして GitLab を起動します
- 集計画面のスクリプトは GitLab と同じサーバーから配信し、セキュリティ設定（CSP）の nonce を付けて読み込みます。イシューのタイトルなどは HTML として解釈させずに表示します

## 設定ファイル（ops_ext.yml）

`config/ops_ext.yml` は ops-config から生成します。**直接編集せず**、ops-config の定義を変えて生成し直してください。

```bash
cd ~/ops-config
python3 scripts/gen_ops_ext.py --output ~/gitlab-custom/config/ops_ext.yml
```

## 検証環境で使う

画面のビルドには、メモリ 10GB 以上が必要です（実測で Node.js が約 6GB 使います）。PC の WSL でビルドする場合は、`%UserProfile%\.wslconfig` の割り当てを
一時的に増やしてから（PowerShell で `wsl --shutdown` を実行して反映）始めてください。

```ini
[wsl2]
memory=16GB
processors=8
swap=8GB
```

ビルドが終わったら、元の割り当て（8GB など）に戻してかまいません。GitLab を動かすだけなら 8GB で足ります。

```bash
cd ~/gitlab-custom
bash build.sh                      # 単体テスト → 改造イメージを作る（初回は20〜40分。画面のビルド自体は数分で、残りはソースと依存パッケージの取得。2回目以降はキャッシュで速くなる）
# bash build.sh --no-frontend      # 画面の改変を省いて作る（数分）
bash deploy-lab.sh ~/gitlab    # スナップショットを取ってから、gitlab-lab を改造イメージに切り替える
python3 tests/smoke_test.py --env-file ~/ops-config/ops.env
```

改造の中身を更新したときも同じ手順です（`deploy-lab.sh` が設定ファイルも置き直します）。
元の公式イメージに戻すときは `bash deploy-lab.sh ~/gitlab --revert` です。

### 画面での確認

`smoke_test.py` では、API 経由で確かめられる部分（排他制御、起票時の補完、集計画面のファイルの配信）を確認します。
集計画面、絞り込みの保存先、左メニューは、ブラウザでログインして確認します。

1. グループ（maintenance）の「計画 > 集計」で集計画面が開き、数字とグラフが出る
2. リポジトリ（ai-ocr）の「計画 > 集計」で開くと、リポジトリに ai-ocr が選ばれた状態で開く
3. 絞り込みを変えて「適用」すると数字が変わり、URL に条件が入る。CSV が2種類ダウンロードできる
4. 左メニュー：リポジトリ（ai-ocr）を開くと、プロジェクト情報、リポジトリ、イシュー、マージリクエスト、CI/CD、…、設定 の順に並ぶ。
   「イシュー」をクリックすると一覧が開き、その下にリスト・ボード・サービスデスク・マイルストーン・集計が出る。
   閉じている見出し（CI/CD など）にマウスを乗せると中身が出る。ピン留めの欄は出ない。グループ（maintenance）でも同じ形になる
5. 絞り込みの保存先：GitLab の画面を開いたまま、ブラウザの開発者ツールのコンソールで次を実行し、保存と一覧ができる

```js
const t = document.querySelector('meta[name=csrf-token]').content;
await fetch('/groups/maintenance/-/ops_board_filters', { method: 'POST',
  headers: { 'X-CSRF-Token': t, 'Content-Type': 'application/json' },
  body: JSON.stringify({ name: 'テスト', visibility: 'shared', board: 'maintenance/ai-ocr/-/boards/1', query: 'label_name[]=優先度:高' })
}).then(r => r.json());
await fetch('/groups/maintenance/-/ops_board_filters').then(r => r.json());
```

### 単体テスト

```bash
bash tests/run_unit_tests.sh
```

- Ruby: 排他制御・補完・設定の読み込み・絞り込みの保存（GitLab のクラスは偽物で置き換え、差し込み処理の動きも確かめる）
- Ruby: 「計画」メニューの「集計」の出し分け、集計画面のファイルの版
- JavaScript（Node.js があるとき）: 集計ロジック（CSV の数式対策を含む）と、偽の API データで集計画面を描画するテスト。描画テストには jsdom が必要（`npm install jsdom`、なければ飛ばす）

Ruby が入っていなければ、GitLab の公式イメージに入っている Ruby で実行します。

## 社内プロキシの内側でビルドする

社内の PC など、プロキシを通さないと外に出られない環境でビルドする場合の設定です。
プロキシを使わない環境では何もしなくてよく、`.env` がなければ今までどおりプロキシなしで通信します。

ビルドの通信は2種類あり、設定する場所がそれぞれ違います。

| 通信 | 誰が通信するか | 設定する場所 |
| --- | --- | --- |
| 元にするイメージ（node、gitlab/gitlab-ce）の取得 | Docker 本体 | Docker 本体のプロキシ設定（下の 2） |
| apt-get、gitlab.com からの GitLab のソースの取得、yarn install | ビルドの中のコマンド | このフォルダの `.env`（下の 1） |

1. このフォルダに `.env` を作り、プロキシを書く

   ```bash
   cp .env.example .env
   # .env の HTTP_PROXY・HTTPS_PROXY（必要なら NO_PROXY）の行頭の # を外して、社内のプロキシに書き換える
   ```

   `bash build.sh` を実行すると、最初に「プロキシ: http://…（.env）」と表示されます。
   プロキシの値はビルド中だけ使われ、できあがったイメージには残りません。`.env` もイメージには入りません。
   認証付きのプロキシ（`http://ユーザー名:パスワード@…`）の場合、画面にはパスワードを伏せて表示します。`.env` は人に渡さないでください

2. Docker 本体にもプロキシを設定する（まだの場合）

   ```bash
   docker info | grep -i proxy        # 何も出なければ未設定
   sudo mkdir -p /etc/systemd/system/docker.service.d
   sudo tee /etc/systemd/system/docker.service.d/http-proxy.conf >/dev/null <<'CONF'
   [Service]
   Environment="HTTP_PROXY=http://proxy.example.co.jp:8080"
   Environment="HTTPS_PROXY=http://proxy.example.co.jp:8080"
   Environment="NO_PROXY=localhost,127.0.0.1"
   CONF
   sudo systemctl daemon-reload
   sudo systemctl restart docker      # 動いているコンテナ（検証環境の GitLab など）は一度止まり、自動で起動し直す
   docker info | grep -i proxy        # 設定した値が出れば完了
   ```

   `.env` にプロキシを書いたのに Docker 本体が未設定のときは、`build.sh` が注意を表示します。
   元にするイメージがすでに手元にあれば（`docker images` に node と gitlab/gitlab-ce がある）、この設定がなくてもビルドできます。
   検証環境（`gitlab` フォルダ）の `docker compose` でイメージを取得するときも、この設定が使われます。

うまくいかないとき:

| 表示 | 対処 |
| --- | --- |
| `Could not resolve host: gitlab.com`、`Connection timed out` | `.env` のプロキシの値を確認する。`bash build.sh` の最初の「プロキシ:」が「なし」なら `.env` が読まれていない（行頭の # を外したか、このフォルダに置いたか） |
| `failed to resolve source metadata`、`pull access denied`（node、gitlab/gitlab-ce） | Docker 本体のプロキシ（上の 2）が未設定 |
| `SSL certificate problem`、`self signed certificate in certificate chain`、`unable to get local issuer certificate` | 社内のプロキシが通信を検査していて、社内の証明書が必要。今のビルドは社内の証明書には対応していないので、エラーの表示を添えて相談する |
| `407 Proxy Authentication Required` | 認証付きのプロキシ。`.env` を `http://ユーザー名:パスワード@…` の形にする（パスワードに `@` や `:` があれば `%40`、`%3A` に置き換える） |

## 社内の GitLab（EC2、Docker なし）に適用する

画面の改変も適用する場合は、先に Docker のある環境（PC の WSL など）で画面のファイルを取り出しておきます。

```bash
bash build.sh
bash export-frontend.sh            # dist/frontend-<バージョン>-ops<版数>.tar.gz ができる
```

GitLab サーバーにこのフォルダ（`dist/` を含む）を置き、root で実行します。

```bash
sudo bash install-omnibus.sh              # 適用・更新（Puma と Sidekiq を再起動するので、数十秒画面が使えなくなる）
sudo bash install-omnibus.sh --uninstall  # 取り外し
```

- サーバーの GitLab のバージョンと、`VERSION` の GitLab のバージョンが違う場合は中止します
- GitLab 本体のファイルと同じ名前のファイルがあれば、上書きせずに中止します
- 以前の版にあって今回の版にないファイルは削除します
- GitLab 本体のファイルと重なるかは、ファイルを置く前にすべて確かめます（途中で止まって半端な状態にはなりません）
- `dist/` に画面のファイルがあれば、公式の画面のファイルを `/var/opt/gitlab/ops_ext/webpack.orig` に退避してから差し替えます（取り外すときに戻します）。なければ画面の改変は適用しません
- 設定ファイル `/etc/gitlab/ops_ext.yml` がなければ置きます（既にあれば変えないので、更新する場合は手で置き換える）
- **GitLab のパッケージを更新したら、必ず実行し直してください**

## 拡張を止める・取り外す

| したいこと | 方法 | 再起動 |
| --- | --- | --- |
| 一時的に止める | `/etc/gitlab/ops_ext.yml` で `enabled: false` | 不要 |
| 集計画面だけ止める | `/etc/gitlab/ops_ext.yml` の `dashboard` で `enabled: false` | 不要 |
| 完全に取り外す（コンテナ） | `deploy-lab.sh --revert`（公式イメージに戻す） | コンテナの作り直し |
| 完全に取り外す（EC2） | `install-omnibus.sh --uninstall` | Puma・Sidekiq |

## GitLab のバージョンアップ

1. `VERSION` の `GITLAB_VERSION` を新しいバージョンにし、`OPS_REVISION` を 1 に戻す
2. 差し込み先のクラスとメソッドが変わっていないか確認する（`docs/upgrade.md` の確認項目）
3. `bash build.sh`（画面の差分が当たらなければ、ここで止まる。直し方は `docs/upgrade.md`）
4. 検証環境で gitlab-lab を同じバージョンに上げてから `deploy-lab.sh` → `smoke_test.py` → 画面での確認
5. 問題がなければ、社内の GitLab に適用する（画面の改変も適用する場合は `export-frontend.sh` で dist/ を作り直す）

改造の中身を変えたときは、`OPS_REVISION` を1つ上げてから build.sh を実行します（イメージのタグが変わるので、どの改造が入っているか区別できます）。
