"""Usage rules, logins and the statusline hint. Nothing here touches the
network or the real settings. Run: python -X utf8 test_rules.py"""
import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from hmu import local, models as M, providers as P, text  # noqa: E402

NOW = 1_798_000_000.0
W = M.Window


def snap(used, resets=NOW + 9000, source="claudeOAuth", at=NOW, weekly=20, **k):
    return M.Snapshot("claude", [W("session", used, resets, 300), W("weekly", weekly, NOW + 4e5, 10080)], source, at, **k)


def test_merging():
    a = snap(50, plan="Max")
    old = snap(40, source="claudeStatusline", at=NOW + 60)
    assert M.merged(a, old) is a, "a lower passive value for the same window is old news"
    up = M.merged(a, snap(55, source="claudeStatusline", at=NOW + 60))
    assert up.session.used == 55 and up.plan == "Max"
    reset = M.merged(a, snap(3, at=NOW + 60))
    assert reset.session.used == 3 and reset.early, "the account query may lower it"
    assert M.merged(reset, snap(52, source="claudeStatusline", at=NOW + 90)) is reset
    assert M.merged(a, snap(1, NOW + 27000, "claudeStatusline", NOW + 60)).session.used == 1, "a new window"
    assert M.Snapshot.from_json(json.loads(json.dumps(reset.to_json()))) == reset


def test_lines():
    assert W("session", 90.4).remaining == 10 and M.level_for(10) == "warning" and M.level_for(5) == "critical"
    paused = M.headline_lines(snap(10, weekly=100), "live", NOW)
    assert paused[0].paused and paused[0].level == "critical" and paused[1].remaining == 0
    assert M.mood_for(snap(10, weekly=100), "live", NOW, 1).sleeping
    only = M.Snapshot("claude", [W("weekly", 30, NOW + 9e4, 10080)], "claudeOAuth", NOW)
    assert only.has_no_session and M.headline_lines(only, "live", NOW)[0].unlimited
    just = M.line_for(W("session", 99, NOW - 60, 300), "live", NOW)
    assert just.remaining == 100 and just.approximate
    assert M.line_for(W("session", 99, NOW - 600, 300), "live", NOW).remaining is None
    assert [M.freshness(NOW - s, NOW, 360) for s in (360, 361, 901)] == ["live", "recent", "stale"]


def test_polling():
    p, poll = M.POLICIES["claude"], M.Poll(attempt=NOW)
    poll.failure(NOW, 300)
    assert p.next_delay(poll, NOW) == 300
    assert all(p.scheduled(300, poll, NOW + 20, NOW, u) > 300 for u in (0, 0.5, 1)), "never asks before it may"
    assert p.manual_wait(poll, NOW + 100) == 200
    poll = M.Poll()
    waits = []
    for _ in range(8):
        poll.failure(NOW)
        waits.append(p.next_delay(poll, NOW))
    assert waits == [45, 60, 120, 240, 480, 900, 900, 900]
    poll.success(NOW, True)
    assert p.next_delay(poll, NOW) == 180 and p.next_delay(poll, NOW + 700) == 240 and p.next_delay(poll, NOW + 1900) == 300
    assert p.scheduled(240, poll, NOW + 100, NOW, 0.5) == 105, "right after a reset"


def test_workload():
    work = M.Workload()

    def note(load, seconds, strained=False):
        for _ in range(seconds // 5):
            work.note(load, strained, 5.0)
        return work.busy
    assert not note(0.95, 10), "a short burst"
    note(0.2, 5)
    assert not note(0.95, 10), "two bursts are not one long one"
    assert note(0.95, 5) and note(0.6, 60) and note(0.3, 10) and not note(0.3, 5) and not note(0.6, 60)
    # Saving power: at once, and until it has been calm for a while.
    assert note(0.1, 5, True) and note(0.1, 10) and not note(0.1, 5)


def test_claude_answer():
    s = M.parse_claude({
        "five_hour": {"utilization": 12, "resets_at": "2026-12-30T10:00:00.123456789+00:00"}, "seven_day": {"utilization": 30, "resets_at": None},
        "seven_day_opus": {"utilization": 7}, "spend": {"utilization": 99}, "extra_usage": {"is_enabled": True, "utilization": 4.4},
        "limits": [{"kind": "session", "percent": 13, "resets_at": 1798625400}, {"kind": "weekly_scoped", "percent": 5, "scope": {"model": {"display_name": "Fable"}}}],
        "grant": {"limit_dollars": 100, "remaining_dollars": 25}}, "Max", NOW)
    assert [(w.kind, w.name, w.used) for w in s.windows] == [("session", "", 13), ("weekly", "", 30), ("model", "Fable", 5), ("model", "Opus", 7)], s.windows
    assert s.credits[0].remaining == 25 and "4%" in s.notes[0]
    for bad in ({}, [], {"five_hour": {"utilization": True}}):
        try:
            M.parse_claude(bad, None, NOW)
            assert False, bad
        except ValueError:
            pass


def test_offer():
    t = M.PROMO_START + 5
    who = lambda kind, at: {"account": {"created_at": at}, "organization": {"organization_type": kind, "subscription_created_at": at, "subscription_status": "active"}}  # noqa: E731
    assert M.double_usage_end(who("claude_team", "2026-01-01T00:00:00Z"), t) == M.PROMO_END
    assert M.double_usage_end(who("claude_max", "2026-12-23T00:00:00Z"), t) is None
    assert M.double_usage_end(who("claude_enterprise", "2026-01-01T00:00:00Z"), t) is None
    assert M.double_usage_end(who("claude_team", "2026-01-01T00:00:00Z"), M.PROMO_END) is None


def test_codex():
    s = M.parse_codex({"primary": {"usedPercent": 10, "windowDurationMins": 300, "resetsAt": NOW}, "secondary": {"usedPercent": 20, "windowDurationMins": 43200}, "planType": "prolite"}, {}, NOW)
    assert [(w.kind, w.name) for w in s.windows] == [("session", ""), ("other", "30d")] and s.plan == "Pro Lite"
    row = lambda sec, used: json.dumps({"timestamp": f"2026-12-20T00:00:{sec:02}Z", "payload": {"rate_limits": {"primary": {"used_percent": used, "window_minutes": 300, "resets_in_seconds": 60}}}}).encode()  # noqa: E731
    s = M.parse_codex_log(b"\n".join([row(1, 5), b'{"rate_limits" broken', row(9, 8)]))
    assert s.session.used == 8 and s.session.resets == s.observed + 60


def login(token, refresh="r1", minutes=60):
    return json.dumps({"claudeAiOauth": {"accessToken": token, "refreshToken": refresh, "expiresAt": int((time.time() + minutes * 60) * 1000), "subscriptionType": "team"}, "other": {"keep": 1}})


def with_server(answers, run):
    """`answers(url, token, body)` stands in for the servers."""
    asked, real = [], P._http

    def http(url, headers, body=None):
        asked.append((url, headers.get("Authorization", "")[7:], body))
        return answers(*asked[-1])
    P._http = http
    try:
        with tempfile.TemporaryDirectory() as folder:
            run(Path(folder) / "login.json", asked)
    finally:
        P._http = real


GOOD = json.dumps({"five_hour": {"utilization": 1}, "seven_day": {"utilization": 2}}).encode()


def test_logins():
    def rotated(file, asked):
        file.write_text(login("old"))
        c = P.Claude(file)
        assert c.read().plan == "Team"
        file.write_text(login("new"))  # Claude Code replaced it
        c.login.token = "stale"
        assert c.read() and [a[1] for a in asked][-2:] == ["stale", "new"]
    with_server(lambda u, t, b: (200, GOOD, None) if t in ("old", "new") else (429, b"", "0"), rotated)

    def limited(file, asked):
        file.write_text(login("a"))
        try:
            P.Claude(file).read()
            assert False
        except P.Problem as e:
            assert e.kind == "limited" and e.retry_after == 300 and len(asked) == 1
    with_server(lambda u, t, b: (429, b"", "0"), limited)

    def expired(file, asked):
        file.write_text(login("a", minutes=-5))
        try:
            P.Claude(file).read()
            assert False
        except P.Problem as e:
            assert e.kind == "expired" and not asked, "renewal is off by default"
    with_server(lambda u, t, b: (200, GOOD, None), expired)

    def renewed(file, asked):
        file.write_text(login("a", minutes=-5))
        assert P.Claude(file, auto_refresh=True).read()
        saved = json.loads(file.read_text())
        assert saved["claudeAiOauth"]["accessToken"] == "fresh" and saved["claudeAiOauth"]["refreshToken"] == "r2" and saved["other"] == {"keep": 1}
        assert asked[0][0] == P.RENEW and not asked[0][1] and asked[1][1] == "fresh"
    with_server(lambda u, t, b: (200, json.dumps({"access_token": "fresh", "refresh_token": "r2", "expires_in": 3600}).encode(), None) if u == P.RENEW else (200, GOOD, None), renewed)
    for broken, kind in (("{", "relogin"), (json.dumps({"claudeAiOauth": {"accessToken": ""}}), "signedOut")):
        try:
            P.Login(broken)
            assert False
        except P.Problem as e:
            assert e.kind == kind


def test_redirects():
    import http.server
    import threading
    hits = []

    class Server(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            hits.append(self.path)
            self.send_response(302)
            self.send_header("Location", "/elsewhere")
            self.end_headers()

        def log_message(self, *_): pass
    s = http.server.HTTPServer(("127.0.0.1", 0), Server)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    assert P._http(f"http://127.0.0.1:{s.server_port}/a", {"Authorization": "Bearer x"})[0] == 302 and hits == ["/a"], "a login never follows a redirect"
    s.shutdown()


def test_bridge():
    with tempfile.TemporaryDirectory() as folder:
        f = Path(folder)
        settings = f / "settings.json"
        settings.write_text('{"model": "x", "statusLine": {"type": "command", "command": "echo mine", "padding": 2}}', "utf-8")
        b = local.Bridge(f / "app", settings)
        b.install()
        b.install()  # twice must not lose what was there
        now = json.loads(settings.read_text("utf-8"))
        assert b.installed and now["model"] == "x" and now["statusLine"]["padding"] == 2
        limits = lambda used: json.dumps({"rate_limits": {"five_hour": {"used_percentage": used, "resets_at": NOW + 9000}}}).encode()  # noqa: E731
        assert b.run(limits(30), NOW).strip() == b"mine"
        assert b.snapshot().session.used == 30 and b.snapshot().observed == NOW
        b.run(limits(30), NOW + 50)
        assert b.snapshot().observed == NOW, "an unchanged value is not newer"
        b.discard_if_contradicted(snap(2, at=NOW + 60))
        assert b.snapshot() is None
        b.uninstall()
        assert json.loads(settings.read_text("utf-8")) == {"model": "x", "statusLine": {"type": "command", "command": "echo mine", "padding": 2}}
        assert b.run(limits(30), NOW).decode().strip() == "5h 70% left"
        settings.write_text("{oops", "utf-8")
        try:
            b.install()
            assert False
        except ValueError:
            assert settings.read_text("utf-8") == "{oops", "broken settings stay untouched"


def agy(id, weekly=0.9, resets="2027-01-08T07:50:32Z", state="idle", quota=None, **more):
    return json.dumps({"conversation_id": id, "conversation_title": "SECRET TITLE", "email": "someone@example.com", "transcript_path": "C:\\Users\\me\\secret.jsonl",
                       "workspace": {"project_dir": "C:\\Users\\me\\work\\shop"}, "plan_tier": "Pro", "agent_state": state,
                       "quota": {"gemini-weekly": {"remaining_fraction": weekly, "reset_time": resets, "reset_in_seconds": time.time() % 1000}, **(quota or {})}, **more}).encode()


def test_antigravity_limits():
    from hmu.antigravity import Antigravity
    now = 1_798_840_000
    with tempfile.TemporaryDirectory() as folder:
        a = Antigravity(Path(folder) / "app", Path(folder) / "cli/settings.json")
        assert a.snapshot() is None and not a.cli_present
        assert a.run(agy("a", 0.66, quota={"gemini-5h": {"remaining_fraction": 0.81, "reset_time": "2027-01-02T03:00:00Z"}, "3p-weekly": {"remaining_fraction": 0.4},
                                           "3p-5h": {"remaining_fraction": 1.0}, "odd": {"remaining_amount": 12}, "gemini-session": {"remaining_fraction": 0.1, "disabled": True}}), now) == b""
        s = a.snapshot()
        assert (s.session.remaining, s.weekly.remaining, s.plan, s.observed) == (81, 66, "Pro", now) and not s.has_no_session
        assert [w.name for w in s.extra] == ["Claude·GPT"], "only what is used takes a line"
        for file in Path(folder).rglob("*.json"):
            text = file.read_text("utf-8")
            assert not any(x in text for x in ("SECRET", "example.com", "Users", "secret.jsonl")), file
        left = lambda: a.snapshot().weekly.remaining  # noqa: E731
        a.run(agy("idle", 0.66), now + 1)
        a.run(agy("a", 0.5), now + 60)
        a.run(agy("idle", 0.66), now + 90)
        assert left() == 50 and a.snapshot().observed == now + 60, "a redraw repeats what it knew"
        a.run(agy("idle since before", 0.8), now + 95)
        assert left() == 50, "nor does a session heard for the first time"
        a.run(agy("a", 1.0), now + 120)
        assert left() == 100, "an early reset is news"
        a.run(agy("old", 0.2, "2027-01-01T07:50:32Z"), now + 130)
        a.run(b"nonsense", now + 131)
        assert left() == 100, "a resumed conversation knows last week's limits"


def test_antigravity_sessions():
    from hmu.antigravity import Antigravity
    now = time.time()
    with tempfile.TemporaryDirectory() as folder:
        a = Antigravity(Path(folder) / "app", Path(folder) / "settings.json")
        a.run(agy("a", state="tool_use", subagents=[{"name": "scout", "status": "running"}, {"name": "done", "status": "completed"}]), now)
        a.run(agy("b", state="working", tool_confirmation_pending=True), now)
        a.run(agy("", state="initializing"), now)
        found = a.sessions(now)
        assert [(s.id, s.state, s.project, [c.title for c in s.children]) for s in found] == [("agy-a", "working", "shop", ["scout"]), ("agy-b", "waiting", "shop", [])]
        # It never says goodbye: silence puts it to rest, then it is gone.
        assert [s.state for s in a.sessions(now + 1000)] == ["resting"] * 2 and a.sessions(now + 4000) == []


def test_antigravity_hook():
    from hmu.antigravity import Antigravity
    with tempfile.TemporaryDirectory() as folder:
        f = Path(folder)
        settings = f / "settings.json"
        a = Antigravity(f / "app", settings)
        a.install()
        line = json.loads(settings.read_text("utf-8"))["statusLine"]
        assert a.installed and line["stack_with_default"] is True and '"' not in line["command"] and "--antigravity-statusline" in a.script.read_text("utf-8", "replace")
        a.uninstall()
        assert json.loads(settings.read_text("utf-8")) == {}
        mine = {"theme": "x", "statusLine": {"type": "command", "command": "echo mine", "padding": 1}}
        settings.write_text(json.dumps(mine), "utf-8")
        a.install()
        a.install()  # twice must not lose what was there
        line = json.loads(settings.read_text("utf-8"))["statusLine"]
        assert line["padding"] == 1 and "stack_with_default" not in line and a.run(agy("a")).strip() == b"mine"
        a.uninstall()
        assert json.loads(settings.read_text("utf-8")) == mine
        settings.write_text(json.dumps({"statusLine": {"command": "echo no", "enabled": False}}), "utf-8")
        a.install()
        assert a.run(agy("a")) == b"", "one that was switched off stays off"
        a.uninstall()
        a.forget()
        assert a.snapshot() is None and a.sessions(time.time()) == []


def test_antigravity_command():
    """As agy runs it: `cmd /c` and the command, limits on stdin."""
    import os
    from hmu.antigravity import Antigravity
    with tempfile.TemporaryDirectory(prefix="with space ") as folder:
        support = Path(folder) / "Howmuchusage" / "antigravity"
        a = Antigravity(support, Path(folder) / "settings.json")
        a.install()
        command = json.loads(a.settings.read_text("utf-8"))["statusLine"]["command"]
        assert " " not in command and a.installed, command
        out = subprocess.run(["cmd", "/c", command], input=agy("a", 0.42), stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30, env={**os.environ, "LOCALAPPDATA": folder})
        assert out.returncode == 0 and not out.stdout and not out.stderr, out
        assert a.snapshot().weekly.remaining == 42 and [s.id for s in a.sessions(time.time())] == ["agy-a"]


def test_antigravity_display():
    now = 1_800_000_000
    shot = lambda weekly, reset: M.Snapshot("antigravity", [M.Window("session", 40, now - 7200, 300), M.Window("weekly", weekly, now + reset, 10080)], "antigravityStatusline", now - 10000)  # noqa: E731
    policy = M.POLICIES["antigravity"]
    assert [M.freshness(now - n, now, policy.live_window, policy.stale_after) for n in (3000, 10000, 50000)] == ["live", "recent", "stale"] and M.POLICIES["claude"].stale_after == 900
    assert [x.remaining for x in M.headline_lines(shot(30, 90000), "recent", now)] == [100, 70]
    assert [x.paused for x in M.headline_lines(shot(100, 90000), "recent", now)] == [True, False]
    assert [x.remaining for x in M.headline_lines(shot(100, -60), "recent", now)] == [100, 100]


def test_bridge_command():
    """The command as Claude Code runs it, in a shell."""
    command = local.Bridge().command
    # Not plain "bash": from a Windows program that is the one of WSL.
    out = subprocess.run([r"C:\Program Files\Git\bin\bash.exe", "-c", command], input=b"{}", stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
    assert out.returncode == 0 and not out.stderr, out


def test_sessions():
    with tempfile.TemporaryDirectory() as folder:
        home, id = Path(folder), "abc"
        (home / "sessions").mkdir()
        (home / "sessions/1.key").write_text("never read")
        now = time.time()

        def write(**k): (home / "sessions/1.json").write_text(json.dumps({"sessionId": id, "pid": 1, "cwd": "C:\\work\\house", "startedAt": (now - 50) * 1000, **k}), "utf-8")
        scan = lambda ok=True: local.SessionScanner(home, home / "codex", lambda pid: ok).scan(now)  # noqa: E731
        write(status="idle", name="지도")
        assert [(s.name, s.project, s.state) for s in scan()] == [("지도", "house", "resting")] and scan(False) == []
        logs = home / "projects/C--work-house" / id / "subagents"
        logs.mkdir(parents=True)
        for n, done in (("a", False), ("b", True)):
            (logs / f"{n}.jsonl").write_text("{}")
            (logs / f"{n}.meta.json").write_text(json.dumps({"description": "find " + n, "finished": done}))
        assert [(s.state, [c.title for c in s.children]) for s in scan()] == [("working", ["find a"])]
        write(status="busy", waitingFor="permission")
        assert scan()[0].state == "waiting"


def test_codex_logs():
    """Old logs cost nothing, and one taken up again is found within a minute."""
    import os
    from datetime import datetime, timedelta
    with tempfile.TemporaryDirectory() as folder:
        root, now = Path(folder) / "codex", time.time()

        def log(days, name, age, running=True):
            path = root / (datetime.fromtimestamp(now) - timedelta(days=days)).strftime("%Y/%m/%d") / f"{name}.jsonl"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps({"payload": {"id": name, "cwd": "C:\\work\\" + name}}) + '\n{"type":"%s"}\n' % ("task_started" if running else "task_complete"), "utf-8")
            os.utime(path, (now - age, now - age))
            return path
        log(0, "today", 10)
        old = log(40, "old", 40 * 86400)
        log(40, "older", 41 * 86400)
        scanner = local.SessionScanner(Path(folder), root, lambda pid: False)
        seen = lambda at: {s.name: s.state for s in scanner.scan(at)}  # noqa: E731
        walked, real = [], local.walk

        def walk(where, suffix, since):
            walked.append(Path(where) == root)
            return real(where, suffix, since)
        local.walk = walk
        try:
            assert seen(now) == {"today": "working"} and walked == [True]
            log(1, "new", 1)
            assert seen(now + 2) == {"today": "working", "new": "working"}, "a new one shows at once"
            log(0, "today", 0, running=False)
            assert seen(now + 4)["today"] == "resting"
            os.utime(old, (now + 5, now + 5))
            for later in range(6, 60, 2):
                seen(now + later)
            assert seen(now + 60)["old"] == "working", "within a minute"
            assert walked.count(True) == 2, "everything only once in between"
            os.utime(old, (now + 64, now + 64))
            old.write_text(old.read_text("utf-8").replace("task_started", "task_complete"), "utf-8")
            assert seen(now + 66)["old"] == "resting", "from then on at once"
            old.unlink()
            assert "old" not in seen(now + 68)
            assert "today" not in seen(now + 3700) and seen(now - 500) is not None, "a clock set back does no harm"
        finally:
            local.walk = real
        entry = lambda n, at: json.dumps({"timestamp": datetime.fromtimestamp(at).astimezone().isoformat(), "payload": {"type": "token_count", "info": {"total_token_usage": {"output_tokens": n}, "last_token_usage": {"output_tokens": 5}}}})  # noqa: E731
        busy = log(0, "busy", 0)
        busy.write_text(entry(100, now - 30) + "\n" + entry(160, now - 5) + "\n", "utf-8")
        assert local.output_tokens("codex", now + 1, codex=root) == 65


def test_versions():
    """Windows has its own file; none there yet is no error."""
    here = Path(P.__file__).resolve().parent.parent / "latest.json"
    assert not P.is_newer(json.loads(here.read_text("utf-8"))["version"], P.VERSION) and P.MANIFEST.endswith("/main/windows/latest.json")
    from hmu import store
    s = store.Store.__new__(store.Store)
    store.QObject.__init__(s)
    s.update = s.update_note = s.updating = s._release = s._checking = None
    s.settings = type("Settings", (), {"autoUpdate": False})

    def background(work, done):
        try:
            value, error = work(), None
        except P.Problem as e:
            value, error = None, e
        done(value, error)
    s.background = background

    def ask(status, data, manual):
        def run(_, asked):
            s.check_update(manual)
            assert [a[0] for a in asked] == [P.MANIFEST]
        s.update_note = None
        with_server(lambda *_: (status, data, None), run)
        return s.update, s.update_note
    assert ask(404, b"", False) == (None, None)
    update, note = ask(404, b"", True)
    assert update is None and note and "404" not in note
    assert ask(500, b"", False) == (None, None) and "500" in ask(500, b"", True)[1]
    assert ask(200, here.read_bytes(), False)[0] is None and ask(200, b'{"version":"2.10.0"}', False)[0] == "2.10.0"


def test_find_claude():
    import os
    from hmu import store
    home, path = local.HOME, os.environ["PATH"]
    with tempfile.TemporaryDirectory() as folder:
        local.HOME = Path(folder) / "a b"
        other = Path(folder) / "path"
        other.mkdir()
        os.environ["PATH"] = str(other)
        try:
            assert store.find_claude() is None
            usual = local.HOME / ".local/bin/claude.exe"
            usual.parent.mkdir(parents=True)
            usual.write_bytes(b"")
            assert Path(store.find_claude()) == usual
            (other / "claude.cmd").write_text("@echo off")
            assert Path(store.find_claude()).parent == other, "the one in PATH comes first"
        finally:
            local.HOME, os.environ["PATH"] = home, path


def test_launcher():
    """The .bat, with shortcuts of the Microsoft Store first in PATH."""
    import os
    import shutil
    bat = next(Path(P.__file__).resolve().parent.parent.glob("*.bat"))
    assert b"\r\n" in bat.read_bytes() and bat.read_bytes().count(b"\n") == bat.read_bytes().count(b"\r\n")
    with tempfile.TemporaryDirectory() as folder:
        # A space, brackets and Korean, as folders have them.
        here, store = Path(folder) / "내 폴더 (1)", Path(folder) / "Microsoft/WindowsApps"
        here.mkdir()
        store.mkdir(parents=True)
        for name in ("python.exe", "pythonw.exe"):
            (store / name).write_bytes(b"")  # starts nothing
        shutil.copy(bat, here / "start.bat")
        (here / "howmuchusage.pyw").write_text("import sys\nopen('ran.txt', 'w', encoding='utf-8').write(sys.executable)\n", "utf-8")
        system = os.environ["SystemRoot"] + "\\System32"
        real = Path(sys.executable).parent

        def start(*path):
            env = {**os.environ, "PATH": ";".join(map(str, path))}
            return subprocess.run(["cmd", "/c", str(here / "start.bat")], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
        out = start(store, real, system)
        for _ in range(100):
            if (here / "ran.txt").exists() and (here / "ran.txt").read_text("utf-8"):
                break
            time.sleep(0.1)
        assert out.returncode == 0 and Path((here / "ran.txt").read_text("utf-8")) == real / "pythonw.exe", out
        out = start(store, system)
        assert out.returncode == 1 and b"Python is needed" in out.stdout, out
        time.sleep(0.3)


def test_words():
    text.KOREAN = True
    now = time.mktime((2026, 12, 30, 12, 0, 0, 0, 0, -1))
    assert text.reset_time(now + 3600, now) == "13:00" and text.reset_time(now + 86400, now) == "목 12:00" and text.reset_time(now + 8 * 86400, now) == "1. 7."
    assert text.duration(90061) == "1일 1시간" and text.age(now - 540, now) == "9분 전"
    assert text.message("Claude usage request failed (HTTP 500).") == "Claude 사용량 요청 실패 (HTTP 500)"
    for name in ("SIGNED_OUT", "EXPIRED", "UNAUTHORIZED", "LIMITED", "FORMAT", "NO_CODEX", "NO_CLAUDE", "CODEX_OUT", "NOT_CONNECTED"):
        assert text.message(getattr(text, name)) != getattr(text, name)


if __name__ == "__main__":
    for name, test in list(globals().items()):
        if name.startswith("test_") and (len(sys.argv) < 2 or name[5:] in sys.argv[1:]):
            test()
            print("ok", name[5:])
