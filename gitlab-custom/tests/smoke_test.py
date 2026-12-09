#!/usr/bin/env python3
"""改造版 GitLab の動作確認（実際の GitLab に対して実行する）

  python3 tests/smoke_test.py --env-file ~/ops-config/ops.env
  python3 tests/smoke_test.py --env-file ~/ops-config/ops.env --project maintenance/avs --keep

テスト用のイシューを作り、ラベルの排他制御と起票時の補完が効いているかを確かめる。
終わったらテスト用のイシューを削除する（--keep で残す）。削除には管理者かオーナーのトークンが必要。
ops-config を適用済み（ラベル・テンプレートがある）のリポジトリで実行すること。
"""

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path


def load_env_file(path):
    if not path or not Path(path).expanduser().is_file():
        return
    for line in Path(path).expanduser().read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


QUICK_ACTION_LINE = re.compile(r"^/[a-z_]+(\s|$)")


def quick_action_lines(text):
    """行頭がクイックアクションの行（コードブロックの中は除く）。文中の /label などは対象外"""
    found, in_code = [], False
    for line in text.splitlines():
        if line.lstrip().startswith("```"):
            in_code = not in_code
            continue
        if not in_code and QUICK_ACTION_LINE.match(line):
            found.append(line)
    return found


class Api:
    def __init__(self, base, token):
        self.base = base.rstrip("/")
        self.token = token

    def call(self, method, path, data=None, raw=False):
        body = json.dumps(data).encode() if data is not None else None
        req = urllib.request.Request(self.base + path, data=body, method=method,
                                     headers={"PRIVATE-TOKEN": self.token, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                content = r.read()
        except urllib.error.HTTPError as e:
            raise RuntimeError(f"{method} {path} -> HTTP {e.code}: {e.read()[:200]!r}") from None
        if raw:
            return content.decode("utf-8", "replace")
        return json.loads(content) if content else None


def main():
    p = argparse.ArgumentParser(description="改造版 GitLab の動作確認")
    p.add_argument("--env-file", default="~/ops-config/ops.env")
    p.add_argument("--project", default="maintenance/ai-ocr", help="テストに使うリポジトリ（service プロファイルのもの）")
    p.add_argument("--keep", action="store_true", help="テスト用のイシューを削除せずに残す")
    args = p.parse_args()

    load_env_file(args.env_file)
    base, token = os.environ.get("GITLAB_API_URL"), os.environ.get("GITLAB_TOKEN")
    if not base or not token:
        sys.exit("エラー: GITLAB_API_URL と GITLAB_TOKEN を設定してください（--env-file で ops.env を指定）")
    api = Api(base, token)
    web = base.rsplit("/api/v4", 1)[0]
    pid = urllib.parse.quote(args.project, safe="")

    results = []
    created = []

    def check(name, ok, detail=""):
        results.append((name, ok, detail))
        print(f"  {'OK ' if ok else 'NG '} {name}{'' if ok else '  … ' + detail}")

    def new_issue(title, labels, description=None):
        data = {"title": f"[smoke-test] {title}", "labels": ",".join(labels)}
        if description is not None:
            data["description"] = description
        issue = api.call("POST", f"/projects/{pid}/issues", data)
        created.append(issue["iid"])
        return issue

    def get(iid):
        return api.call("GET", f"/projects/{pid}/issues/{iid}")

    def labels(issue):
        return sorted(issue["labels"])

    print(f"接続先: {base}  リポジトリ: {args.project}\n")
    try:
        print("■ 起票時の補完")
        i1 = new_issue("ボードの＋からアラート受付で作成", ["アラート受付"])
        check("種別:アラートが自動で付く", "種別:アラート" in i1["labels"], f"ラベル: {labels(i1)}")
        desc = i1.get("description") or ""
        check("説明に Alert テンプレートが入る", "## 概要" in desc, f"説明の先頭: {desc[:40]!r}")
        qa_lines = quick_action_lines(desc)
        check("テンプレートのクイックアクション行（行頭の /label など）は残らない", not qa_lines,
              f"残っている行: {qa_lines[:3]}")
        check("アラートは機密にならない", not i1["confidential"])

        i2 = new_issue("ボードの＋から問い合わせ受付で作成", ["問い合わせ受付"])
        check("問い合わせは機密になる", i2["confidential"] is True)
        check("種別:問い合わせが自動で付く", "種別:問い合わせ" in i2["labels"], f"ラベル: {labels(i2)}")

        i3 = new_issue("説明ありで作成", ["アラート受付"], description="手で書いた説明")
        check("説明がある場合はテンプレートで上書きしない", i3.get("description") == "手で書いた説明",
              f"説明: {(i3.get('description') or '')[:40]!r}")

        print("\n■ ラベルの排他制御")
        api.call("PUT", f"/projects/{pid}/issues/{i1['iid']}", {"add_labels": "開発受付"})
        now = get(i1["iid"])
        check("開発受付を付けるとアラート受付が外れる（状態）",
              "開発受付" in now["labels"] and "アラート受付" not in now["labels"], f"ラベル: {labels(now)}")
        check("状態を変えても種別:アラートは残る", "種別:アラート" in now["labels"], f"ラベル: {labels(now)}")

        api.call("PUT", f"/projects/{pid}/issues/{i1['iid']}", {"add_labels": "優先度:高"})
        api.call("PUT", f"/projects/{pid}/issues/{i1['iid']}", {"add_labels": "優先度:低"})
        now = get(i1["iid"])
        prio = [x for x in now["labels"] if x.startswith("優先度:")]
        check("優先度は最後に付けたものだけ残る", prio == ["優先度:低"], f"優先度: {prio}")

        try:
            # クイックアクションだけのコメントは、GitLab のバージョンによってはエラー扱いで返ることがある（適用はされる）
            api.call("POST", f"/projects/{pid}/issues/{i1['iid']}/notes", {"body": '/label ~"優先度:緊急"'})
        except RuntimeError:
            pass
        now = get(i1["iid"])
        prio = [x for x in now["labels"] if x.startswith("優先度:")]
        check("クイックアクションでも排他になる", prio == ["優先度:緊急"], f"優先度: {prio}")

        api.call("PUT", f"/projects/{pid}/issues/{i1['iid']}", {"labels": "開発中,レビュー中,種別:アラート"})
        now = get(i1["iid"])
        st = [x for x in now["labels"] if x in ("開発中", "レビュー中")]
        check("全置換で2つ指定したら後ろのものが残る", st == ["レビュー中"], f"状態: {st}")

        print("\n■ 集計画面のファイル")
        for name, marker in (("aggregate.js", "OpsDashboardAggregate"), ("dashboard.js", "ops-dashboard"),
                             ("dashboard.css", ".ops-dashboard")):
            try:
                body = Api(web, token).call("GET", f"/ops-dashboard/{name}", raw=True)
                check(f"{name} が配信されている", marker in body, "中身が想定と違う")
            except RuntimeError as e:
                check(f"{name} が配信されている", False, str(e))
    except RuntimeError as e:
        print(f"\nエラー: {e}")
        results.append(("API 呼び出し", False, str(e)))
    finally:
        if created and not args.keep:
            for iid in created:
                try:
                    api.call("DELETE", f"/projects/{pid}/issues/{iid}")
                except RuntimeError as e:
                    print(f"  （テスト用イシュー #{iid} を削除できませんでした: {e}）")
        elif created:
            print(f"\nテスト用のイシューを残しました: {', '.join('#' + str(i) for i in created)}")

    ng = [r for r in results if not r[1]]
    print(f"\n結果: {len(results) - len(ng)}/{len(results)} 件 OK")
    print("集計画面と、ボードの絞り込みの保存先は、README の「画面での確認」に沿って確認してください。")
    sys.exit(1 if ng else 0)


if __name__ == "__main__":
    main()
