# GitLab 19 CE 検証環境（WSL2 + Docker）

運用方針（ラベル・ボード・テンプレート・自動化）を試すための、個人用の GitLab 検証環境です。
GitLab 本体・GitLab Runner・メール確認用の Mailpit を Docker Compose で動かします。

| 用途 | URL |
| --- | --- |
| GitLab | http://localhost:8929 |
| メール確認画面（Mailpit） | http://localhost:8025 |
| Git (SSH) | ssh://git@localhost:2424 |

固定 IP でほかの PC からも使う場合は、`localhost` の部分がその IP になります（「固定 IP でアクセスする」を参照）。

## 前提

- WSL2 の Ubuntu に Docker Engine と docker compose プラグインが入っていること
- WSL にメモリ 8GB 程度を割り当てていること（`windows/.wslconfig.sample` を参照）
- このフォルダを **WSL のホーム配下**（例: `~/gitlab`）に置くこと。`/mnt/c` 配下では動かしません

## 展開

Windows でダウンロードした zip は、WSL の中で展開し、このフォルダを `~/gitlab` に置きます（手順は gitlab-ops-kit の README.md の「展開のしかた」）。

```bash
sudo apt-get install -y unzip            # 未導入の場合のみ
cp /mnt/c/Users/<Windowsのユーザー名>/Downloads/gitlab-ops-kit.zip ~/
cd ~ && unzip gitlab-ops-kit.zip && cp -r gitlab-ops-kit/gitlab/. ~/gitlab/ && cd ~/gitlab
```

スクリプトはすべて `bash scripts/xxx.sh` の形で実行するので、実行権限がなくても動きます。

## はじめての起動

1. `.env` の `GITLAB_VERSION` を、社用環境の GitLab と同じマイナーバージョンに合わせる
2. 起動する（初回は 3〜10 分）。最後に root の初期パスワードが表示される

   ```bash
   bash scripts/start.sh
   ```

3. http://localhost:8929 に `root` でログインし、すぐにパスワードを変更する
4. 「管理エリア > 設定 > 一般 > サインアップの制限」で新規登録をオフにする
5. Runner を登録する（「管理エリア > CI/CD > Runner > インスタンス Runner を作成」で「タグのないジョブを実行」にチェックを入れて作成し、表示されたトークンを使う）

   ```bash
   bash scripts/register-runner.sh glrt-xxxxxxxx
   ```

6. テスト用プロジェクトに `samples/.gitlab-ci.yml` をコミットし、パイプラインが成功することを確認する
7. 「管理エリア > 設定 > CI/CD > 変数」に `GITLAB_API_URL` = `http://gitlab:8929/api/v4` を登録する
   （CI ジョブから API を呼ぶ自動化スクリプトはこの変数を使う。`CI_API_V4_URL` は localhost になりジョブから届かない）

## スクリプト一覧

| コマンド | 内容 |
| --- | --- |
| `bash scripts/start.sh` | 起動（初回はフォルダ作成と初期パスワード表示も行う） |
| `bash scripts/stop.sh` | 停止（データは残る） |
| `bash scripts/status.sh` | コンテナ・メモリ・ディスク・GitLab 内部サービスの状態を表示 |
| `bash scripts/register-runner.sh <トークン>` | Runner を登録 |
| `bash scripts/set-host.sh <IP>` | アクセスに使うホスト名（IP）を変えて反映する。`localhost` で元に戻す |
| `bash scripts/snapshot.sh` | 停止してデータ一式を `snapshots/` に保存し、再起動 |
| `bash scripts/restore.sh <ファイル>` | スナップショットの状態に戻す |
| `bash scripts/reset.sh` | まっさらな状態に戻す（直前の状態はスナップショットに残る） |
| `bash scripts/upgrade.sh <タグ>` | スナップショットを取ってからバージョンアップ |

`snapshot` / `restore` / `reset` / `upgrade` は内部で `sudo` を使います（GitLab のデータはコンテナ内のユーザー所有のため）。

スナップショットには、データ（`gitlab/`・`runner/`）と `.env`・`docker-compose.yml` のほか、改造イメージに切り替えている場合は
`docker-compose.override.yml`（gitlab-custom の `deploy-lab.sh` が作る）も入ります。`restore.sh` はこれらをすべてその時点のものに戻します。

## 固定 IP でアクセスする（GPUPC など）

IP を固定した PC で動かし、ほかの PC のブラウザからも使う場合の手順です。WSL ではなく Ubuntu に直接 Docker を入れた PC でも、手順は同じです。

1. いつもどおり `bash scripts/start.sh` で起動する（初回はこの時点では localhost のままでよい）
2. ホスト名をその PC の固定 IP に変える

   ```bash
   bash scripts/set-host.sh 192.168.10.50   # 固定 IP に置き換える。引数なしで実行すると IP の候補が出る
   ```

   `.env` の `GITLAB_HOST` が書き換わり、GitLab が作り直されます（数分。データはそのまま）。
   GitLab が画面のリンク、通知メール、clone の URL に使うアドレスが `http://192.168.10.50:8929` になります。
3. ほかの PC のブラウザで `http://192.168.10.50:8929` を開く
4. ops-config の `ops.env` の `GITLAB_API_URL` を `http://192.168.10.50:8929/api/v4` に変える

開けない場合は、その PC のファイアウォールを確認します（Ubuntu の ufw が有効なとき）。

```bash
sudo ufw status
sudo ufw allow from 192.168.10.0/24 to any port 8929 proto tcp   # 社内の網だけに許可する例。網の範囲は環境に合わせる
# メール確認画面（8025）、Git の SSH（2424）もほかの PC から使う場合は同様に許可する
```

注意:

- 固定 IP にすると、同じ網にいる人なら誰でもログイン画面を開けます。root のパスワードを必ず変え、
  「管理者 > 設定 > 一般 > サインアップの制限」で新規登録をオフにしてください
- メール確認画面（8025）にはログインがなく、開けた人は GitLab が送ったメールをすべて読めます。ほかの PC から見る必要がなければ許可しないでください
- CI ジョブ（Runner）は GitLab にコンテナ間の名前（`gitlab`）で接続するので、IP を変えても登録し直す必要はありません
- 元に戻すときは `bash scripts/set-host.sh localhost`

## ファイル構成

```
~/gitlab/
├── docker-compose.yml       GitLab・Runner・Mailpit の定義
├── .env                     バージョンとデータ保存先
├── ops.env.example          自動化スクリプト用の接続情報の雛形（ops.env にコピーして使う）
├── .gitignore               データとトークンをコミットしないための設定
├── scripts/                 操作スクリプト（共通の処理は scripts/lib.sh）
├── samples/.gitlab-ci.yml   Runner の動作確認用
├── windows/.wslconfig.sample  WSL のメモリ設定の例
├── gitlab/                  （起動後に作成）GitLab の設定・ログ・データ
├── runner/config/           （起動後に作成）Runner の設定
└── snapshots/               （起動後に作成）スナップショット
```

## 注意

- この環境に顧客情報や社内の実データは入れないでください（ダミーデータで検証する）
- 社用環境へ持ち込むのは、ラベル・ボード定義、適用スクリプト、テンプレートなどのテキストだけです。
  `gitlab/`・`runner/`・`snapshots/`・`ops.env` はトークンや秘密鍵を含むため持ち出さないでください
- Runner は `docker.sock` をマウントしており、ホスト側の Docker を操作できます。個人の検証環境に限った構成です

## よくあるトラブル

| 症状 | 対処 |
| --- | --- |
| 502 エラーが出る | 起動直後は数分待つ。続く場合は `bash scripts/status.sh` と `docker compose logs gitlab` を確認 |
| 動作が重い・再起動を繰り返す | `free -h` を確認し、`.wslconfig` の memory を増やして `wsl --shutdown` |
| Windows から localhost:8929 が開けない | `wsl --shutdown` 後に開き直す。だめなら WSL で `hostname -I` の IP で開く |
| パイプラインが「保留」のまま動かない | Runner の編集画面で「タグのないジョブを実行」にチェック、「一時停止」でないことを確認。プロジェクトの 設定 > CI/CD > Runner でインスタンス Runner が有効かも確認 |
| Runner のログに `request_concurrency` の警告が出る | `runner/config/config.toml` の `[[runners]]` 直下に `request_concurrency = 4` を追加（自動で再読み込みされる） |
| CI ジョブのクローンが失敗する | `runner/config/config.toml` に `clone_url = "http://gitlab:8929"` と `network_mode = "gitlab-net"` があるか確認 |
| スリープ後にログインやトークンがおかしい | WSL の時計ずれ。`date` で確認し、`sudo hwclock -s` |
| 固定 IP にしたのに、リンクやメールの URL が localhost のまま | `bash scripts/set-host.sh <IP>` で変える（`.env` を手で書き換えた場合は `docker compose up -d gitlab` で作り直す） |
| ほかの PC から開けない | `ping <IP>` が通るか、その PC で `sudo ufw status` を確認し 8929 を許可。社内のネットワーク機器でポートが止められていないかも確認 |
| 設定変更が反映されない | `docker-compose.yml` を変えたら `docker compose up -d` で作り直す |
