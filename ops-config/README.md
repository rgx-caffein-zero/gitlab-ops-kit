# ops-config

GitLab の運用設定（ラベル・ボード・マイルストーン・イシュー／MR テンプレート）を定義ファイルで管理し、
`scripts/apply.py` で GitLab に反映するためのリポジトリです。

検証環境（個人 PC の gitlab-lab）で方針を固め、同じ定義とスクリプトを社用環境に適用する、という使い方を想定しています。
GitLab Free（CE）19 系で使える機能だけを使っています。

## 考え方

```
グループ（検証環境: maintenance）  ← ラベルはすべてここ（配下の全リポジトリで共通）、横断ボード1枚
├── ai-ocr    ┐ システムごとのリポジトリ（profile: service）
├── avs       ┘   そのシステムのアラート・問い合わせ・開発を、自分のボードで管理
└── ops-lab     案件横断の共通リポジトリ（profile: common）
```

- **ラベル**はすべてグループに作るので、配下のどのリポジトリでも同じものが使えます
- **ボードとテンプレート**は「profile」単位で定義し、同じ profile のリポジトリに同じものを配ります。システムが増えたら `config/projects.yml` に1ブロック足すだけです
- **ボードのオープン・クローズ列は非表示**にしています（ボード単位の設定なので、見る人全員に反映されます）。起票直後は各ボードの「受付」列が受付箱になります
- **状態ラベルはボードごとに専用**です。イシューは、付いている状態ラベルの列があるボードにだけ表示されます（ラベルの一覧は `docs/labels.md`）

## ファイル構成

```
ops-config/
├── config/
│   ├── projects.yml          グループとリポジトリ（検証環境用。ダミーのリポジトリを作る）
│   ├── projects.company.yml  グループとリポジトリ（社用環境用の雛形。既存のリポジトリに設定だけ行う）
│   ├── labels.yml            ラベル（状態・種別・優先度・補助）
│   └── boards.yml            profile ごとのボード、グループのボード
├── templates/
│   ├── _shared/              すべての profile のリポジトリに置くファイル（Chore・Feature・Routine、MR テンプレート）
│   ├── service/              システムごとのリポジトリだけに置くファイル（Alert・Inquiry・Bug）
│   └── common/               共通リポジトリだけに置くファイル（共通基盤向けの Alert、週次アラートログ）
├── scripts/
│   ├── apply.py              定義を GitLab に反映するスクリプト
│   ├── check.py              ラベルの付け忘れ・重複を確認するスクリプト（何も変更しない）
│   ├── report.py             月次の集計レポート（何も変更しない）
│   ├── gen_ops_ext.py        改造版 GitLab（gitlab-custom）の設定ファイル ops_ext.yml を生成する
│   └── opslib.py             上のスクリプトが共通で使う処理（接続、定義の読み込み、状態ラベルなどの決め方）
├── tests/                    スクリプトのテスト（偽の GitLab API に対して実行する。GitLab は不要）
├── docs/
│   ├── rules.md              運用ルール（ボードの使い方、起票基準、優先度、会議体）
│   ├── labels.md             ラベルの一覧と意味
│   └── setup-checklist.md    apply.py では反映できない手動設定の一覧
├── .gitlab-ci.yml            CI から反映する場合のパイプライン（任意）
└── ops.env.example           接続情報の雛形
```

`templates/_shared/` と `templates/<profile>/` の中身が、その profile のリポジトリに同じパスでコミットされます。
同じパスのファイルが両方にある場合は `templates/<profile>/` のほうを使います（profile ごとに中身を変えたいときは、`_shared/` から profile 側へコピーして書き換える）。

## 使い方（検証環境）

### 0. 以前の版を適用済みの場合

種別・優先度・補助のラベルは、`renamed_from` によって新しい名前に自動で変更されます。
次のラベルは自動では引き継げないので、`--apply` の前に GitLab のグループの「管理 > ラベル」から削除してください
（apply.py の確認表示で「定義にないグループラベル」として表示されます）。

- 新規、対応中（ボードごとの「受付」「対応中」ラベルに分かれたため）
- アラート起点、問い合わせ起点、社内起点（起点ラベルは廃止）

ラベルを削除すると、そのラベルを使っていたボードの列も一緒に消えます（イシュー自体は消えません）。
削除したラベルが付いていたイシューは状態ラベルがなくなるので、反映後に `python3 scripts/check.py` で確認し、新しい列に振り分けてください。

さらに古い版（service-ops / app の構成、`st::` ラベル）を適用済みの場合は、gitlab-lab で適用前のスナップショットに戻すほうが簡単です。

```bash
cd ~/gitlab
bash scripts/restore.sh        # 引数なしで実行すると、スナップショットの一覧が表示される
bash scripts/restore.sh snapshots/lab-YYYYMMDD-HHMMSS.tgz
```

### 1. 準備

```bash
sudo apt-get install -y python3-yaml     # 未導入の場合のみ
cd ~/ops-config
cp ops.env.example ops.env
nano ops.env      # GITLAB_TOKEN を書き換える
```

トークンは GitLab の「プロフィールを編集 > アクセストークン」で、スコープ `api` を付けて作成します。
グループやリポジトリを作るため、root か管理者ユーザーで作成してください。

### 2. 変更内容を確認する（何も変更しない）

```bash
python3 scripts/apply.py
```

`+ [作成]` `~ [更新]` `- [削除]` の形で、反映される予定の内容が表示されます。

### 3. 反映する

```bash
python3 scripts/apply.py --apply
```

最後に各ボードの URL が表示されます。チームに共有してください。

### 4. グループのボードを仕上げる

Free 版では、グループのボードを API から新規作成できません。
グループの「計画 > イシューボード」を画面で一度開くと自動で作られるので、その後にもう一度 `--apply` で実行すると、緊急・高 の列と表示設定が入ります。

### 5. このリポジトリを GitLab に置く

apply.py が空のリポジトリ `maintenance/ops-config` を作っているので、そこに push します。
パスワードを聞かれたら、ユーザー名と、パスワードの代わりにアクセストークンを入力します。

```bash
cd ~/ops-config
git init -b main
git add .
git commit -m "ops-config 初版"
git remote add origin http://localhost:8929/maintenance/ops-config.git   # 固定 IP の GitLab なら localhost をその IP に変える
git push -u origin main
```

`ops.env` は `.gitignore` で除外されているのでコミットされません。

## ラベルの確認（check.py）

```bash
python3 scripts/check.py
```

開いているイシューのうち、次のものを一覧で表示します（何も変更しません）。週次定例の前に実行する想定です。

- 状態ラベルがない（どのボードにも表示されない）、または2つ以上付いている
- 種別がない、または2つ以上付いている
- 優先度がない（「受付」列のものは除く）、または2つ以上付いている

`--fail` を付けると、問題があったときに終了コード 1 で終わります（CI で定期実行する場合に使う）。

## 月次の集計（report.py）

```bash
python3 scripts/report.py                     # 先月分
python3 scripts/report.py --month 2026-12     # 指定した月
python3 scripts/report.py --from 2026-10-01 --to 2026-12-31   # 任意の期間
python3 scripts/report.py --format markdown   # Wiki やイシューに貼る形式
python3 scripts/report.py --format csv > report.csv   # Excel で開く形式
```

グループ配下の全リポジトリを、ボードではなく「種別:」ラベルで集計します（何も変更しません）。アラートのイシューを開発・作業ボードへ移しても、アラートの件数から消えません。

| 集計項目 | 内容 |
| --- | --- |
| 種別ごとの件数 | 期間中の起票・クローズ件数と、期間の終わりに開いていた件数 |
| うち開発で恒久対策 | 種別:アラートのうち、開発・作業ボードへ移したもの（完了・クローズ後も含む） |
| うち再発 | 種別:アラートのうち「再発」が付いたもの |
| うち開発イシューあり | 種別:問い合わせのうち、開発・作業ボードのイシューと「関連イシュー」でリンクしているもの |
| 開発・作業ボードに入ったもの | 期間中に起票され、状態ラベルが開発・作業ボードのものの種別内訳 |
| 優先度の内訳、リポジトリ別 | 期間中に起票したものの内訳 |
| 個別起票しなかったアラート | 週次アラートログのコメント数 |

月の区切りは日本時間です。分類は実行した時点のラベルで行うため、ラベルを後から付け替えると過去の月の集計結果も変わります。

## 改造版 GitLab（gitlab-custom）の設定ファイル

改造版 GitLab を使う場合は、ラベルの排他制御と起票時の補完の設定（`ops_ext.yml`）を、この定義から生成します。

```bash
python3 scripts/gen_ops_ext.py --output ~/gitlab-custom/config/ops_ext.yml
```

- 排他にする分類: 状態（`boards.yml` の列）、種別・優先度（`labels.yml` の `exclusive_prefixes`）
- 起票時の補完: `boards.yml` の各ボードの `completion`

ラベルやボードの定義を変えたら、apply.py での反映に加えて、`ops_ext.yml` も生成し直して GitLab サーバーの `/etc/gitlab/ops_ext.yml` に置いてください（再起動は不要）。

## 方針を調整するときの流れ

1. GitLab の画面で実際に使ってみる
2. 変えたい点を `config/` や `templates/` に反映する（画面だけで変えると、社用環境に持っていけません）
3. `python3 scripts/apply.py` で差分を確認し、`--apply` で反映する
4. 区切りのよいところで、gitlab-lab の `bash scripts/reset.sh` で空の環境に戻し、
   `--apply` だけで同じ状態を再現できるか確認する（社用環境への適用リハーサル）

何度実行しても同じ結果になるように作ってあります。差分がなければ「差分はありません」と表示されます。

## 社用環境に適用するとき

1. このリポジトリ（テキストのみ）を、社内規程で認められた手段で社用環境に移す。`ops.env` は含めない
2. `config/projects.company.yml` の `<...>` を実際のグループパス・共通リポジトリ名に書き換える
3. 社用環境の GitLab でアクセストークンを作り、`ops.env` を作る

   ```
   GITLAB_API_URL=https://<社内GitLabのホスト>/api/v4
   GITLAB_TOKEN=glpat-...
   PROJECTS_FILE=projects.company.yml
   ```

4. `python3 scripts/apply.py` で差分を確認する。とくに次の点を見る
   - 既存のラベルと名前が重なっていないか（同じ名前があれば作成されず、色と説明だけが更新される）
   - 各リポジトリが「既存」と表示されているか（見つからない場合は警告が出て、そのリポジトリは飛ばされる）
5. `--apply` で反映し、`docs/setup-checklist.md` の手動設定を進める

社用環境の projects.company.yml は `create_if_missing: false` にしてあるので、apply.py がリポジトリを新しく作ることはありません。

社内のネットワークでプロキシ（`HTTP_PROXY` / `HTTPS_PROXY`）を使っている場合、社内の GitLab 宛てもプロキシを通ってしまうことがあります。
接続できないときは `NO_PROXY` に GitLab のホスト名を追加してください。

## PyYAML を読み込めないと表示される

スクリプトは PyYAML を使います。入れたはずなのに「PyYAML を読み込めません」と出る場合は、
**PyYAML を入れた先の Python と、スクリプトを実行している Python が別物**になっています。
GPU を使う PC では、conda・pyenv・venv の python3 が PATH の先頭にあることが多く、
`sudo apt-get install python3-yaml` は Ubuntu 標準の Python（`/usr/bin/python3`）にしか入りません。

エラーに「実行している Python」が表示されるので、まずそれを確認します。次のコマンドでも確認できます。

```bash
which -a python3                                  # 複数出たら、一番上が実際に使われる
python3 -c "import sys; print(sys.executable)"    # 実行している Python
/usr/bin/python3 -c "import yaml; print(yaml.__file__)"   # Ubuntu 標準の Python に PyYAML が入っているか
```

直し方は、次のどれか1つです。

| 方法 | コマンド | 向いている場合 |
| --- | --- | --- |
| Ubuntu 標準の Python で動かす | `sudo apt-get install -y python3-yaml` のあと `/usr/bin/python3 scripts/apply.py` | いちばん確実。conda などを触りたくない |
| 実行している Python に入れる | `python3 -m pip install pyyaml` | conda・pyenv の Python をそのまま使いたい |
| このリポジトリ専用の venv を作る | 下のコマンド | ほかの環境に影響を出したくない |

```bash
sudo apt-get install -y python3-venv     # 未導入の場合のみ
python3 -m venv .venv
.venv/bin/pip install pyyaml
.venv/bin/python scripts/apply.py         # 以後は .venv/bin/python で実行する
```

補足:

- Ubuntu 23.04 以降は、標準の Python に `pip install` すると `externally-managed-environment` で断られ、PyYAML は入りません。
  標準の Python には apt（`python3-yaml`）で入れるか、venv を使ってください
- 社内のプロキシの内側で `pip install` が失敗する場合は、`pip install --proxy http://<プロキシ>:<ポート> pyyaml` のようにプロキシを指定します
- `sudo python3 scripts/apply.py` のように sudo を付けると、別の Python（root の環境）で動くことがあります。スクリプトは sudo なしで実行してください
- `.venv/` はリポジトリに含めないでください（`.gitignore` に入れてあります）

## 注意

- **ラベルは削除しません**。定義から外しても GitLab には残ります（イシューからラベルが外れるのを防ぐため）。不要なラベルは画面で削除してください
- **ラベル名を変えるときは `renamed_from` に古い名前を書きます**。apply.py が既存のラベルを名前変更するので、イシューに付いたラベルは外れません。書かずに名前だけ変えると、別のラベルとして新規作成されます
- **ボードの列**は、定義にない列があっても既定では削除しません。`--prune` を付けると削除します（イシューやラベルには影響しません）
- **ボードの名前**で同じボードかどうかを判断しています。画面でボード名を変えると、次の `--apply` で定義の名前のボードが新しく作られます
- **テンプレート**は、定義側の内容で上書きします。画面やリポジトリでテンプレートを直接編集した場合、次の `--apply` で元に戻るので、必ず `templates/` 側を編集してください
- **テンプレートの反映は main への直接コミット**です（コミットメッセージ「ops-config: イシュー・MR テンプレートを反映」）。普段の開発で main に直接コミットする運用を前提にしたものではありません

## スクリプトを変更したとき

```bash
python3 -m unittest discover -s tests -v
```

偽の GitLab API（`tests/fake_gitlab.py`）に対して apply.py・check.py・report.py を実際に実行し、反映内容と集計結果を確かめます。
gitlab-custom の `config/ops_ext.yml` が定義から生成し直されているかも確認します（生成し忘れているとテストが失敗します）。

## CI から反映する（任意）

`.gitlab-ci.yml` を使うと、MR で差分を確認し、main にマージしたあと手動ジョブで反映できます。
設定方法はファイル先頭のコメントを参照してください。定義の変更を MR でレビューしてから反映できるので、社用環境ではこちらの運用がおすすめです。
