"""定義から決まる値（opslib.OpsDefinitions）とテンプレートの合成のテスト（GitLab への接続なし）"""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
import apply  # noqa: E402
from opslib import OpsDefinitions  # noqa: E402


def defs_with(boards, labels=None, **extra):
    labels_cfg = {"exclusive_prefixes": [{"name": "種別", "prefix": "種別:"}, {"name": "優先度", "prefix": "優先度:"}],
                  "group_labels": [{"name": n} for n in (labels or [])]}
    return OpsDefinitions(labels_cfg, dict({"profiles": boards}, **extra))


class DefinitionsTest(unittest.TestCase):
    def test_状態ラベルは全ボードの列を定義の順に重複なく並べる(self):
        d = defs_with({"a": [{"name": "X", "lists": ["受付", "対応中"]}],
                       "b": [{"name": "Y", "lists": ["対応中", "完了"]}]})
        self.assertEqual(d.status_labels, ["受付", "対応中", "完了"])

    def test_開発ボードの列(self):
        d = defs_with({"a": [{"name": "開発・作業", "lists": ["開発受付", "完了"]}]})
        self.assertEqual(d.development_statuses, ["開発受付", "完了"])
        with self.assertRaises(SystemExit):
            defs_with({"a": [{"name": "別", "lists": ["x"]}]}).require_development_statuses()

    def test_種別と優先度のラベルは接頭辞で決まる(self):
        d = defs_with({}, labels=["種別:不具合", "優先度:高", "再発", "種別:機能追加"])
        self.assertEqual(d.type_labels, ["種別:不具合", "種別:機能追加"])
        self.assertEqual(d.priority_labels, ["優先度:高"])

    def test_集計の設定は_boards_yml_の_report_から読む(self):
        d = defs_with({}, report={"alert_type": "種別:障害", "recurrence_label": "再発生"})
        self.assertEqual(d.alert_type, "種別:障害")
        self.assertEqual(d.recurrence_label, "再発生")
        self.assertEqual(d.inquiry_type, "種別:問い合わせ", "書いていない項目は既定値")

    def test_対象外のイシュー(self):
        d = defs_with({}, check_exclude_title_prefixes=["週次アラートログ"])
        self.assertTrue(d.is_excluded({"title": "週次アラートログ 12/7〜"}))
        self.assertFalse(d.is_excluded({"title": "障害 週次アラートログ"}))
        self.assertFalse(defs_with({}).is_excluded({"title": "週次アラートログ"}))

    def test_実際の定義を読める(self):
        d = OpsDefinitions.load()
        self.assertIn("アラート受付", d.status_labels)
        self.assertIn("完了", d.require_development_statuses())


class TemplateFilesTest(unittest.TestCase):
    def test_共通のファイルと_profile_のファイルを合わせる(self):
        files = apply.Applier.template_files("service")
        self.assertIn(".gitlab/merge_request_templates/Default.md", files)
        self.assertIn(".gitlab/issue_templates/Inquiry.md", files)
        self.assertEqual(list(files), sorted(files, key=Path), "パスの順に並ぶ")

    def test_同じパスなら_profile_のファイルを使う(self):
        files = apply.Applier.template_files("common")
        self.assertEqual(files[".gitlab/issue_templates/Alert.md"].parent.parent.parent.name, "common")
        self.assertEqual(files[".gitlab/issue_templates/Chore.md"].parent.parent.parent.name, "_shared")

    def test_none_には共通のファイルだけ(self):
        # profile: none は apply.py 側で sync_files を呼ばないが、関数としては共通のファイルだけを返す
        files = apply.Applier.template_files("none")
        self.assertTrue(all(src.parent.parent.parent.name == "_shared" for src in files.values()))


if __name__ == "__main__":
    unittest.main()
