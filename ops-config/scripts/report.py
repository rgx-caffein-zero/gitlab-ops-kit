#!/usr/bin/env python3
"""月次の集計レポート（何も変更しない）

  python3 scripts/report.py                     # 先月分
  python3 scripts/report.py --month 2026-12     # 指定した月
  python3 scripts/report.py --from 2026-10-01 --to 2026-12-31   # 任意の期間（両端を含む）
  python3 scripts/report.py --format markdown   # Wiki やイシューに貼る形式
  python3 scripts/report.py --format csv > report.csv   # Excel で開く形式

数え方（ボードではなく「種別:」ラベルで数えるので、イシューがボードを移っても件数は消えない）
  起票     : 期間中に作られたイシュー
  クローズ : 期間中にクローズされたイシュー
  期末未完了: 期間の終わりの時点で開いていたイシュー
  開発で恒久対策 : 種別:アラート のうち、状態ラベルが開発・作業ボードの列のもの（移した後・完了後も含む）
  開発イシューあり: 種別:問い合わせ のうち、開発・作業ボードのイシューと「関連イシュー」でリンクしているもの
  個別起票しなかったアラート: 週次アラートログのコメント数

種別・優先度の接頭辞、アラート・問い合わせの種別、再発のラベル、開発・作業ボードは config/ の定義から読む
（改造版 GitLab の集計画面と同じ設定。gen_ops_ext.py を参照）。
接続先・グループは apply.py と同じ（ops.env、PROJECTS_FILE、GROUP_PATH）。
"""

import argparse
import calendar
import csv
import io
import sys
import unicodedata
from collections import Counter, defaultdict
from datetime import date, datetime, timedelta

from opslib import ApiError, Connection, OpsDefinitions, add_connection_args

NO_TYPE = "（種別なし）"
MULTI_TYPE = "（種別が複数）"
NO_PRIORITY = "（優先度なし）"
UTF8_BOM = "﻿"


def parse_time(value):
    if not value:
        return None
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def period_from_args(args, tz):
    """集計期間 [start, end) をタイムゾーン付きで返す"""
    if args.date_from or args.date_to:
        if not (args.date_from and args.date_to):
            sys.exit("エラー: --from と --to は両方指定してください")
        d1 = date.fromisoformat(args.date_from)
        d2 = date.fromisoformat(args.date_to) + timedelta(days=1)
        label = f"{args.date_from} 〜 {args.date_to}"
    else:
        if args.month:
            year, month = map(int, args.month.split("-"))
        else:
            last_month = datetime.now(tz).date().replace(day=1) - timedelta(days=1)
            year, month = last_month.year, last_month.month
        d1 = date(year, month, 1)
        d2 = date(year, month, calendar.monthrange(year, month)[1]) + timedelta(days=1)
        label = f"{year}年{month}月"
    start = datetime(d1.year, d1.month, d1.day, tzinfo=tz)
    end = datetime(d2.year, d2.month, d2.day, tzinfo=tz)
    return start, end, label


class Tally:
    """期間 [start, end) の件数を数える"""

    def __init__(self, defs, start, end):
        self.defs = defs
        self.start, self.end = start, end
        self.dev_statuses = set(defs.require_development_statuses())
        self.rows = defaultdict(Counter)        # 種別 → {起票, クローズ, 期末未完了}
        self.alert_dev = 0
        self.alert_recur = 0
        self.inquiry_linked = 0
        self.dev_by_type = Counter()
        self.by_repo = Counter()
        self.by_priority = defaultdict(Counter)  # 種別 → 優先度 → 起票件数
        self.log_count = 0

    def in_period(self, t):
        return t is not None and self.start <= t < self.end

    def is_dev(self, issue):
        return any(label in self.dev_statuses for label in issue.get("labels") or [])

    def type_of(self, issue):
        types = [label for label in issue.get("labels") or [] if label.startswith(self.defs.type_prefix)]
        if len(types) == 1:
            return types[0]
        return NO_TYPE if not types else MULTI_TYPE

    @staticmethod
    def repo_of(issue):
        full = (issue.get("references") or {}).get("full", "")
        return full.split("#")[0].rsplit("/", 1)[-1] if "#" in full else str(issue.get("project_id"))

    def add_issue(self, issue, fetch_links):
        created = parse_time(issue.get("created_at"))
        closed = parse_time(issue.get("closed_at"))
        t = self.type_of(issue)
        labels = issue.get("labels") or []
        created_in = self.in_period(created)

        if created_in:
            self.rows[t]["起票"] += 1
            self.by_repo[self.repo_of(issue)] += 1
            prio = next((label for label in labels if label.startswith(self.defs.priority_prefix)), NO_PRIORITY)
            self.by_priority[t][prio] += 1
            if self.is_dev(issue):
                self.dev_by_type[t] += 1
        if self.in_period(closed):
            self.rows[t]["クローズ"] += 1
        if created and created < self.end and (closed is None or closed >= self.end):
            self.rows[t]["期末未完了"] += 1

        if not created_in:
            return
        if t == self.defs.alert_type:
            if self.is_dev(issue):
                self.alert_dev += 1
            if self.defs.recurrence_label in labels:
                self.alert_recur += 1
        if t == self.defs.inquiry_type and any(self.is_dev(linked) for linked in fetch_links(issue)):
            self.inquiry_linked += 1

    def add_log_notes(self, notes):
        self.log_count += sum(1 for n in notes if not n.get("system") and self.in_period(parse_time(n.get("created_at"))))

    def sections(self):
        """[(見出し, 列名, 行), ...]"""
        defs = self.defs
        type_order = defs.type_labels
        types = [t for t in type_order if t in self.rows] + sorted(t for t in self.rows if t not in type_order)
        keys = ("起票", "クローズ", "期末未完了")

        main_rows = []
        for t in types:
            main_rows.append([t, *(self.rows[t][k] for k in keys)])
            if t == defs.alert_type:
                main_rows.append(["  うち開発で恒久対策", self.alert_dev, "", ""])
                main_rows.append(["  うち再発", self.alert_recur, "", ""])
            if t == defs.inquiry_type:
                main_rows.append(["  うち開発イシューあり", self.inquiry_linked, "", ""])
        main_rows.append(["合計", *(sum(self.rows[t][k] for t in types) for k in keys)])

        dev_rows = [[t, self.dev_by_type[t]] for t in types if self.dev_by_type[t]]
        dev_rows.append(["合計", sum(self.dev_by_type.values())])
        prio_names = defs.priority_labels + [NO_PRIORITY]
        prio_rows = [[t] + [self.by_priority[t][p] for p in prio_names] for t in types if self.rows[t]["起票"]]
        repo_rows = [[r, c] for r, c in sorted(self.by_repo.items(), key=lambda x: -x[1])]

        return [
            ("種別ごとの件数", ["種別", *keys], main_rows),
            ("開発・作業ボードに入ったもの（期間中に起票、種別の内訳）", ["種別", "件数"], dev_rows),
            ("優先度の内訳（期間中に起票）", ["種別"] + prio_names, prio_rows),
            ("リポジトリ別（期間中に起票）", ["リポジトリ", "件数"], repo_rows),
            ("個別起票しなかったアラート（週次アラートログのコメント数）", ["件数"], [[self.log_count]]),
        ]


def main():
    parser = argparse.ArgumentParser(description="月次の集計レポート（何も変更しない）")
    parser.add_argument("--month", help="集計する月（例: 2026-12）。省略時は先月")
    parser.add_argument("--from", dest="date_from", help="期間の開始日（例: 2026-10-01）")
    parser.add_argument("--to", dest="date_to", help="期間の終了日（例: 2026-12-31。この日を含む）")
    parser.add_argument("--format", choices=["text", "markdown", "csv"], default="text")
    add_connection_args(parser)
    args = parser.parse_args()

    conn = Connection(args)
    defs = OpsDefinitions.load()
    start, end, period_label = period_from_args(args, defs.timezone())
    tally = Tally(defs, start, end)
    api = conn.api

    group = conn.find_group()
    try:
        issues = api.get_all(f"/groups/{group['id']}/issues",
                             {"state": "all", "scope": "all", "created_before": end.isoformat()})
        log_prefix = defs.weekly_alert_log_prefix
        for issue in issues:
            if not defs.is_excluded(issue):
                tally.add_issue(issue, lambda i: api.get_all(api.issue_path(i, "/links")))
        # 週次アラートログ（コメント数 = 個別起票しなかったアラート数）は別に数える
        for issue in issues:
            if issue["title"].startswith(log_prefix):
                tally.add_log_notes(api.get_all(api.issue_path(issue, "/notes")))
    except ApiError as e:
        sys.exit(f"エラー: API の呼び出しに失敗しました: {e}")

    output(f"{period_label}（{conn.group_path} グループ）", tally.sections(), args.format)


# ---------------------------------------------------------------- 出力

def output(title, sections, fmt):
    {"csv": output_csv, "markdown": output_markdown}.get(fmt, output_text)(title, sections)


def output_csv(title, sections):
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow([title])
    for name, header, rows in sections:
        w.writerow([])
        w.writerow([name])
        w.writerow(header)
        w.writerows(rows)
    # Excel で文字化けしないよう BOM を付ける
    sys.stdout.write(UTF8_BOM + buf.getvalue())


def output_markdown(title, sections):
    print(f"## {title}")
    for name, header, rows in sections:
        print(f"\n### {name}\n")
        print("| " + " | ".join(header) + " |")
        print("| " + " | ".join(["---"] + ["---:"] * (len(header) - 1)) + " |")
        for r in rows:
            print("| " + " | ".join(str(c).replace("  うち", "うち") for c in r) + " |")


def output_text(title, sections):
    print(title)
    for name, header, rows in sections:
        print(f"\n■ {name}")
        table = [header] + [[str(c) for c in r] for r in rows]
        widths = [max(display_width(row[i]) for row in table) for i in range(len(header))]
        for row in table:
            cells = [pad(row[0], widths[0])] + [pad(c, w, right=True) for c, w in zip(row[1:], widths[1:], strict=True)]
            print("  " + "  ".join(cells))


def display_width(s):
    """全角文字を 2 として数える（表の桁揃え用）"""
    return sum(2 if unicodedata.east_asian_width(ch) in "WFA" else 1 for ch in s)


def pad(s, width, right=False):
    space = " " * (width - display_width(s))
    return space + s if right else s + space


if __name__ == "__main__":
    try:
        main()
    except BrokenPipeError:   # | head などで出力を途中で閉じた場合
        sys.exit(0)
