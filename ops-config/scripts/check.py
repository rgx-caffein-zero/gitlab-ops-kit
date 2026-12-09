#!/usr/bin/env python3
"""ラベルの付け忘れ・重複を確認するスクリプト（何も変更しない）

  python3 scripts/check.py           # 問題のあるイシューを一覧表示する
  python3 scripts/check.py --fail    # 問題があれば終了コード 1（CI で定期実行する場合）

グループ配下の開いているイシューを調べ、次のものを表示する。
  - 状態ラベル（ボードの列）がない → どのボードにも表示されない
  - 状態ラベルが 2 つ以上
  - 種別（種別:〜）がない、または 2 つ以上
  - 優先度（優先度:〜）がない（「受付」列のものは除く）、または 2 つ以上

接続先・グループは apply.py と同じ（ops.env、PROJECTS_FILE、GROUP_PATH）。
"""

import argparse
import sys

from opslib import ApiError, Connection, OpsDefinitions, add_connection_args

INTAKE_SUFFIX = "受付"   # この名前で終わる状態ラベルは「未トリアージ」とみなし、優先度なしを許す


def find_problems(labels, defs, status_labels):
    """1 件のイシューのラベルの問題点の一覧"""
    status = [label for label in labels if label in status_labels]
    types = [label for label in labels if label.startswith(defs.type_prefix)]
    priorities = [label for label in labels if label.startswith(defs.priority_prefix)]

    found = []
    if not status:
        found.append("状態ラベルなし（どのボードにも表示されない）")
    elif len(status) > 1:
        found.append(f"状態ラベルが複数: {'、'.join(status)}")
    if not types:
        found.append("種別なし")
    elif len(types) > 1:
        found.append(f"種別が複数: {'、'.join(types)}")
    in_intake = any(s.endswith(INTAKE_SUFFIX) for s in status)
    if not priorities and not in_intake:
        found.append("優先度なし")
    elif len(priorities) > 1:
        found.append(f"優先度が複数: {'、'.join(priorities)}")
    return found


def main():
    parser = argparse.ArgumentParser(description="ラベルの付け忘れ・重複を確認する（何も変更しない）")
    parser.add_argument("--fail", action="store_true", help="問題があれば終了コード 1 で終わる")
    add_connection_args(parser)
    args = parser.parse_args()

    conn = Connection(args)
    defs = OpsDefinitions.load()
    status_labels = set(defs.status_labels)

    group = conn.find_group()
    try:
        issues = conn.api.get_all(f"/groups/{group['id']}/issues",
                                  {"state": "opened", "include_subgroups": "true", "scope": "all"})
    except ApiError as e:
        sys.exit(f"エラー: API の呼び出しに失敗しました: {e}")

    problems = []
    for issue in issues:
        if defs.is_excluded(issue):
            continue
        found = find_problems(issue.get("labels") or [], defs, status_labels)
        if found:
            problems.append((issue, found))

    print(f"グループ: {conn.group_path}（開いているイシュー {len(issues)}件を確認）")
    if not problems:
        print("問題のあるイシューはありません。")
        return

    print(f"問題のあるイシュー: {len(problems)}件\n")
    problems.sort(key=lambda x: x[0].get("references", {}).get("full", ""))
    for issue, found in problems:
        ref = issue.get("references", {}).get("full") or f"#{issue.get('iid')}"
        print(f"■ {ref} {issue['title']}")
        for f in found:
            print(f"    - {f}")
        print(f"    {issue.get('web_url', '')}")
    if args.fail:
        sys.exit(1)


if __name__ == "__main__":
    main()
