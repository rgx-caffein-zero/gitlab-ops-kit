"""ops-config のスクリプトのテスト（偽の GitLab API に対して実際にスクリプトを実行する）

  python3 -m unittest discover -s tests -v

GitLab への接続は不要。tests/fake_gitlab.py が 127.0.0.1 の空いているポートで API の代わりをする。
"""

import csv
import io
import os
import subprocess
import sys
import unittest
from pathlib import Path

import yaml

sys.path.insert(0, str(Path(__file__).resolve().parent))
from fake_gitlab import Server  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "scripts"
CUSTOM_CONFIG = ROOT.parent / "gitlab-custom" / "config" / "ops_ext.yml"


def run(url, script, *args, extra_env=None):
    env = {k: v for k, v in os.environ.items() if k not in ("PROJECTS_FILE", "GROUP_PATH")}
    env.update({"GITLAB_API_URL": url, "GITLAB_TOKEN": "test-token", "PYTHONIOENCODING": "utf-8"})
    env.update(extra_env or {})
    proc = subprocess.run(
        [sys.executable, str(SCRIPTS / script), "--env-file", "/nonexistent/ops.env", *args],
        capture_output=True, text=True, env=env, timeout=60, check=False)
    return proc.returncode, proc.stdout, proc.stderr


def load(name):
    with (ROOT / "config" / name).open(encoding="utf-8") as f:
        return yaml.safe_load(f)


def board_lists(gl, board):
    return [lst["label"]["name"] for lst in sorted(board["lists"], key=lambda x: x["position"])]


class ApplyFromEmptyTest(unittest.TestCase):
    """空の GitLab に定義を反映し、もう一度実行すると差分がなくなること"""

    def test_反映の流れ(self):
        labels_cfg, boards_cfg, projects_cfg = load("labels.yml"), load("boards.yml"), load("projects.yml")
        with Server() as (gl, url):
            code, out, err = run(url, "apply.py")
            self.assertEqual(code, 0, err)
            self.assertIn("モード: 確認のみ（変更しません）", out)
            self.assertIn("+ [作成] グループ maintenance", out)
            self.assertIn("反映予定:", out)
            self.assertEqual(gl.requests, [], "確認のみでは何も書き込まない")

            code, out, err = run(url, "apply.py", "--apply")
            self.assertEqual(code, 0, err)
            self.assertIn("反映しました:", out)
            self.assertIn("グループのボードがまだありません", out)

            group = gl.group_by_ref("maintenance")
            names = sorted(lb["name"] for lb in gl.labels.values() if lb.get("group_id") == group["id"])
            self.assertEqual(names, sorted(lb["name"] for lb in labels_cfg["group_labels"]))

            for p in projects_cfg["projects"]:
                project = gl.project_by_ref(f"maintenance/{p['path']}")
                self.assertIsNotNone(project, p["path"])
                if p["profile"] == "none":
                    self.assertIsNone(project["default_branch"], "ops-config は空で作る")
                    continue
                boards = {b["name"]: b for b in gl.boards.values() if b["owner"] == ("project", project["id"])}
                for d in boards_cfg["profiles"][p["profile"]]:
                    self.assertEqual(board_lists(gl, boards[d["name"]]), d["lists"], d["name"])
                    self.assertTrue(boards[d["name"]]["hide_backlog_list"])
                    self.assertTrue(boards[d["name"]]["hide_closed_list"])
                # テンプレートが配置されている（profile 固有のものと共通のもの）
                self.assertIn((project["id"], ".gitlab/issue_templates/Alert.md"), gl.files)
                self.assertIn((project["id"], ".gitlab/issue_templates/Chore.md"), gl.files)
                self.assertIn((project["id"], ".gitlab/merge_request_templates/Default.md"), gl.files)

            service_files = {path for (pid, path) in gl.files if pid == gl.project_by_ref("maintenance/ai-ocr")["id"]}
            self.assertIn(".gitlab/issue_templates/Inquiry.md", service_files)
            common_files = {path for (pid, path) in gl.files if pid == gl.project_by_ref("maintenance/ops-lab")["id"]}
            self.assertIn(".gitlab/issue_templates/Weekly-Alert-Log.md", common_files)
            self.assertNotIn(".gitlab/issue_templates/Inquiry.md", common_files)

            ai_ocr = gl.project_by_ref("maintenance/ai-ocr")
            ms = [m for m in gl.milestones.values() if m["project_id"] == ai_ocr["id"]]
            self.assertEqual([m["title"] for m in ms], ["Sprint 2026-12-A"])

            # 2 回目は差分なし
            gl.requests.clear()
            code, out, err = run(url, "apply.py", "--apply")
            self.assertEqual(code, 0, err)
            self.assertIn("差分はありません", out)
            self.assertEqual(gl.requests, [])

            # グループのボードを画面で開いた（自動作成された）後に反映すると、列と表示設定が入る
            gboard = gl.add_board("group", group["id"])
            code, out, err = run(url, "apply.py", "--apply")
            self.assertEqual(code, 0, err)
            self.assertEqual(board_lists(gl, gboard), boards_cfg["group_board"]["lists"])
            self.assertTrue(gboard["hide_backlog_list"] and gboard["hide_closed_list"])
            self.assertIn("グループ横断", out)

            code, out, _ = run(url, "apply.py")
            self.assertIn("差分はありません", out)


class ApplyExistingTest(unittest.TestCase):
    def setUp(self):
        self.server = Server()
        self.gl, self.url = self.server.__enter__()
        gl = self.gl
        self.group = gl.add_group("maintenance")
        self.project = gl.add_project(self.group, "ai-ocr")
        for path in ("avs", "ops-lab", "ops-config"):
            gl.add_project(self.group, path)

    def tearDown(self):
        self.server.__exit__(None, None, None)

    def test_旧名のラベルは名前変更する(self):
        old = self.gl.add_label("P1", "#ff0000", "古い説明", group=self.group)
        code, out, _ = run(self.url, "apply.py")
        self.assertIn("~ [更新] グループラベル P1 → 優先度:緊急（名前変更）", out)
        code, out, _ = run(self.url, "apply.py", "--apply")
        self.assertEqual(code, 0)
        self.assertEqual(self.gl.labels[old["id"]]["name"], "優先度:緊急")
        self.assertEqual(sum(1 for lb in self.gl.labels.values() if lb["name"] == "優先度:緊急"), 1)

    def test_列の並び替えと_prune(self):
        gl = self.gl
        run(self.url, "apply.py", "--apply")
        board = next(b for b in gl.boards.values()
                     if b["owner"] == ("project", self.project["id"]) and b["name"] == "アラート対応")
        extra = gl.add_label("ブロック中x", group=self.group)
        board["lists"].reverse()
        board["lists"].append({"id": gl.new_id(), "label": gl.label_ref(extra), "position": 0})
        for i, lst in enumerate(board["lists"]):
            lst["position"] = i

        code, out, _ = run(self.url, "apply.py", "--apply")
        self.assertIn("~ [更新] ボード「アラート対応」の列の並び順", out)
        self.assertIn("定義にない列 ブロック中x（--prune で削除）", out)
        self.assertEqual(board_lists(gl, board)[:4], ["アラート受付", "アラート対応中", "経過観察", "恒久対策待ち"])
        self.assertEqual(board_lists(gl, board)[-1], "ブロック中x")

        code, out, _ = run(self.url, "apply.py", "--apply", "--prune")
        self.assertIn("- [削除] ボード「アラート対応」の列 ブロック中x", out)
        self.assertEqual(board_lists(gl, board), ["アラート受付", "アラート対応中", "経過観察", "恒久対策待ち"])

    def test_テンプレートを直接編集しても定義の内容に戻す(self):
        run(self.url, "apply.py", "--apply")
        key = (self.project["id"], ".gitlab/issue_templates/Bug.md")
        self.gl.files[key] = "手で編集した"
        code, out, _ = run(self.url, "apply.py", "--apply")
        self.assertIn("~ [更新] ファイル .gitlab/issue_templates/Bug.md", out)
        expected = (ROOT / "templates" / "service" / ".gitlab" / "issue_templates" / "Bug.md").read_text(encoding="utf-8")
        self.assertEqual(self.gl.files[key], expected)

    def test_社用環境の雛形のままだと止まる(self):
        code, _, err = run(self.url, "apply.py", "--projects-file", "projects.company.yml")
        self.assertNotEqual(code, 0)
        self.assertIn("<...> のままの項目があります", err)

    def test_トークンが違えばエラー(self):
        env = {"GITLAB_TOKEN": "wrong"}
        code, _, err = run(self.url, "apply.py", extra_env=env)
        self.assertNotEqual(code, 0)
        self.assertIn("トークンを確認してください", err)


class CheckTest(unittest.TestCase):
    def test_付け忘れと重複を表示する(self):
        with Server() as (gl, url):
            group = gl.add_group("maintenance")
            p = gl.add_project(group, "ai-ocr")
            gl.add_issue(p, ["アラート対応中", "種別:アラート", "優先度:高"], "2026-12-01T00:00:00Z", title="正常")
            gl.add_issue(p, ["アラート受付", "種別:アラート"], "2026-12-01T00:00:00Z", title="受付は優先度なしで可")
            gl.add_issue(p, ["種別:不具合", "優先度:高"], "2026-12-01T00:00:00Z", title="状態なし")
            gl.add_issue(p, ["開発中", "レビュー中", "種別:不具合", "種別:機能追加", "優先度:高", "優先度:低"],
                         "2026-12-01T00:00:00Z", title="全部重複")
            gl.add_issue(p, ["開発中"], "2026-12-01T00:00:00Z", title="種別も優先度もなし")
            gl.add_issue(p, ["種別:アラート"], "2026-12-01T00:00:00Z", title="週次アラートログ 2026-12-07〜")
            gl.add_issue(p, [], "2026-12-01T00:00:00Z", "2026-12-02T00:00:00Z", title="クローズ済みは対象外")

            code, out, err = run(url, "check.py")
            self.assertEqual(code, 0, err)
            self.assertIn("開いているイシュー 6件を確認", out)
            self.assertIn("問題のあるイシュー: 3件", out)
            self.assertIn("状態ラベルなし（どのボードにも表示されない）", out)
            self.assertIn("状態ラベルが複数: 開発中、レビュー中", out)
            self.assertIn("種別が複数: 種別:不具合、種別:機能追加", out)
            self.assertIn("優先度が複数: 優先度:高、優先度:低", out)
            self.assertIn("種別なし", out)
            self.assertNotIn("受付は優先度なしで可", out)
            self.assertNotIn("週次アラートログ", out)

            code, _, _ = run(url, "check.py", "--fail")
            self.assertEqual(code, 1)


class ReportTest(unittest.TestCase):
    def seed(self, gl):
        group = gl.add_group("maintenance")
        ai = gl.add_project(group, "ai-ocr")
        avs = gl.add_project(group, "avs")
        lab = gl.add_project(group, "ops-lab")
        gl.add_issue(ai, ["種別:アラート", "優先度:高", "経過観察"], "2026-12-02T01:00:00Z", "2026-12-05T01:00:00Z")
        gl.add_issue(ai, ["種別:アラート", "優先度:中", "完了"], "2026-12-03T01:00:00Z", "2026-12-10T01:00:00Z")
        gl.add_issue(ai, ["種別:アラート", "優先度:緊急", "開発中", "再発"], "2026-12-08T01:00:00Z")
        inquiry = gl.add_issue(ai, ["種別:問い合わせ", "優先度:中", "開発対応待ち"], "2026-12-04T01:00:00Z")
        bug = gl.add_issue(ai, ["種別:不具合", "優先度:中", "レビュー中"], "2026-12-05T01:00:00Z")
        gl.links[(ai["id"], inquiry["iid"])] = [bug]
        gl.add_issue(avs, ["種別:機能追加", "優先度:低", "開発受付"], "2026-11-20T01:00:00Z")
        # 日本時間では 12/1
        gl.add_issue(avs, ["種別:保守作業", "優先度:低", "開発受付"], "2026-11-30T15:30:00Z")
        log = gl.add_issue(lab, ["種別:アラート"], "2026-12-07T00:00:00Z", title="週次アラートログ 2026-12-07〜")
        gl.notes[(lab["id"], log["iid"])] = [
            {"system": False, "created_at": "2026-12-08T01:00:00Z"},
            {"system": True, "created_at": "2026-12-08T02:00:00Z"},
            {"system": False, "created_at": "2027-01-01T01:00:00Z"},
        ]
        # 翌月の起票は含めない
        gl.add_issue(ai, ["種別:アラート"], "2027-01-02T00:00:00Z")

    def test_種別ごとの件数(self):
        with Server() as (gl, url):
            self.seed(gl)
            code, out, err = run(url, "report.py", "--month", "2026-12", "--format", "csv")
            self.assertEqual(code, 0, err)
            self.assertTrue(out.startswith("﻿"))
            rows = list(csv.reader(io.StringIO(out.lstrip("﻿"))))
            self.assertEqual(rows[0], ["2026年12月（maintenance グループ）"])
            # 最初の表（種別ごとの件数）だけを見る
            first = rows[3:rows.index([], 3)]
            by_name = {r[0]: r[1:] for r in first}
            self.assertEqual(by_name["種別:アラート"], ["3", "2", "1"])
            self.assertEqual(by_name["  うち開発で恒久対策"], ["2", "", ""])
            self.assertEqual(by_name["  うち再発"], ["1", "", ""])
            self.assertEqual(by_name["  うち開発イシューあり"], ["1", "", ""])
            self.assertEqual(by_name["種別:保守作業"], ["1", "0", "1"], "日本時間の 12/1 は 12 月")
            self.assertEqual(by_name["種別:機能追加"], ["0", "0", "1"], "11 月作成の未完了は期末未完了に入る")
            self.assertEqual(by_name["合計"], ["6", "2", "5"])
            self.assertIn(["ai-ocr", "5"], rows)
            idx = next(i for i, r in enumerate(rows) if r and r[0].startswith("個別起票しなかったアラート"))
            self.assertEqual(rows[idx + 2], ["1"])

    def test_テキストとマークダウン(self):
        with Server() as (gl, url):
            self.seed(gl)
            code, out, err = run(url, "report.py", "--month", "2026-12")
            self.assertEqual(code, 0, err)
            self.assertIn("■ 種別ごとの件数", out)
            code, out, err = run(url, "report.py", "--from", "2026-12-01", "--to", "2026-12-31", "--format", "markdown")
            self.assertEqual(code, 0, err)
            self.assertIn("## 2026-12-01 〜 2026-12-31（maintenance グループ）", out)
            self.assertIn("| うち再発 | 1 |  |  |", out)

    def test_from_だけはエラー(self):
        with Server() as (gl, url):
            self.seed(gl)
            code, _, err = run(url, "report.py", "--from", "2026-12-01")
            self.assertNotEqual(code, 0)
            self.assertIn("--from と --to は両方指定してください", err)


@unittest.skipUnless(CUSTOM_CONFIG.is_file(), "gitlab-custom が隣のフォルダにない（ops-config だけを置いた CI など）")
class GenOpsExtTest(unittest.TestCase):
    def test_gitlab_custom_の設定ファイルが生成結果と一致する(self):
        proc = subprocess.run([sys.executable, str(SCRIPTS / "gen_ops_ext.py")], capture_output=True, text=True,
                              check=True, env=dict(os.environ, PYTHONIOENCODING="utf-8"))
        self.assertEqual(proc.stdout, CUSTOM_CONFIG.read_text(encoding="utf-8"),
                         "ops-config の定義を変えたら gen_ops_ext.py で gitlab-custom/config/ops_ext.yml を生成し直す")


if __name__ == "__main__":
    unittest.main()
