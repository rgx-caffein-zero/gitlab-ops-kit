"""ops-config のスクリプト（apply.py・check.py・report.py・gen_ops_ext.py）が共通で使う処理

  - 接続情報の読み込み（ops.env と環境変数）と、GitLab REST API の呼び出し
  - 定義ファイル（config/*.yml）の読み込み
  - 定義から決まる値（状態ラベル、開発・作業ボードの列、種別・優先度の接頭辞、集計の設定）

定義から決まる値は OpsDefinitions にまとめている。check.py・report.py・gen_ops_ext.py（改造版 GitLab の集計画面）が
同じ数え方をするように、値の出どころはここだけにする。
"""

import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import timedelta, timezone
from pathlib import Path
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

try:
    import yaml
except ImportError as e:
    # PyYAML を入れたのに読み込めないときは、たいてい「入れた先の Python」と「実行している Python」が違う
    # （conda・pyenv・venv の python3 が PATH の先頭にある、など）。どの Python で動いているかを示す
    sys.exit(
        "PyYAML を読み込めません。\n"
        f"  実行している Python: {sys.executable}（{sys.version.split()[0]}）\n"
        f"  読み込みのエラー    : {e}\n"
        "PyYAML は、上の「実行している Python」に入れる必要があります。次のどれかで直してください。\n"
        f"  1. その Python に入れる     : {sys.executable} -m pip install pyyaml\n"
        "  2. Ubuntu 標準の Python で動かす: sudo apt-get install -y python3-yaml のあと /usr/bin/python3 scripts/<スクリプト名>.py\n"
        "  3. 専用の venv を作る        : README の「PyYAML を読み込めないと表示される」を参照"
    )

ROOT = Path(__file__).resolve().parent.parent
CONFIG_DIR = ROOT / "config"
DEFAULT_PROJECTS_FILE = "projects.yml"


# ---------------------------------------------------------------- 定義ファイル

def load_yaml(name):
    """config/ 配下の YAML を読む（なければエラーで終了）"""
    path = CONFIG_DIR / name
    if not path.is_file():
        sys.exit(f"エラー: 定義ファイル {path} がありません")
    with path.open(encoding="utf-8") as f:
        return yaml.safe_load(f) or {}


class OpsDefinitions:
    """config/labels.yml と config/boards.yml から決まる値"""

    def __init__(self, labels_cfg, boards_cfg):
        self.labels_cfg = labels_cfg
        self.boards_cfg = boards_cfg
        self.profiles = boards_cfg.get("profiles") or {}
        self.group_labels = labels_cfg.get("group_labels") or []
        self.exclusive_prefixes = labels_cfg.get("exclusive_prefixes") or []
        self.report = boards_cfg.get("report") or {}

        prefixes = {g["name"]: g["prefix"] for g in self.exclusive_prefixes}
        self.type_prefix = prefixes.get("種別", "種別:")
        self.priority_prefix = prefixes.get("優先度", "優先度:")

        self.development_board = self.report.get("development_board", "開発・作業")
        self.timezone_name = self.report.get("timezone", "Asia/Tokyo")
        self.alert_type = self.report.get("alert_type", "種別:アラート")
        self.inquiry_type = self.report.get("inquiry_type", "種別:問い合わせ")
        self.recurrence_label = self.report.get("recurrence_label", "再発")
        self.weekly_alert_log_prefix = self.report.get("weekly_alert_log_prefix", "週次アラートログ")
        self.exclude_title_prefixes = list(boards_cfg.get("check_exclude_title_prefixes") or [])
        self.classic_navigation = bool((boards_cfg.get("gitlab_ui") or {}).get("classic_navigation", True))

    @classmethod
    def load(cls):
        return cls(load_yaml("labels.yml"), load_yaml("boards.yml"))

    def boards(self):
        """全 profile のボード定義を順に返す"""
        for boards in self.profiles.values():
            yield from boards

    @property
    def status_labels(self):
        """状態ラベル = いずれかのボードの列に使っているラベル（定義の順、重複なし）。グループのボードは優先度なので含めない"""
        return unique(name for board in self.boards() for name in board.get("lists") or [])

    @property
    def development_statuses(self):
        """開発・作業ボード（report.development_board）の列のラベル"""
        return unique(name for board in self.boards() if board["name"] == self.development_board
                      for name in board.get("lists") or [])

    def require_development_statuses(self):
        statuses = self.development_statuses
        if not statuses:
            sys.exit(f"エラー: config/boards.yml にボード「{self.development_board}」が見つかりません")
        return statuses

    @property
    def label_names(self):
        return [label["name"] for label in self.group_labels]

    @property
    def type_labels(self):
        return [n for n in self.label_names if n.startswith(self.type_prefix)]

    @property
    def priority_labels(self):
        return [n for n in self.label_names if n.startswith(self.priority_prefix)]

    def is_excluded(self, issue):
        """check.py・report.py の対象外にするイシュー（タイトルの先頭で判定）"""
        prefixes = tuple(self.exclude_title_prefixes)
        return bool(prefixes) and issue["title"].startswith(prefixes)

    def timezone(self):
        """集計の月の区切りに使うタイムゾーン"""
        try:
            return ZoneInfo(self.timezone_name)
        except ZoneInfoNotFoundError:
            # タイムゾーン情報が入っていない環境（軽量な Docker イメージなど）向け
            if self.timezone_name != "Asia/Tokyo":
                sys.exit(f"エラー: タイムゾーン {self.timezone_name} が見つかりません（tzdata を入れてください）")
            return timezone(timedelta(hours=9), "JST")


def unique(items):
    out = []
    for item in items:
        if item not in out:
            out.append(item)
    return out


# ---------------------------------------------------------------- 接続情報

def enc(value):
    """API のパスに埋め込む値を URL エンコードする（group/project のパスなど）"""
    return urllib.parse.quote(str(value), safe="")


def load_env_file(path):
    """KEY=VALUE 形式のファイルを読み、未設定の環境変数だけ埋める"""
    path = Path(path).expanduser()
    if not path.is_file():
        return
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        os.environ.setdefault(key.strip(), value.strip().strip('"').strip("'"))


def add_connection_args(parser):
    """--env-file と --projects-file（apply.py・check.py・report.py 共通）"""
    parser.add_argument("--env-file", default=str(ROOT / "ops.env"),
                        help="接続情報のファイル（既定: リポジトリ直下の ops.env）")
    parser.add_argument("--projects-file", default=None,
                        help="config/ 配下のリポジトリ定義（既定: 環境変数 PROJECTS_FILE または projects.yml）")


class Connection:
    """接続先・トークン・対象グループ（ops.env、PROJECTS_FILE、GROUP_PATH から決める）"""

    def __init__(self, args: argparse.Namespace):
        sys.stdout.reconfigure(line_buffering=True)   # エラー表示と順序がずれないようにする
        load_env_file(args.env_file)
        self.base_url = os.environ.get("GITLAB_API_URL")
        token = os.environ.get("GITLAB_TOKEN")
        if not self.base_url or not token:
            sys.exit("エラー: GITLAB_API_URL と GITLAB_TOKEN を設定してください（ops.env.example を参照）")
        self.projects_file = args.projects_file or os.environ.get("PROJECTS_FILE") or DEFAULT_PROJECTS_FILE
        self.projects_cfg = load_yaml(self.projects_file)
        self.group_path = os.environ.get("GROUP_PATH") or self.projects_cfg["group"]["path"]
        self.api = Api(self.base_url, token)

    def find_group(self):
        """対象グループ（なければエラーで終了）"""
        try:
            group = self.api.get_or_none(f"/groups/{enc(self.group_path)}")
        except ApiError as e:
            sys.exit(f"エラー: API の呼び出しに失敗しました: {e}")
        if not group:
            sys.exit(f"エラー: グループ {self.group_path} が見つかりません")
        return group


# ---------------------------------------------------------------- API

class ApiError(Exception):
    def __init__(self, status, method, path, body):
        super().__init__(f"{method} {path} -> HTTP {status}: {body}")
        self.status = status


class Api:
    PER_PAGE = 100

    def __init__(self, base_url, token):
        self.base = base_url.rstrip("/")
        self.token = token

    def request(self, method, path, params=None, data=None, raw=False):
        """(内容, レスポンスヘッダー) を返す。raw なら内容を文字列で返す"""
        url = self.base + path
        if params:
            url += "?" + urllib.parse.urlencode(params, doseq=True)
        headers = {"PRIVATE-TOKEN": self.token}
        body = None
        if data is not None:
            body = json.dumps(data).encode("utf-8")
            headers["Content-Type"] = "application/json"
        req = urllib.request.Request(url, data=body, method=method, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=60) as res:
                content = res.read()
                res_headers = res.headers
        except urllib.error.HTTPError as e:
            detail = e.read().decode("utf-8", "replace")[:300]
            raise ApiError(e.code, method, path, detail) from None
        except urllib.error.URLError as e:
            sys.exit(f"エラー: GitLab に接続できません（{self.base}）: {e.reason}")
        if raw:
            return content.decode("utf-8"), res_headers
        return (json.loads(content) if content else None), res_headers

    def get(self, path, params=None):
        return self.request("GET", path, params)[0]

    def get_or_none(self, path, params=None):
        try:
            return self.get(path, params)
        except ApiError as e:
            if e.status == 404:
                return None
            raise

    def get_raw_or_none(self, path, params=None):
        """ファイルの中身などを文字列で取る（404 なら None）"""
        try:
            return self.request("GET", path, params, raw=True)[0]
        except ApiError as e:
            if e.status == 404:
                return None
            raise

    def get_all(self, path, params=None):
        """ページをたどってすべて取る"""
        params = dict(params or {}, per_page=self.PER_PAGE)
        page = 1
        items = []
        while True:
            params["page"] = page
            data, headers = self.request("GET", path, params)
            items.extend(data or [])
            next_page = headers.get("X-Next-Page")
            if not next_page:
                return items
            page = int(next_page)

    def issue_path(self, issue, suffix=""):
        """イシュー（REST API の形）の個別 API のパス"""
        return f"/projects/{issue['project_id']}/issues/{issue['iid']}{suffix}"
