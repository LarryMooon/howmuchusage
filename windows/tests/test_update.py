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
    P._http = lambda url, headers, body=None: (status, data, None) if url == f"{P.DOWNLOADS}Howmuchusage-{NEW}-windows.zip" else (404, b"", None)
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


def installed(root, folder, files=None):
    """As after a download that was tried out."""
    if folder.new.exists():
        shutil.rmtree(folder.new)
    put(folder.new, files or newer())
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
                seen.append(Path(b).name)
                if Path(b).name == "README.md" and Path(b).parent == root and len([n for n in seen if n == "README.md"]) <= 20:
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


def test_power_cut():
    """Stopped at every single step; the next start always finds an app that
    is all old or all new."""
    steps, at = 0, 0
    while True:
        done = []

        def run(root, folder):
            replace, left = os.replace, [at]

            def cut(a, b):
                if left[0] == 0:
                    raise KeyboardInterrupt
                left[0] -= 1
                return replace(a, b)
            os.replace = cut
            try:
                done.append(installed(root, folder))
            except KeyboardInterrupt:
                pass
            finally:
                os.replace = replace
            # The start file is always there; it brings back a missing folder.
            source = (root / U.START).read_text("utf-8")
            space = {"__name__": "start", "__file__": str(root / U.START)}
            path = list(sys.path)
            exec(compile(source, "start", "exec"), space)
            sys.path[:] = path
            space["time"] = type("time", (), {"sleep": staticmethod(lambda s: None)})
            space["mend"]()
            for _ in range(3):
                if folder.starts():
                    break
            found = there(root)
            assert found == ({**newer(), "mine.txt": b"kept"} if done else {**NOW, "mine.txt": b"kept"}), (at, sorted(set(found) ^ set(NOW)))
        with_app(run)
        steps += 1
        if done:
            assert done == [True] and steps > 8
            return
        at += 1


def test_checkout():
    """A git folder goes forward with git, unless someone works in it."""
    if not shutil.which("git"):
        return print("   no git here")
    who = ("-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false")

    def git(at, *args): return subprocess.run(["git", "-C", str(at), *who, *args], check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.decode().strip()
    real = U.REPOSITORY
    with tempfile.TemporaryDirectory() as t:
        origin, mine = Path(t) / "origin", Path(t) / "mine"
        put(origin / "windows", {**NOW, ".gitignore": b"__pycache__/\n.update/\n"})
        git(t, "init", "-q", "-b", "main", str(origin))
        git(origin, "add", ".")
        git(origin, "commit", "-qm", "one")
        git(t, "clone", "-q", str(origin), str(mine))
        put(origin / "windows", newer())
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
            assert git(mine, "status", "--porcelain") == "" and U.version_of_folder(mine / "windows") == OLD
            (mine / "windows" / "README.md").write_bytes(b"begun meanwhile")
            assert not folder.install() and (mine / "windows" / "README.md").read_bytes() == b"begun meanwhile"
            git(mine, "checkout", "-q", "--", ".")
            assert folder.install() and U.version_of_folder(mine / "windows") == NEW
            assert git(mine, "rev-parse", "HEAD") == git(origin, "rev-parse", "HEAD") and git(mine, "status", "--porcelain") == ""
            assert folder.starts() and not folder.work.exists()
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
    s.quitting, s.update, s.update_note, s.updating, s._release, s._asked_for = False, None, None, None, None, False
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
        def is_refused(self, version): return refused[0]

        def prepare(self, release):
            calls.append("get")
            if problem[0]:
                raise problem[0]
    real = U.latest, U.Folder, U.hand_over, T.QTimer, T.webbrowser.open
    U.latest, U.Folder, U.hand_over = lambda: found[0], Folder, lambda: calls.append("hand over")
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
        assert not calls and s.update == NEW, "did not start here before"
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
    for name in ("UPDATE_ODD", "UPDATE_BROKEN", "UPDATE_FOLDER", "UPDATE_CHECKOUT"):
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
