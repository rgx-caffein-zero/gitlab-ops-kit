#!/usr/bin/env python3
"""改造版 GitLab（gitlab-custom）の設定ファイル ops_ext.yml を生成する

  python3 scripts/gen_ops_ext.py > ops_ext.yml
  python3 scripts/gen_ops_ext.py --output ../gitlab-custom/config/ops_ext.yml

ops-config の定義（config/labels.yml、config/boards.yml）から、次を組み立てる。
  - 排他にするラベルの分類: 状態（全ボードの列のラベル）、labels.yml の exclusive_prefixes
  - 起票時の補完: boards.yml の各ボードの completion
  - 集計画面の設定（boards.yml の report、labels.yml の種別・優先度）

GitLab には接続しない。生成したファイルは GitLab サーバーの /etc/gitlab/ops_ext.yml に置く
（ファイルの更新は自動で読み込まれるので、GitLab の再起動は不要）。
"""

import argparse
import sys
from pathlib import Path

import yaml

from opslib import OpsDefinitions

HEADER = """\
# gitlab-custom（改造版 GitLab）の設定ファイル
# ops-config の scripts/gen_ops_ext.py で生成。直接編集せず、ops-config の定義を変えて生成し直すこと。
# 置き場所: /etc/gitlab/ops_ext.yml（更新すると自動で読み込まれる。GitLab の再起動は不要）
# enabled: false にすると、すべての拡張が止まる
"""


def completion_rules(defs):
    """ボードの completion から起票時の補完ルールを作る。同じ内容のルールは 1 つにまとめ、使うボードの名前を並べる"""
    rules = {}
    for board in defs.boards():
        comp = board.get("completion")
        if not comp:
            continue
        rule = {
            "status_labels": list(board.get("lists") or []),
            "add_labels": list(comp.get("add_labels") or []),
            "template": comp.get("template"),
            "confidential": bool(comp.get("confidential", False)),
            "type_choices": [dict(c) for c in comp.get("type_choices") or []],
        }
        key = (tuple(rule["status_labels"]), tuple(rule["add_labels"]), rule["template"], rule["confidential"],
               tuple((c["label"], c["template"]) for c in rule["type_choices"]))
        same = rules.setdefault(key, dict(rule, boards=[]))
        if board["name"] not in same["boards"]:
            same["boards"].append(board["name"])
    return list(rules.values())


def build(defs=None):
    defs = defs or OpsDefinitions.load()
    status_labels = defs.status_labels

    missing = [n for n in status_labels if n not in defs.label_names]
    if missing:
        sys.exit(f"エラー: boards.yml の列に、labels.yml にないラベルがあります: {', '.join(missing)}")

    groups = [{"name": "状態", "labels": status_labels}]
    groups += [{"name": g["name"], "prefix": g["prefix"]} for g in defs.exclusive_prefixes]

    return {
        "enabled": True,
        "exclusive_label_groups": groups,
        "issue_completion": completion_rules(defs),
        # 集計画面の設定（report.py と同じ数え方にするため、同じ定義から作る）
        "dashboard": {
            "enabled": True,
            "menu_title": "集計",
            "icon": "chart",
            "timezone": defs.timezone_name,
            "type_prefix": defs.type_prefix,
            "priority_prefix": defs.priority_prefix,
            "type_labels": defs.type_labels,
            "priority_labels": defs.priority_labels,
            "status_labels": list(status_labels),
            "development_status_labels": defs.require_development_statuses(),
            "alert_type": defs.alert_type,
            "inquiry_type": defs.inquiry_type,
            "recurrence_label": defs.recurrence_label,
            "exclude_title_prefixes": list(defs.exclude_title_prefixes),
            "weekly_alert_log_prefix": defs.weekly_alert_log_prefix,
        },
        # 左メニューを GitLab 14 系の並びにする（boards.yml の gitlab_ui.classic_navigation）
        "classic_navigation": {"enabled": defs.classic_navigation},
    }


class NoAliasDumper(yaml.SafeDumper):
    """同じリストを複数箇所に出しても、YAML の別名（&id001 / *id001）を使わない
    （GitLab 側は安全のため別名を受け付けない設定で読み込む）"""

    def ignore_aliases(self, data):
        return True


def render(config):
    return HEADER + yaml.dump(config, Dumper=NoAliasDumper, allow_unicode=True, sort_keys=False, width=200)


def main():
    parser = argparse.ArgumentParser(description="gitlab-custom の ops_ext.yml を生成する")
    parser.add_argument("--output", help="出力先（省略時は標準出力）")
    args = parser.parse_args()

    text = render(build())
    if args.output:
        Path(args.output).write_text(text, encoding="utf-8")
        print(f"生成しました: {args.output}", file=sys.stderr)
    else:
        sys.stdout.write(text)


if __name__ == "__main__":
    main()
