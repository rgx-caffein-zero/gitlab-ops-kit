"""テスト用の偽の GitLab API（apply.py・check.py・report.py が使う範囲だけ）

メモリ上にグループ・リポジトリ・ラベル・ボード・ファイル・イシューを持ち、
http://127.0.0.1:<port>/api/v4 で REST API のように応答する。受けた書き込み要求は requests に残す。
"""

import json
import threading
import urllib.parse
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PER_PAGE_DEFAULT = 20


def parse_time(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


class FakeGitLab:
    def __init__(self):
        self.next_id = 1000
        self.groups = {}        # id → {id, name, path, full_path, web_url}
        self.projects = {}      # id → {id, path, path_with_namespace, namespace_id, default_branch, web_url}
        self.labels = {}        # id → {id, name, color, description, group_id | project_id}
        self.milestones = {}    # id → {...}
        self.boards = {}        # id → {id, name, owner: ("group"|"project", id), lists: [...], hide_*}
        self.files = {}         # (project_id, path) → content
        self.issues = []        # GitLab の issue の形（project_id, iid, labels, ...）
        self.links = {}         # (project_id, iid) → [issue]
        self.notes = {}         # (project_id, iid) → [note]
        self.requests = []      # (method, path, data)
        self.lock = threading.Lock()
        self.base_web = "http://gitlab.test"

    # ------------------------------------------------------------------ 準備用

    def new_id(self):
        self.next_id += 1
        return self.next_id

    def add_group(self, path, name=None):
        gid = self.new_id()
        self.groups[gid] = {"id": gid, "name": name or path, "path": path.rsplit("/", 1)[-1], "full_path": path,
                            "web_url": f"{self.base_web}/groups/{path}"}
        return self.groups[gid]

    def add_project(self, group, path, default_branch="main"):
        pid = self.new_id()
        full = f"{group['full_path']}/{path}"
        self.projects[pid] = {"id": pid, "path": path, "path_with_namespace": full, "namespace_id": group["id"],
                              "default_branch": default_branch, "web_url": f"{self.base_web}/{full}"}
        return self.projects[pid]

    def add_label(self, name, color="#000000", description="", group=None, project=None):
        lid = self.new_id()
        label = {"id": lid, "name": name, "color": color, "description": description}
        if group:
            label["group_id"] = group["id"]
        else:
            label["project_id"] = project["id"]
        self.labels[lid] = label
        return label

    def add_board(self, owner_kind, owner_id, name="Development"):
        bid = self.new_id()
        self.boards[bid] = {"id": bid, "name": name, "owner": (owner_kind, owner_id), "lists": [],
                            "hide_backlog_list": False, "hide_closed_list": False}
        return self.boards[bid]

    def add_issue(self, project, labels, created_at, closed_at=None, title="t", issue_id=None):
        iid = sum(1 for i in self.issues if i["project_id"] == project["id"]) + 1
        issue = {
            "id": issue_id or self.new_id(), "iid": iid, "project_id": project["id"], "title": title,
            "labels": list(labels), "created_at": created_at, "closed_at": closed_at,
            "state": "closed" if closed_at else "opened",
            "references": {"full": f"{project['path_with_namespace']}#{iid}"},
            "web_url": f"{project['web_url']}/-/issues/{iid}",
        }
        self.issues.append(issue)
        return issue

    # ------------------------------------------------------------------ 参照

    def group_by_ref(self, ref):
        if ref.isdigit() and int(ref) in self.groups:
            return self.groups[int(ref)]
        return next((g for g in self.groups.values() if g["full_path"] == ref), None)

    def project_by_ref(self, ref):
        if ref.isdigit() and int(ref) in self.projects:
            return self.projects[int(ref)]
        return next((p for p in self.projects.values() if p["path_with_namespace"] == ref), None)

    def group_ancestors(self, group):
        parts = group["full_path"].split("/")
        paths = ["/".join(parts[:i]) for i in range(1, len(parts) + 1)]
        return [g for g in self.groups.values() if g["full_path"] in paths]

    def board_json(self, board):
        out = {k: v for k, v in board.items() if k != "owner"}
        out["lists"] = [dict(lst) for lst in board["lists"]]
        return out

    def label_ref(self, label):
        return {"id": label["id"], "name": label["name"]}


class Handler(BaseHTTPRequestHandler):
    gl: FakeGitLab = None

    def log_message(self, *args):  # 標準エラーに出さない
        pass

    # ------------------------------------------------------------------ 入出力

    def send(self, status, body=None, headers=None, raw=False):
        payload = b""
        if body is not None:
            payload = body.encode("utf-8") if raw else json.dumps(body, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "text/plain; charset=utf-8" if raw else "application/json")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def paged(self, items, params):
        per_page = int(params.get("per_page", [PER_PAGE_DEFAULT])[0])
        page = int(params.get("page", ["1"])[0])
        chunk = items[(page - 1) * per_page: page * per_page]
        headers = {"X-Next-Page": str(page + 1) if page * per_page < len(items) else ""}
        self.send(200, chunk, headers)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"null") if n else None

    def route(self, method):
        parsed = urllib.parse.urlsplit(self.path)
        assert parsed.path.startswith("/api/v4/"), parsed.path
        segs = [urllib.parse.unquote(s) for s in parsed.path[len("/api/v4/"):].split("/")]
        params = urllib.parse.parse_qs(parsed.query)
        data = self.body() if method in ("POST", "PUT") else None
        if self.headers.get("PRIVATE-TOKEN") != "test-token":
            return self.send(401, {"message": "401 Unauthorized"})
        gl = self.gl
        with gl.lock:
            if method != "GET":
                gl.requests.append((method, "/" + "/".join(segs), data))
            return self.dispatch(method, segs, params, data)

    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        self.route("POST")

    def do_PUT(self):
        self.route("PUT")

    def do_DELETE(self):
        self.route("DELETE")

    # ------------------------------------------------------------------ 振り分け

    def dispatch(self, method, segs, params, data):  # noqa: C901 （テスト用の単純な振り分け）
        gl = self.gl
        if segs == ["user"]:
            return self.send(200, {"username": "root"})

        if segs[0] == "groups":
            if len(segs) == 1 and method == "POST":
                parent = gl.groups.get(data.get("parent_id"))
                full = f"{parent['full_path']}/{data['path']}" if parent else data["path"]
                g = gl.add_group(full, data["name"])
                return self.send(201, g)
            group = gl.group_by_ref(segs[1])
            if not group:
                return self.send(404, {"message": "404 Group Not Found"})
            rest = segs[2:]
            if not rest:
                return self.send(200, group)
            if rest[0] == "labels":
                return self.labels_api(method, rest[1:], params, data, group=group)
            if rest[0] == "boards":
                return self.boards_api(method, rest[1:], params, data, ("group", group["id"]))
            if rest == ["issues"]:
                return self.group_issues(group, params)

        if segs[0] == "projects":
            if len(segs) == 1 and method == "POST":
                group = gl.groups[data["namespace_id"]]
                p = gl.add_project(group, data["path"], "main" if data.get("initialize_with_readme") else None)
                return self.send(201, p)
            project = gl.project_by_ref(segs[1])
            if not project:
                return self.send(404, {"message": "404 Project Not Found"})
            rest = segs[2:]
            if not rest:
                return self.send(200, project)
            if rest[0] == "labels":
                return self.labels_api(method, rest[1:], params, data, project=project)
            if rest[0] == "milestones":
                return self.milestones_api(method, rest[1:], params, data, project)
            if rest[0] == "boards":
                return self.boards_api(method, rest[1:], params, data, ("project", project["id"]))
            if rest[:2] == ["repository", "files"] and rest[-1] == "raw":
                content = gl.files.get((project["id"], rest[2]))
                return self.send(200, content, raw=True) if content is not None else self.send(404, {"message": "404"})
            if rest == ["repository", "commits"]:
                for a in data["actions"]:
                    gl.files[(project["id"], a["file_path"])] = a["content"]
                return self.send(201, {"id": "abc"})
            if rest[0] == "issues" and len(rest) == 3:
                key = (project["id"], int(rest[1]))
                if rest[2] == "links":
                    return self.paged(gl.links.get(key, []), params)
                if rest[2] == "notes":
                    return self.paged(gl.notes.get(key, []), params)
        return self.send(404, {"message": "unknown route " + "/".join(segs)})

    def labels_api(self, method, rest, params, data, group=None, project=None):
        gl = self.gl
        if method == "GET":
            include_anc = params.get("include_ancestor_groups", ["false"])[0] == "true"
            if group:
                gids = [g["id"] for g in gl.group_ancestors(group)] if include_anc else [group["id"]]
                items = [lb for lb in gl.labels.values() if lb.get("group_id") in gids]
            else:
                items = [dict(lb, is_project_label=True) for lb in gl.labels.values()
                         if lb.get("project_id") == project["id"]]
                if include_anc:
                    gids = [g["id"] for g in gl.group_ancestors(gl.groups[project["namespace_id"]])]
                    items += [dict(lb, is_project_label=False) for lb in gl.labels.values() if lb.get("group_id") in gids]
            return self.paged(sorted(items, key=lambda x: x["name"]), params)
        if method == "POST":
            label = gl.add_label(data["name"], data["color"], data.get("description", ""), group=group, project=project)
            return self.send(201, label)
        if method == "PUT":
            label = gl.labels[int(rest[0])]
            if "new_name" in data:
                label["name"] = data["new_name"]
            label.update({k: v for k, v in data.items() if k in ("color", "description")})
            # ボードの列のラベル名も変わる
            for board in gl.boards.values():
                for lst in board["lists"]:
                    if lst["label"]["id"] == label["id"]:
                        lst["label"]["name"] = label["name"]
            return self.send(200, label)
        return self.send(405, {})

    def milestones_api(self, method, rest, params, data, project):
        gl = self.gl
        if method == "GET":
            items = [m for m in gl.milestones.values() if m["project_id"] == project["id"]]
            return self.paged(items, params)
        if method == "POST":
            mid = gl.new_id()
            gl.milestones[mid] = dict(data, id=mid, project_id=project["id"])
            gl.milestones[mid].setdefault("description", "")
            return self.send(201, gl.milestones[mid])
        if method == "PUT":
            gl.milestones[int(rest[0])].update(data)
            return self.send(200, gl.milestones[int(rest[0])])
        return self.send(405, {})

    def boards_api(self, method, rest, params, data, owner):
        gl = self.gl
        if not rest:
            if method == "GET":
                items = [gl.board_json(b) for b in gl.boards.values() if b["owner"] == owner]
                return self.paged(items, params)
            if method == "POST":
                if owner[0] == "group":
                    return self.send(403, {"message": "Free 版ではグループのボードを作れない"})
                b = gl.add_board(*owner, name=data["name"])
                return self.send(201, gl.board_json(b))
        board = gl.boards.get(int(rest[0]))
        if not board or board["owner"] != owner:
            return self.send(404, {"message": "404 Board Not Found"})
        if len(rest) == 1 and method == "PUT":
            board.update({k: v for k, v in data.items() if k in ("hide_backlog_list", "hide_closed_list")})
            return self.send(200, gl.board_json(board))
        if rest[1:] == ["lists"]:
            if method == "GET":
                return self.paged([dict(lst) for lst in board["lists"]], params)
            if method == "POST":
                label = gl.labels[data["label_id"]]
                lst = {"id": gl.new_id(), "label": gl.label_ref(label), "position": len(board["lists"])}
                board["lists"].append(lst)
                return self.send(201, lst)
        if len(rest) == 3 and rest[1] == "lists":
            lst = next(x for x in board["lists"] if x["id"] == int(rest[2]))
            if method == "PUT":
                board["lists"].remove(lst)
                board["lists"].insert(data["position"], lst)
                for i, x in enumerate(board["lists"]):
                    x["position"] = i
                return self.send(200, lst)
            if method == "DELETE":
                board["lists"].remove(lst)
                for i, x in enumerate(board["lists"]):
                    x["position"] = i
                return self.send(204)
        return self.send(405, {})

    def group_issues(self, group, params):
        gl = self.gl
        pids = {p["id"] for p in gl.projects.values()
                if gl.groups[p["namespace_id"]]["full_path"].startswith(group["full_path"])}
        items = [i for i in gl.issues if i["project_id"] in pids]
        state = params.get("state", ["all"])[0]
        if state == "opened":
            items = [i for i in items if i["state"] == "opened"]
        before = params.get("created_before", [None])[0]
        if before:
            limit = parse_time(before)
            items = [i for i in items if parse_time(i["created_at"]) < limit]
        return self.paged(items, params)


class Server:
    """with Server() as (gl, url): で使う"""

    def __init__(self, gl=None):
        self.gl = gl or FakeGitLab()

    def __enter__(self):
        handler = type("BoundHandler", (Handler,), {"gl": self.gl})
        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()
        return self.gl, f"http://127.0.0.1:{self.httpd.server_address[1]}/api/v4"

    def __exit__(self, *exc):
        self.httpd.shutdown()
        self.httpd.server_close()
