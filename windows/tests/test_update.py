"""Updates, on copies of the app in a temporary folder. No server is asked and
the app on this PC is left alone. Run: python -X utf8 test_update.py [names]"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE))
import release  # noqa: E402
from hmu import providers as P, store as T, text, update as U  # noqa: E402

NOW = release.files()
OLD, NEW = P.VERSION, "99.1.0"


def newer(**changes):
    """The app again, with a higher number and those changes."""
    files = dict(NOW)
    files["hmu/providers.py"] = files["hmu/providers.py"].replace(f'VERSION = "{OLD}"'.encode(), f'VERSION = "{NEW}"'.encode())
    files["hmu/added.py"] = b"NEW = 1\n"
    for name, data in changes.items():
        files[name.replace("__", "/") + (".pyw" if name == "howmuchusage" else ".py")] = data
    return files


def put(folder, files):
    for name, data in files.items():
        path = Path(folder) / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)


def there(folder):
    """What is installed, without what Python and the updater keep."""
    return {p.relative_to(folder).as_posix(): p.read_bytes() for p in Path(folder).rglob("*")
            if p.is_file() and "__pycache__" not in p.parts and ".update" not in p.parts}


def with_app(run):
    with tempfile.TemporaryDirectory() as t:
        root = Path(t) / "내 앱 (1)" / "windows"
        put(root, NOW)
        (root / "mine.txt").write_bytes(b"kept")
        run(root, U.Folder(root))


def served(files, status=200, sha=None):
    """Downloads answer with these files. Returns what latest.json would say."""
    data = release.pack(files)
    P._http = lambda url, headers, body=None, most=0: (status, data, None) if url == f"{P.DOWNLOADS}Howmuchusage-{NEW}-windows.zip" else (404, b"", None)
    return U.Release(NEW, f"Howmuchusage-{NEW}-windows.zip", sha or hashlib.sha256(data).hexdigest())


def refuses(call, message):
    try:
        call()
    except P.Problem as e:
        assert str(e) == message, e
    else:
        raise AssertionError("not refused")


def test_manifest():
    sha = "a" * 64
    good = {"version": "2.9.0", "zip": "Howmuchusage-2.9.0-windows.zip", "sha256": sha}
    assert U.parse(json.dumps(good)) == U.Release("2.9.0", good["zip"], sha) and U.parse('{"version":"2.8.1"}') == U.Release("2.8.1")
    for bad in ({"zip": "../evil.zip"}, {"zip": "Howmuchusage-2.9.1-windows.zip"}, {"sha256": "A" * 64}, {"sha256": sha + "\n"}, {"sha256": None}, {"zip": None}, {"version": "2.9.0/.."}, {"version": 3}, {"version": "2.9.0\n"}):
        assert U.parse(json.dumps({**good, **bad})) is None, bad
    assert U.parse("[]") is None and U.parse("<html>") is None and U.parse(b"\xff") is None
    assert P.is_newer("2.8.1.1", "2.8.1") and P.is_newer("2.8.2", "2.8.1.1") and P.is_newer("2.10.0", "2.9.9") and not P.is_newer("2.8.1", "2.8.1")


def test_unpack():
    assert U.unpack(release.pack(NOW)) == NOW
    for name in ("../x.py", "/x.py", "hmu/../../x.py", "C:/x.py", "..\\x.py", "hmu//x.py", "a/.git/config", "hmu/x.py.", "x:y"):
        refuses(lambda: U.unpack(release.pack({**NOW, name: b""})), text.UPDATE_ODD)
    refuses(lambda: U.unpack(b"no zip"), text.UPDATE_ODD)
    refuses(lambda: U.unpack(release.pack({"readme.txt": b""})), text.UPDATE_ODD)
    refuses(lambda: U.unpack(release.pack({**NOW, "big": bytes(U.MOST_BYTES)})), text.UPDATE_ODD)
    assert set(U.unpack(release.pack({**NOW, ".gitignore": b"", "tests/a.py": b""}))) == set(NOW)


def test_release():
    """Published: latest.json, the zip and the version belong together."""
    assert release.pack(NOW) == release.pack(release.files())
    found = U.parse((HERE / "latest.json").read_bytes())
    assert found and found.zip and not P.is_newer(found.version, OLD), "run release.py"
    data = (HERE.parent / "Downloads" / found.zip).read_bytes()
    assert hashlib.sha256(data).hexdigest() == found.sha256 and U.version_of(U.unpack(data)) == found.version
    bat = next(d for n, d in U.unpack(data).items() if n.endswith(".bat"))
    assert bat.count(b"\n") == bat.count(b"\r\n") > 5


def test_update():
    def run(root, folder):
        files = newer()
        folder.prepare(served(files))
        assert there(root) == {**NOW, "mine.txt": b"kept"}, "nothing changes before the app has quit"
        assert folder.install() and there(root) == {**files, "mine.txt": b"kept"}
        assert folder.starts() and folder.old.is_dir()
        folder.proved()
        assert folder.starts() and not folder.old.exists() and not folder.trial.exists() and not folder.take_back()
        assert not folder.install(), "nothing waits any more"
    with_app(run)


def test_bad_downloads():
    def run(root, folder):
        refuses(lambda: folder.prepare(served(newer(), sha="0" * 64)), text.UPDATE_ODD)
        refuses(lambda: folder.prepare(served(NOW)), text.UPDATE_ODD)  # another version than announced
        refuses(lambda: folder.prepare(served(newer(), status=503)), "HTTP 503")
        assert not folder.is_refused(NEW), "worth another try"
        assert there(root) == {**NOW, "mine.txt": b"kept"}
    with_app(run)


def test_does_not_start():
    """Found out before it is put in: missing parts, and drawings that fail."""
    def missing(root, folder):
        refuses(lambda: folder.prepare(served(newer(hmu__app=NOW["hmu/app.py"] + b"\nimport PySide6.NotThere\n"))), text.UPDATE_BROKEN)
        assert folder.is_refused(NEW) and not folder.is_refused("99.1.1") and there(root) == {**NOW, "mine.txt": b"kept"}

    def drawing(root, folder):
        broken = NOW["hmu/panels.py"].replace(b"def service(self, p, provider, m, y, w):", b"def service(self, p, provider, m, y, w):\n        self.not_there")
        assert broken != NOW["hmu/panels.py"]
        refuses(lambda: folder.prepare(served(newer(hmu__panels=broken))), text.UPDATE_BROKEN)
    with_app(missing)
    with_app(drawing)


def waiting(folder):
    """As after a download that was tried out."""
    if folder.new.exists():
        shutil.rmtree(folder.new)
    put(folder.new, newer())
    folder.ready.write_text(json.dumps({"version": NEW, "commit": None, "files": {n: hashlib.sha256(d).hexdigest() for n, d in newer().items()}}))


def installed(root, folder):
    waiting(folder)
    return folder.install()


def test_taken_back():
    def twice(root, folder):
        assert installed(root, folder)
        assert folder.starts() and folder.starts(), "a PC may be switched off right after the start"
        assert not folder.starts() and there(root) == {**NOW, "mine.txt": b"kept"}
        assert folder.is_refused(NEW) and folder.starts()

    def error(root, folder):
        assert installed(root, folder) and folder.starts() and folder.take_back()
        assert there(root) == {**NOW, "mine.txt": b"kept"} and folder.is_refused(NEW)
    with_app(twice)
    with_app(error)


def test_in_the_way():
    """A file that cannot be moved: all stays as it was."""
    def run(root, folder):
        real, U.time.sleep = U.time.sleep, lambda s: None
        try:
            with open(root / "hmu" / "app.py", "rb"):  # Windows does not move a folder with an open file
                assert not installed(root, folder)
            assert there(root) == {**NOW, "mine.txt": b"kept"} and not folder.trial.exists()
            replace, seen = os.replace, []

            def full(a, b):  # after the folder has been moved
                if Path(b) == root / "README.md" and len(seen) < 20:
                    seen.append(b)
                    raise PermissionError
                return replace(a, b)
            os.replace = full
            try:
                assert not installed(root, folder)
            finally:
                os.replace = replace
            assert there(root) == {**NOW, "mine.txt": b"kept"} and folder.starts()
            assert installed(root, folder), "later it works"
        finally:
            U.time.sleep = real
    with_app(run)


def cut_after(steps, run):
    """Runs it, but the power goes at that step: whatever changes the disk is
    one, and a file being written then is left half. True: it got to the end."""
    left, real = [steps], (os.replace, os.fsync, U.shutil.rmtree, Path.unlink)

    def step(call, before=lambda *a: None):
        def do(*a, **k):
            if left[0] == 0:
                before(*a)
                raise KeyboardInterrupt
            left[0] -= 1
            return call(*a, **k)
        return do
    os.replace, U.shutil.rmtree, Path.unlink = step(real[0]), step(real[2], lambda f, *a: next((os.remove(p) for p in Path(f).rglob("*") if p.is_file()), None)), step(real[3])
    os.fsync = step(real[1], lambda n: os.truncate(n, os.fstat(n).st_size // 2))
    try:
        run()
        return True
    except KeyboardInterrupt:
        return False
    finally:
        os.replace, os.fsync, U.shutil.rmtree, Path.unlink = real


def start_again(root, folder):
    """What the start file does before it opens anything."""
    source = (root / U.START).read_text("utf-8")
    space, path = {"__name__": "start", "__file__": str(root / U.START)}, list(sys.path)
    exec(compile(source, "start", "exec"), space)
    sys.path[:] = path
    space["time"] = type("time", (), {"sleep": staticmethod(lambda s: None)})
    space["mend"]()
    return folder.starts()


def test_power_cut():
    """Stopped at every single step of going in, and of being taken back; the
    next start always finds an app that is all old or all new."""
    old, new = {**NOW, "mine.txt": b"kept"}, {**newer(), "mine.txt": b"kept"}

    def every(begin, step, allowed):
        at, seen = 0, []
        while not seen or not seen[-1]:
            def run(root, folder):
                begin(root, folder)
                seen.append(cut_after(at, lambda: step(folder)))
                for _ in range(3):
                    if start_again(root, folder):
                        break
                else:
                    raise AssertionError("starts for ever")
                assert there(root) in allowed, (at, sorted(set(there(root)) ^ set(NOW)))
                folder.proved()
                assert there(root) in allowed
            with_app(run)
            at += 1
        return at

    def left_over(root, folder):
        """An earlier version could not be cleared away: no way back for this."""
        put(folder.old / "hmu", {"app.py": b"very old"})
        waiting(folder)

    def on_trial(root, folder):
        assert installed(root, folder)
    assert every(lambda r, f: waiting(f), lambda f: f.install(), (old, new)) > 15
    assert every(left_over, lambda f: f.install(), (old, new)) > 15
    assert every(on_trial, lambda f: f.take_back(), (old, new)) > 8


def test_rollback_again():
    """Something holds the folder just when it is to be taken back."""
    def run(root, folder):
        assert installed(root, folder) and folder.starts() and folder.starts()
        real, U.time.sleep = U.time.sleep, lambda s: None
        try:
            with open(root / "hmu" / "app.py", "rb"):
                try:
                    folder.starts()
                    raise AssertionError("cannot be")
                except OSError:
                    pass
                folder.proved()
                assert folder.old.is_dir(), "the way back is kept"
        finally:
            U.time.sleep = real
        assert folder.starts() is False and there(root) == {**NOW, "mine.txt": b"kept"} and folder.is_refused(NEW) and folder.starts()
    with_app(run)


def test_damaged():
    """Read-only files, a download changed on the disk, notes full of zeros."""
    def read_only(root, folder):
        for name in ("README.md", U.START, "hmu/app.py"):
            os.chmod(root / name, 0o444)
        assert installed(root, folder) and folder.starts() and folder.take_back()
        assert there(root) == {**NOW, "mine.txt": b"kept"} and not folder.old.exists()
        assert installed(root, folder)
        folder.proved()
        assert not folder.old.exists()

    def changed(root, folder):
        waiting(folder)
        (folder.new / "hmu" / "app.py").write_bytes(b"half")
        assert not folder.install()
        waiting(folder)
        (folder.new / "hmu" / "app.py").unlink()
        assert not folder.install()
        folder.ready.write_bytes(bytes(50))
        assert not folder.install() and there(root) == {**NOW, "mine.txt": b"kept"}

    def zeros(root, folder):
        assert installed(root, folder)
        folder.trial.write_bytes(bytes(60))
        assert folder.starts() is False and there(root) == {**NOW, "mine.txt": b"kept"} and folder.starts()
    with_app(read_only)
    with_app(changed)
    with_app(zeros)


def test_not_for_ever():
    """An update that never arrives waits a day, and in the end for the button."""
    def run(root, folder):
        assert folder.held(NEW) is None
        folder.note_try(NEW)
        assert folder.held(NEW) == text.UPDATE_STUCK and folder.held("99.1.1") is None
        for tries in (2, 3):
            last = json.loads(folder.tried.read_text())
            folder.tried.write_text(json.dumps({**last, "at": last["at"] - 90000}))
            assert folder.held(NEW) is None
            folder.note_try(NEW)
        last = json.loads(folder.tried.read_text())
        folder.tried.write_text(json.dumps({**last, "at": 0}))
        assert last["tries"] == 3 and folder.held(NEW) == text.UPDATE_STUCK
        folder.note_try("99.1.1")
        assert folder.held(NEW) is None
    with_app(run)


def test_big_download():
    """More than the few MB that are plenty for anything else."""
    import http.server
    import threading

    class Big(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            self.send_response(200)
            self.send_header("Content-Length", "6000000")
            self.end_headers()
            self.wfile.write(bytes(6_000_000))

        def log_message(self, *a): pass
    server = http.server.HTTPServer(("127.0.0.1", 0), Big)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        assert len(P._http(f"http://127.0.0.1:{server.server_port}/", {}, most=U.MOST_BYTES)[1]) == 6_000_000
    finally:
        server.shutdown()


def test_checkout():
    """A git folder goes forward with git, unless someone works in it."""
    if not shutil.which("git"):
        return print("   no git here")
    who = ("-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false")

    def git(at, *args): return subprocess.run(["git", "-C", str(at), *who, *args], check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.decode().strip()
    real = U.REPOSITORY
    with tempfile.TemporaryDirectory() as t:
        origin, mine = Path(t) / "origin", Path(t) / "mine"
        put(origin / "windows", {**NOW, ".gitignore": b"__pycache__/\n.update/\n", "release.txt": b"1\n"})
        git(t, "init", "-q", "-b", "main", str(origin))
        git(origin, "add", ".")
        git(origin, "commit", "-qm", "one")
        git(t, "clone", "-q", str(origin), str(mine))
        put(origin / "windows", {**newer(), "release.txt": b"2\n"})
        git(origin, "add", ".")
        git(origin, "commit", "-qm", "two")
        U.REPOSITORY = str(origin)
        try:
            folder, wanted = U.Folder(mine / "windows"), U.Release(NEW, "x", "y")
            assert folder.checkout
            (mine / "windows" / "README.md").write_bytes(b"my own work")
            refuses(lambda: folder.prepare(wanted), text.UPDATE_CHECKOUT)
            git(mine, "checkout", "-q", "--", ".")
            git(mine, "switch", "-qc", "work")
            refuses(lambda: folder.prepare(wanted), text.UPDATE_CHECKOUT)
            git(mine, "switch", "-q", "main")
            refuses(lambda: folder.prepare(U.Release("99.2.0", "x", "y")), text.UPDATE_ODD)
            folder.prepare(wanted)
            there_before = there(mine / "windows")
            assert git(mine, "status", "--porcelain") == "" and U.version_of_folder(mine / "windows") == OLD
            (mine / "windows" / "README.md").write_bytes(b"begun meanwhile")
            assert not folder.install() and (mine / "windows" / "README.md").read_bytes() == b"begun meanwhile"
            git(mine, "checkout", "-q", "--", ".")
            assert folder.install() and U.version_of_folder(mine / "windows") == NEW
            assert git(mine, "rev-parse", "HEAD") == git(origin, "rev-parse", "HEAD") and git(mine, "status", "--porcelain") == ""
            assert not folder.new.exists() and folder.starts() and folder.starts() and folder.starts() is False, "it goes back, too"
            assert U.version_of_folder(mine / "windows") == OLD and git(mine, "status", "--porcelain") == "" and there(mine / "windows") == there_before
            assert folder.is_refused(NEW) and folder.starts()
            # A file git cannot replace: halfway there is turned back.
            folder.prepare(wanted)
            theirs = (mine / "windows" / "README.md")
            real_sleep, U.time.sleep = U.time.sleep, lambda s: None
            try:
                with open(theirs, "rb"), open(mine / "windows" / "release.txt", "rb"):
                    assert not folder.install()
                assert there(mine / "windows") == there_before and git(mine, "status", "--porcelain") == "" and not folder.trial.exists()
                folder.prepare(wanted)
                with open(mine / "windows" / "hmu" / "app.py", "rb"):
                    assert not folder.install()
                assert there(mine / "windows") == there_before
            finally:
                U.time.sleep = real_sleep
            folder.prepare(wanted)
            assert folder.install() and folder.starts()
            folder.proved()
            assert folder.starts() and not folder.trial.exists() and git(mine, "status", "--porcelain") == ""
            # Commits of one's own: git would have to merge.
            git(mine, "commit", "-q", "--allow-empty", "-m", "mine")
            put(origin / "windows", {"more.txt": b"1"})
            git(origin, "add", ".")
            git(origin, "commit", "-qm", "three")
            refuses(lambda: folder.prepare(wanted), text.UPDATE_CHECKOUT)
        finally:
            U.REPOSITORY = real


def test_store():
    """When it is got, when it goes in, and what the switch does."""
    s = T.Store.__new__(T.Store)
    T.QObject.__init__(s)
    waiting, calls, looking = [], [], [True]
    s.settings = type("Settings", (), {"autoUpdate": True})()
    s.quitting, s.update, s.update_note, s.updating, s._release, s._asked_for, s._checking = False, None, None, None, None, False, False
    s.may_restart, s.restart = (lambda: not looking[0]), (lambda: calls.append("restart"))

    def background(work, done):
        try:
            value, error = work(), None
        except P.Problem as e:
            value, error = None, e
        done(value, error)
    s.background = background
    found, refused, problem = [U.Release(NEW, "z", "s")], [False], [None]

    class Folder:
        def held(self, version): return text.UPDATE_STUCK if refused[0] else None

        def prepare(self, release):
            calls.append("get")
            if problem[0]:
                raise problem[0]
    real = U.latest, U.Folder, U.hand_over, T.QTimer, T.webbrowser.open
    U.latest, U.Folder, U.hand_over = lambda: found[0], Folder, lambda version: calls.append("hand over")
    T.QTimer = type("QTimer", (), {"singleShot": staticmethod(lambda ms, call: waiting.append(call))})
    T.webbrowser.open = lambda url: calls.append(url)

    def again(auto=True):
        s.updating = s.update = s._release = None
        s.settings.autoUpdate, looking[0] = auto, True
        calls.clear(), waiting.clear()
    try:
        s.check_update()
        assert calls == ["get"] and s.updating == "ready" and len(waiting) == 1
        s.check_update(True)
        assert calls == ["get"], "once is enough"
        waiting.pop()()
        assert calls == ["get"] and len(waiting) == 1, "someone is looking"
        looking[0] = False
        waiting.pop()()
        assert calls == ["get", "hand over", "restart"]

        again()
        s.check_update()
        s.settings.autoUpdate = False
        waiting.pop()()
        assert calls == ["get"] and not s.updating and s.update == NEW, "switched off while it waited"

        again(auto=False)
        s.check_update()
        assert not calls and s.update == NEW and not s.updating, "only told"
        s.install_update()
        assert calls == ["get", "hand over", "restart"], "the button does not wait"

        again()
        refused[0] = True
        s.check_update()
        assert not calls and s.update == NEW and text.message(text.UPDATE_STUCK) in s.update_note, "did not start here before"
        s.install_update()
        assert calls == ["get", "hand over", "restart"], "but the button does it"
        again()
        jobs, s.background = [], lambda work, done: jobs.append((work, done))
        s.check_update()
        s.check_update(True)
        assert len(jobs) == 1, "one at a time"
        s.background = background
        jobs[0][1](found[0], None)
        refused[0] = False
        problem[0] = P.Problem("failing", text.UPDATE_ODD)
        s.check_update()
        assert calls == ["get"] and not s.updating and text.message(text.UPDATE_ODD) in s.update_note
        problem[0] = None

        again()
        found[0] = U.Release(NEW)
        s.check_update()
        s.install_update()
        assert calls == [P.GUIDE], "only the number is known"
        again()
        found[0] = U.Release(OLD, "z", "s")
        s.check_update()
        assert not calls and s.update is None
    finally:
        U.latest, U.Folder, U.hand_over, T.QTimer, T.webbrowser.open = real
    for name in ("UPDATE_ODD", "UPDATE_BROKEN", "UPDATE_STUCK", "UPDATE_FOLDER", "UPDATE_CHECKOUT"):
        korean, text.KOREAN = text.KOREAN, True
        assert text.message(getattr(text, name)) != getattr(text, name)
        text.KOREAN = korean


if __name__ == "__main__":
    http = P._http
    for name, test in list(globals().items()):
        if name.startswith("test_") and (len(sys.argv) < 2 or name[5:] in sys.argv[1:]):
            test()
            P._http = http
            print("ok", name[5:], flush=True)
