"""Offline test of the report service taking the reports of several projects (0.9.14, serverlist/Reports.cs): MPZoo's reports
go through the same service as MPFever's, each to its own repository.

The real MPFeverServerList.exe runs on a free port of 127.0.0.1 (as in test_reportservice079.py), GitHub played by a small
server of this test. Cases: GET /api/health lists the projects; a report with "project":"mpzoo" opens its issue in
dkdknight/MPZoo, says MPZoo in its last line, is kept under reports/mpzoo and given back by the same /r/<id>.zip link under
MPZoo's name; a report naming no project goes to dkdknight/MPFever as before (kept in reports/ itself); the project's name in
another case is taken; an unknown project or one that is not a text is refused, nothing kept and GitHub not asked; a report
naming an issue goes as a comment in its project's repository; a project's own key (MPFEVER_GITHUB_TOKEN_MPZOO) is used for
it alone; MPFEVER_REPORTPROJECTS=0: MPFever alone, MPZoo's report refused.
Run: python tests/test_reportprojects0914.py
"""
import http.server
import json
import pathlib
import shutil
import sys
import tempfile
import threading
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tests"))
import test_reportservice079 as base  # noqa: E402  (the service's start, a report's body, POST and GET)

fails = []


def check(name, cond, got=""):
    print(f"{'ok  ' if cond else 'FAIL'} {name}" + (f": {got}" if got != "" else ""))
    if not cond:
        fails.append(name)


class FakeGitHub(http.server.BaseHTTPRequestHandler):
    calls = []

    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        data = json.loads(self.rfile.read(n).decode("utf-8"))
        FakeGitHub.calls.append({"path": self.path, "auth": self.headers.get("Authorization"), "data": data})
        # /repos/<owner>/<name>/issues[/<n>/comments]: the answer names the repository asked
        parts = self.path.strip("/").split("/")
        repo = "/".join(parts[1:3])
        url = f"https://github.com/{repo}/issues/{len(FakeGitHub.calls)}" if self.path.endswith("/issues") else \
            f"https://github.com/{repo}/issues/{parts[4]}#issuecomment-1"
        b = json.dumps({"html_url": url}).encode("utf-8")
        self.send_response(201)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def log_message(self, *a):
        pass


def health(url):
    with urllib.request.urlopen(url + "/api/health", timeout=5) as r:
        return json.loads(r.read().decode("utf-8"))


def main():
    if not base.EXE.is_file() or any(base.EXE.stat().st_mtime < s.stat().st_mtime for s in base.SRCS):
        import test_serverlist
        why = test_serverlist.build()
        if why:
            print("FAIL the service could not be built: " + why)
            return 1
    gh = http.server.ThreadingHTTPServer(("127.0.0.1", 0), FakeGitHub)
    threading.Thread(target=gh.serve_forever, daemon=True).start()
    api = f"http://127.0.0.1:{gh.server_address[1]}"
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="mpfever-reportprojects-"))

    # 1. the two projects, the service's key for both
    port = base.free_port()
    url = f"http://127.0.0.1:{port}"
    proc = base.start(port, tmp / "a", {"MPFEVER_GITHUB_TOKEN": "test-key", "MPFEVER_GITHUB_API": api})
    try:
        h = health(url)
        check("health lists the projects", h.get("reports") == ["mpfever", "mpzoo"] and h.get("v") == 2, h)
        z = base.a_zip("zoo")
        code, ans = base.post(url, base.body({"project": "mpzoo", "title": "Problem (MPZoo 0.4.0)", "body": "### What happened\nA player sent this report."}, z), "203.0.113.1")
        call = FakeGitHub.calls[-1] if FakeGitHub.calls else {}
        check("MPZoo's report: its issue in dkdknight/MPZoo", code == 200 and ans and ans.get("ok") is True and call.get("path") == "/repos/dkdknight/MPZoo/issues"
              and ans.get("issue", "").startswith("https://github.com/dkdknight/MPZoo/issues/") and call.get("auth") == "Bearer test-key", (code, ans, call.get("path")))
        text = call.get("data", {}).get("body", "")
        check("  the issue: the logs' link, MPZoo in its last line", ans and ans.get("file", "x") in text and "_Sent by MPZoo's report service" in text
              and "MPFever" not in text, text[-160:])
        st, got, hd = base.get(ans.get("file", url + "/r/none")) if ans else (0, b"", {})
        check("  the same link form gives the zip back under MPZoo's name", st == 200 and got == z and "/r/" in ans.get("file", "")
              and "MPZoo-report-" in hd.get("Content-Disposition", ""), (st, len(got), hd.get("Content-Disposition")))
        zoo = sorted(p.name for p in (tmp / "a" / "mpzoo").glob("*.zip"))
        root = sorted(p.name for p in (tmp / "a").glob("*.zip"))
        check("  kept in the project's own folder", len(zoo) == 1 and root == [], (zoo, root))

        z2 = base.a_zip("fever")
        code, ans = base.post(url, base.body({"title": "Problem (MPFever 0.9.14, shared company)", "body": "b"}, z2), "203.0.113.2")
        call = FakeGitHub.calls[-1]
        text = call.get("data", {}).get("body", "")
        st, got, hd = base.get(ans.get("file", url + "/r/none")) if ans else (0, b"", {})
        check("a report naming no project: MPFever's, as before", code == 200 and call.get("path") == "/repos/dkdknight/MPFever/issues"
              and "_Sent by MPFever's report service" in text and st == 200 and got == z2 and "MPFever-report-" in hd.get("Content-Disposition", "")
              and len(list((tmp / "a").glob("*.zip"))) == 1, (code, call.get("path"), hd.get("Content-Disposition")))

        code, ans = base.post(url, base.body({"project": "MPZoo", "title": "t", "body": "b"}, base.a_zip("3")), "203.0.113.3")
        check("the project's name in another case: taken", code == 200 and FakeGitHub.calls[-1].get("path") == "/repos/dkdknight/MPZoo/issues", (code, ans))

        before, kept = len(FakeGitHub.calls), len(list((tmp / "a").rglob("*.zip")))
        code, bad = base.post(url, base.body({"project": "someoneelse", "title": "t", "body": "b"}, base.a_zip("4")), "203.0.113.4")
        code2, bad2 = base.post(url, base.body({"project": 5, "title": "t", "body": "b"}, base.a_zip("5")), "203.0.113.5")
        check("an unknown project: refused, nothing kept, GitHub not asked", code == 400 and bad and "unknown project" in bad.get("error", "")
              and code2 == 400 and bad2 and "unknown project" in bad2.get("error", "")
              and len(FakeGitHub.calls) == before and len(list((tmp / "a").rglob("*.zip"))) == kept, (code, bad, code2, bad2))

        code, ans = base.post(url, base.body({"project": "mpzoo", "title": "t", "body": "b", "issue": 7}, base.a_zip("6")), "203.0.113.6")
        check("a report naming an issue: a comment in its project's repository", code == 200
              and FakeGitHub.calls[-1].get("path") == "/repos/dkdknight/MPZoo/issues/7/comments", (code, FakeGitHub.calls[-1].get("path")))
    finally:
        proc.kill()
        proc.wait(10)

    # 2. a project's own key: for it alone
    port = base.free_port()
    url = f"http://127.0.0.1:{port}"
    proc = base.start(port, tmp / "b", {"MPFEVER_GITHUB_TOKEN": "test-key", "MPFEVER_GITHUB_TOKEN_MPZOO": "zoo-key", "MPFEVER_GITHUB_API": api})
    try:
        base.post(url, base.body({"project": "mpzoo", "title": "t", "body": "b"}, base.a_zip("7")), "203.0.113.7")
        a1 = FakeGitHub.calls[-1].get("auth")
        base.post(url, base.body({"title": "t", "body": "b"}, base.a_zip("8")), "203.0.113.8")
        a2 = FakeGitHub.calls[-1].get("auth")
        check("a project's own key: used for it alone", a1 == "Bearer zoo-key" and a2 == "Bearer test-key", (a1, a2))
    finally:
        proc.kill()
        proc.wait(10)

    # 3. the switch: MPFever alone
    port = base.free_port()
    url = f"http://127.0.0.1:{port}"
    proc = base.start(port, tmp / "c", {"MPFEVER_GITHUB_TOKEN": "test-key", "MPFEVER_GITHUB_API": api, "MPFEVER_REPORTPROJECTS": "0"})
    try:
        h = health(url)
        before = len(FakeGitHub.calls)
        code, bad = base.post(url, base.body({"project": "mpzoo", "title": "t", "body": "b"}, base.a_zip("9")), "203.0.113.9")
        code2, ans = base.post(url, base.body({"title": "t", "body": "b"}, base.a_zip("10")), "203.0.113.10")
        check("MPFEVER_REPORTPROJECTS=0: MPFever alone", h.get("reports") == ["mpfever"] and code == 400 and bad and "unknown project" in bad.get("error", "")
              and code2 == 200 and len(FakeGitHub.calls) == before + 1 and FakeGitHub.calls[-1].get("path") == "/repos/dkdknight/MPFever/issues", (h, code, bad, code2))
    finally:
        proc.kill()
        proc.wait(10)
        gh.shutdown()
        shutil.rmtree(tmp, ignore_errors=True)
    print(f"\n{len(fails)} failure(s)" if fails else "\nall passed")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
