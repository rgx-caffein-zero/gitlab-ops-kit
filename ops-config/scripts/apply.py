#!/usr/bin/env python3
"""ops-config 適用スクリプト

config/ 配下の定義と templates/ 配下のファイルを、GitLab API で反映する。

  python3 scripts/apply.py            # 変更内容を表示するだけ（何も変更しない）
  python3 scripts/apply.py --apply    # 実際に反映する
  python3 scripts/apply.py --apply --prune   # 定義にないボードの列も削除する

接続先は環境変数、またはこのリポジトリ直下の ops.env で指定する。
  GITLAB_API_URL  例: http://localhost:8929/api/v4
  GITLAB_TOKEN    個人アクセストークン（スコープ: api）
  PROJECTS_FILE   （任意）config/ 配下のどの定義を使うか。既定: projects.yml
  GROUP_PATH      （任意）定義ファイルのグループパスを上書きする

何度実行しても同じ結果になる（既にあるものは作らない、差分があるものだけ更新する）。
ラベルは定義から外しても削除しない（イシューからラベルが外れてしまうため）。
"""

import argparse
import sys
import urllib.parse
from pathlib import Path

from opslib import ROOT, ApiError, Connection, OpsDefinitions, add_connection_args, enc

TEMPLATES_DIR = ROOT / "templates"
SHARED_TEMPLATES = "_shared"   # すべての profile に配るファイル。同じパスのファイルが profile 側にあれば、そちらを使う
TEMPLATE_COMMIT_MESSAGE = "ops-config: イシュー・MR テンプレートを反映"


# ---------------------------------------------------------------- 適用処理

class Applier:
    def __init__(self, api, apply, prune):
        self.api = api
        self.apply = apply
        self.prune = prune
        self.counts = {"作成": 0, "更新": 0, "削除": 0}
        self.warnings = []
        self.bookmarks = []
        self.renames = {}   # 名前変更したラベル（旧名 → 新名）。確認のみのときの表示に使う

    # --- 出力と書き込み

    def change(self, kind, message):
        self.counts[kind] += 1
        mark = {"作成": "+", "更新": "~", "削除": "-"}[kind]
        print(f"  {mark} [{kind}] {message}")

    def warn(self, message):
        self.warnings.append(message)
        print(f"  ! [警告] {message}")

    def write(self, method, path, data=None):
        """--apply のときだけ書き込む。表示のみのときは None を返す"""
        if not self.apply:
            return None
        return self.api.request(method, path, data=data)[0]

    # --- グループ

    def ensure_group(self, cfg, group_path):
        print(f"\n■ グループ: {group_path}")
        group = self.api.get_or_none(f"/groups/{enc(group_path)}")
        if group:
            print("  = 既存")
            return group

        data = {
            "name": cfg.get("name") or group_path.rsplit("/", 1)[-1],
            "path": group_path.rsplit("/", 1)[-1],
            "visibility": cfg.get("visibility", "private"),
            "description": cfg.get("description", ""),
        }
        if "/" in group_path:
            parent_path = group_path.rsplit("/", 1)[0]
            parent = self.api.get_or_none(f"/groups/{enc(parent_path)}")
            if not parent:
                sys.exit(f"エラー: 親グループ {parent_path} がありません。先に作成してください。")
            data["parent_id"] = parent["id"]
            data["name"] = data["path"]

        self.change("作成", f"グループ {group_path}")
        return self.write("POST", "/groups", data)

    # --- リポジトリ（プロジェクト）

    def ensure_project(self, group, group_path, cfg):
        """(project, skip) を返す。skip が True ならこのリポジトリの設定は行わない"""
        full_path = f"{group_path}/{cfg['path']}"
        project = self.api.get_or_none(f"/projects/{enc(full_path)}") if group else None
        if project:
            print("  = 既存")
            return project, False

        if not cfg.get("create_if_missing", False):
            self.warn(f"リポジトリ {full_path} が見つかりません（create_if_missing: false のため作成せず、設定も飛ばします）")
            return None, True

        self.change("作成", f"リポジトリ {full_path}")
        if not self.apply:
            return None, False
        project = self.write("POST", "/projects", {
            "name": cfg.get("name", cfg["path"]),
            "path": cfg["path"],
            "namespace_id": group["id"],
            "visibility": cfg.get("visibility", "private"),
            "description": cfg.get("description", ""),
            "initialize_with_readme": bool(cfg.get("init_readme", True)),
        })
        return project, False

    # --- ラベル

    def sync_labels(self, base_path, existing, desired, where):
        by_name = {label["name"]: label for label in existing}
        for d in desired:
            name = d["name"]
            color = d["color"].lower()
            description = d.get("description", "")
            current = by_name.get(name)
            old = next((o for o in d.get("renamed_from") or [] if o in by_name), None)
            if not current and old:
                # 旧名のラベルを名前変更する（イシューに付いたラベルはそのまま引き継がれる）
                self.change("更新", f"{where}ラベル {old} → {name}（名前変更）")
                self.write("PUT", f"{base_path}/{by_name[old]['id']}",
                           {"new_name": name, "color": color, "description": description})
                by_name[name] = by_name.pop(old)
                self.renames[old] = name
                continue
            if current and old:
                print(f"  ・{where}ラベル {name} と旧名 {old} が両方あります（旧名のラベルは画面で整理してください）")
            if not current:
                self.change("作成", f"{where}ラベル {name}")
                self.write("POST", base_path, {"name": name, "color": color, "description": description})
            elif current["color"].lower() != color or (current.get("description") or "") != description:
                self.change("更新", f"{where}ラベル {name}（色・説明）")
                self.write("PUT", f"{base_path}/{current['id']}", {"color": color, "description": description})

        desired_names = {d["name"] for d in desired}
        extra = sorted(name for name in by_name if name not in desired_names)
        if extra:
            print(f"  ・定義にない{where}ラベル（削除はしません）: {', '.join(extra)}")

    def sync_group_labels(self, group, desired):
        print("\n■ グループのラベル")
        existing = []
        if group:
            existing = self.api.get_all(f"/groups/{group['id']}/labels",
                                        {"include_ancestor_groups": "false", "only_group_labels": "true"})
        base = f"/groups/{group['id']}/labels" if group else "/groups/(新規)/labels"
        self.sync_labels(base, existing, desired, "グループ")

    def sync_project_labels(self, project, desired):
        if not desired:
            return
        existing = []
        if project:
            existing = self.api.get_all(f"/projects/{project['id']}/labels",
                                        {"include_ancestor_groups": "false"})
        base = f"/projects/{project['id']}/labels" if project else "/projects/(新規)/labels"
        self.sync_labels(base, existing, desired, "リポジトリ固有の")

    def label_ids(self, project=None, group=None):
        """ボードの列に使えるラベル名 → ID（リポジトリなら上位グループのラベルも含む）"""
        if project:
            labels = self.api.get_all(f"/projects/{project['id']}/labels", {"include_ancestor_groups": "true"})
        elif group:
            labels = self.api.get_all(f"/groups/{group['id']}/labels", {"include_ancestor_groups": "true"})
        else:
            return {}
        return {label["name"]: label["id"] for label in labels}

    # --- マイルストーン

    def sync_milestones(self, project, desired):
        if not desired:
            return
        existing = {}
        if project:
            for m in self.api.get_all(f"/projects/{project['id']}/milestones", {"include_ancestors": "false"}):
                existing[m["title"]] = m
        for d in desired:
            want = {
                "title": d["title"],
                "start_date": str(d["start_date"]) if d.get("start_date") else None,
                "due_date": str(d["due_date"]) if d.get("due_date") else None,
                "description": d.get("description", ""),
            }
            current = existing.get(d["title"])
            if not current:
                self.change("作成", f"マイルストーン {d['title']}")
                if project:
                    self.write("POST", f"/projects/{project['id']}/milestones",
                               {k: v for k, v in want.items() if v is not None})
            elif (current.get("start_date") != want["start_date"]
                  or current.get("due_date") != want["due_date"]
                  or (current.get("description") or "") != want["description"]):
                self.change("更新", f"マイルストーン {d['title']}（日付・説明）")
                self.write("PUT", f"/projects/{project['id']}/milestones/{current['id']}",
                           {k: v for k, v in want.items() if k != "title" and v is not None})

    # --- ボード

    def sync_board_options(self, owner_path, board, cfg, where):
        """オープン・クローズ列の表示設定（ボード単位。見る人全員に反映される）"""
        want = {}
        if "hide_open" in cfg:
            want["hide_backlog_list"] = bool(cfg["hide_open"])
        if "hide_closed" in cfg:
            want["hide_closed_list"] = bool(cfg["hide_closed"])
        if not want:
            return
        current = {k: bool(board.get(k)) for k in want} if board else {}
        if board and current == want:
            return
        desc = "、".join(
            f"{'オープン' if k == 'hide_backlog_list' else 'クローズ'}列を{'非表示' if v else '表示'}"
            for k, v in want.items())
        self.change("更新", f"{where}の設定（{desc}）")
        if board and self.apply:
            self.write("PUT", f"{owner_path}/boards/{board['id']}", want)

    def sync_board_lists(self, owner_path, board, desired, label_ids, where):
        """ボードの列を定義どおりに揃える（足りない列の追加、並び順、--prune なら余分な列の削除）"""
        board_id = board["id"] if board else None
        current = [lst for lst in ((board.get("lists") if board else None) or []) if lst.get("label")]
        if not self.apply:
            # 確認のみのときは、名前変更予定のラベルを新しい名前で扱う（実際の反映時は GitLab 側で名前が変わる）
            for lst in current:
                lst["label"]["name"] = self.renames.get(lst["label"]["name"], lst["label"]["name"])
        current_names = [lst["label"]["name"] for lst in current]

        for name in desired:
            if name in current_names:
                continue
            if label_ids and name not in label_ids and self.apply:
                self.warn(f"{where}: ラベル {name} が見つからないため列を作れません")
                continue
            self.change("作成", f"{where}の列 {name}")
            if board_id and name in label_ids:
                self.write("POST", f"{owner_path}/boards/{board_id}/lists", {"label_id": label_ids[name]})

        for lst in [lst for lst in current if lst["label"]["name"] not in desired]:
            if self.prune:
                self.change("削除", f"{where}の列 {lst['label']['name']}")
                self.write("DELETE", f"{owner_path}/boards/{board_id}/lists/{lst['id']}")
            else:
                print(f"  ・{where}に定義にない列 {lst['label']['name']}（--prune で削除）")

        if not board_id:
            return

        # 並び順を揃える（反映後の状態を取り直してから、左から順に位置を指定する）
        lists = self.api.get_all(f"{owner_path}/boards/{board_id}/lists") if self.apply else current
        label_lists = sorted((lst for lst in lists if lst.get("label")), key=lambda x: x["position"])
        order_now = [lst["label"]["name"] for lst in label_lists]
        order_want = [n for n in desired if n in order_now] + [n for n in order_now if n not in desired]
        if order_now == order_want:
            return
        self.change("更新", f"{where}の列の並び順")
        if not self.apply:
            return
        by_name = {lst["label"]["name"]: lst for lst in label_lists}
        for position, name in enumerate(order_want):
            self.write("PUT", f"{owner_path}/boards/{board_id}/lists/{by_name[name]['id']}",
                       {"position": position})

    @staticmethod
    def board_url(base_url, board_id, flt):
        params = []
        for name in (flt or {}).get("labels") or []:
            params.append(("label_name[]", name))
        for name in (flt or {}).get("not_labels") or []:
            params.append(("not[label_name][]", name))
        url = f"{base_url}/-/boards/{board_id}"
        return url + ("?" + urllib.parse.urlencode(params) if params else "")

    def sync_project_boards(self, project, project_path, desired):
        boards = self.api.get_all(f"/projects/{project['id']}/boards") if project else []
        ids = self.label_ids(project=project) if project else {}
        owner = f"/projects/{project['id']}" if project else ""
        for d in desired:
            where = f"ボード「{d['name']}」"
            board = next((b for b in boards if b["name"] == d["name"]), None)
            if not board:
                self.change("作成", where)
                if project and self.apply:
                    board = self.write("POST", f"/projects/{project['id']}/boards", {"name": d["name"]})
                    board.setdefault("lists", [])
            self.sync_board_options(owner, board, d, where)
            self.sync_board_lists(owner, board, d.get("lists", []), ids, where)
            if board and project:
                self.bookmarks.append((f"{project_path} / {d['name']}",
                                       self.board_url(project["web_url"], board["id"], d.get("filter"))))

    def sync_group_board(self, group, desired):
        if not desired:
            return
        print("\n■ グループのボード")
        if not group:
            print("  ・グループ作成後に、グループのイシューボード画面を一度開いてから再実行してください")
            return
        try:
            boards = self.api.get_all(f"/groups/{group['id']}/boards")
        except ApiError as e:
            self.warn(f"グループのボードを取得できませんでした: {e}")
            return
        if not boards:
            self.warn("グループのボードがまだありません。グループの「計画 > イシューボード」を画面で一度開くと"
                      "自動作成されるので、その後に再実行してください")
            return
        board = boards[0]
        where = f"グループのボード「{board['name']}」"
        owner = f"/groups/{group['id']}"
        # Free 版では API から変えられない設定があるので、失敗しても警告だけにして続ける
        try:
            self.sync_board_options(owner, board, desired, where)
        except ApiError as e:
            self.warn(f"{where}を更新できませんでした（画面から設定してください）: {e}")
        try:
            self.sync_board_lists(owner, board, desired.get("lists", []), self.label_ids(group=group), where)
        except ApiError as e:
            self.warn(f"{where}を更新できませんでした（画面から設定してください）: {e}")
        self.bookmarks.append(("グループ横断", self.board_url(group["web_url"], board["id"], desired.get("filter"))))

    # --- テンプレートなどのファイル

    @staticmethod
    def template_files(profile):
        """リポジトリに置くファイル {リポジトリ内のパス: 元のファイル}（templates/_shared と templates/<profile> を合わせる）"""
        files = {}
        for src_root in (TEMPLATES_DIR / SHARED_TEMPLATES, TEMPLATES_DIR / profile):
            if src_root.is_dir():
                files.update({f.relative_to(src_root).as_posix(): f for f in src_root.rglob("*") if f.is_file()})
        return dict(sorted(files.items(), key=lambda kv: Path(kv[0])))

    def sync_files(self, project, project_path, profile):
        files = self.template_files(profile)
        if not files:
            return

        if not project:
            for rel in files:
                self.change("作成", f"ファイル {rel}")
            return

        branch = project.get("default_branch")
        if not branch:
            self.warn(f"{project_path}: リポジトリが空のため、テンプレートを配置できません"
                      "（先に何かを push してから再実行してください）")
            return

        actions = []
        for rel, src in files.items():
            content = src.read_text(encoding="utf-8")
            current = self.api.get_raw_or_none(f"/projects/{project['id']}/repository/files/{enc(rel)}/raw",
                                               {"ref": branch})
            if current is None:
                self.change("作成", f"ファイル {rel}")
                actions.append({"action": "create", "file_path": rel, "content": content})
            elif current != content:
                self.change("更新", f"ファイル {rel}")
                actions.append({"action": "update", "file_path": rel, "content": content})

        if actions:
            self.write("POST", f"/projects/{project['id']}/repository/commits", {
                "branch": branch,
                "commit_message": TEMPLATE_COMMIT_MESSAGE,
                "actions": actions,
            })


# ---------------------------------------------------------------- main

def check_definitions(conn, defs):
    """反映を始める前に、定義の書き間違いを見つけて止める"""
    projects = conn.projects_cfg.get("projects") or []
    placeholders = [conn.group_path] + [p["path"] for p in projects]
    if any("<" in str(v) for v in placeholders):
        sys.exit(f"エラー: config/{conn.projects_file} に <...> のままの項目があります。実際のパスに書き換えてください。")
    for p in projects:
        profile = p.get("profile", "none")
        if profile != "none" and profile not in defs.profiles:
            sys.exit(f"エラー: {p['path']} の profile「{profile}」が config/boards.yml にありません")


def print_summary(a, applied):
    print("\n" + "-" * 60)
    total = sum(a.counts.values())
    summary = "、".join(f"{k} {v}件" for k, v in a.counts.items())
    if total == 0:
        print("差分はありません。定義どおりの状態です。")
    elif applied:
        print(f"反映しました: {summary}")
    else:
        print(f"反映予定: {summary}")
        print("反映するには --apply を付けて実行してください。")
    if a.warnings:
        print(f"警告 {len(a.warnings)}件（上の [警告] を確認してください）")

    if a.bookmarks:
        print("\nボード（Free 版は絞り込みを保存できないため、この URL をブックマークして使う）:")
        for name, url in a.bookmarks:
            print(f"  {name}\n    {url}")


def main():
    parser = argparse.ArgumentParser(description="ops-config の定義を GitLab に反映する")
    parser.add_argument("--apply", action="store_true",
                        help="実際に反映する（指定しない場合は変更内容を表示するだけ）")
    parser.add_argument("--prune", action="store_true",
                        help="定義にないボードの列を削除する（ラベルは削除しない）")
    add_connection_args(parser)
    args = parser.parse_args()

    conn = Connection(args)
    defs = OpsDefinitions.load()
    check_definitions(conn, defs)

    try:
        me = conn.api.get("/user")
    except ApiError as e:
        sys.exit(f"エラー: トークンを確認してください（{e}）")

    print(f"接続先: {conn.base_url}")
    print(f"ユーザー: {me.get('username')}")
    print(f"定義: config/{conn.projects_file}")
    print(f"モード: {'反映' if args.apply else '確認のみ（変更しません）'}")

    group_path = conn.group_path
    project_labels = defs.labels_cfg.get("project_labels") or {}
    a = Applier(conn.api, args.apply, args.prune)
    try:
        group = a.ensure_group(conn.projects_cfg["group"], group_path)
        a.sync_group_labels(group, defs.group_labels)

        for p in conn.projects_cfg.get("projects") or []:
            path = p["path"]
            profile = p.get("profile", "none")
            print(f"\n■ リポジトリ: {group_path}/{path}（{profile}）")
            project, skip = a.ensure_project(group, group_path, p)
            if skip:
                continue
            a.sync_project_labels(project, project_labels.get(path) or [])
            a.sync_milestones(project, p.get("milestones") or [])
            if profile != "none":
                a.sync_project_boards(project, path, defs.profiles[profile])
                a.sync_files(project, path, profile)

        a.sync_group_board(group, defs.boards_cfg.get("group_board") or {})
    except ApiError as e:
        print(f"\nエラー: API の呼び出しに失敗しました\n  {e}")
        sys.exit(1)

    print_summary(a, args.apply)


if __name__ == "__main__":
    main()
