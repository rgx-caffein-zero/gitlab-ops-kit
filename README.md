# gitlab-ops-kit

GitLab のイシューボードで保守運用を管理するための一式です。

| フォルダ | 中身 | 置き場所（WSL） |
| --- | --- | --- |
| `gitlab/` | 検証環境（Docker で動かす GitLab 19 CE、Runner、メールの確認用 Mailpit） | `~/gitlab` |
| `ops-config/` | ラベル・ボード・テンプレートの定義と、反映・点検・集計のスクリプト。gitlab-custom の設定ファイル（ops_ext.yml）の生成元 | `~/ops-config` |
| `gitlab-custom/` | GitLab の改造（ラベルの排他、起票時の補完、集計画面、ボードの入力欄と絞り込み保存、ラベル選択欄、14 系の左メニュー） | `~/gitlab-custom` |

使い方は各フォルダの README.md を見てください。

localhost ではなく固定 IP（GPUPC など）でアクセスする場合は、`gitlab/README.md` の「固定 IP でアクセスする」を参照してください（`bash scripts/set-host.sh <IP>` で切り替え）。

## 展開のしかた

```bash
cd ~
unzip gitlab-ops-kit.zip
# すでに同じフォルダがある場合は、中身を上書きする（検証環境のデータ gitlab/gitlab/ などは zip に含まれないので消えない）
cp -r gitlab-ops-kit/gitlab/. ~/gitlab/
cp -r gitlab-ops-kit/ops-config/. ~/ops-config/
cp -r gitlab-ops-kit/gitlab-custom/. ~/gitlab-custom/
```

### 以前の版から更新する場合

この版で、ops-config のテンプレートのうち全リポジトリ共通のもの（Chore・Feature・Routine、MR テンプレート）を
`templates/_shared/` にまとめました。上の `cp -r` は古いファイルを消さないので、次の 4 ファイルずつを手で削除してください
（残っていても同じ内容なので動きは変わりませんが、`_shared/` を直しても反映されなくなります）。

```bash
cd ~/ops-config/templates
for d in service common; do
  rm -f $d/.gitlab/issue_templates/{Chore,Feature,Routine}.md $d/.gitlab/merge_request_templates/Default.md
done
```

## テスト

GitLab がなくても動くテストがあります。改造や定義を変えたら実行してください。

```bash
cd ~/ops-config && python3 -m unittest discover -s tests        # apply.py・check.py・report.py（偽の GitLab API に対して実行）
cd ~/gitlab-custom && bash tests/run_unit_tests.sh              # 改造の Ruby と集計画面の JavaScript
```

## 含めていないもの

- `ops.env`（GitLab のトークン）、検証環境のデータ（`gitlab/gitlab/`、`gitlab/runner/`、`gitlab/snapshots/`）
- `gitlab-custom/dist/`（`export-frontend.sh` で作る画面のファイル。社内に適用するときに作り直す）

社内に持ち込むときは、社内ルールで認められた方法を使い、トークンや検証環境のデータは持ち込まないでください。
