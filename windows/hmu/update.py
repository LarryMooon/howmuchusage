"""UpdateController.swift, AppUpdater.swift: keeps the app current.

`latest.json` names a zip and its SHA-256. The zip is unpacked beside the app,
tried out there, and put in place by a helper once the app has quit. The version
before stays until the new one has run for a while; one that does not start is
taken back and not installed again. A git checkout is moved forward by git
instead, and only when nothing in it was changed.

An installed updater cannot be mended from afar, so every step may fail or be
cut off, and none may be tried over and over.

What runs around a restart needs nothing but Python itself."""
import hashlib
import io
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import time
import zipfile
from pathlib import Path, PurePosixPath
from typing import NamedTuple, Optional

ROOT = Path(__file__).resolve().parent.parent
REPOSITORY = "https://github.com/LarryMooon/howmuchusage.git"
START = "howmuchusage.pyw"
MOST_BYTES, MOST_FILES = 30_000_000, 1000
QUIET = getattr(subprocess, "CREATE_NO_WINDOW", 0)


class Release(NamedTuple):
    version: str
    zip: Optional[str] = None  # None: only the number is known
    sha256: Optional[str] = None


def _problem(message):
    from .providers import Problem
    return Problem("failing", message)


def parse(data):
    """Only a plain zip name and a real SHA-256 are accepted, so a manifest can
    never point elsewhere or skip the checksum. None: not understood."""
    try:
        d = json.loads(data)
        version, name, sha = d["version"], d.get("zip"), d.get("sha256")
        if not re.fullmatch(r"\d{1,6}(\.\d{1,6}){1,3}", version, re.ASCII):
            return None
        if name is None and sha is None:
            return Release(version)
        if name == f"Howmuchusage-{version}-windows.zip" and re.fullmatch(r"[0-9a-f]{64}", sha):
            return Release(version, name, sha)
    except (ValueError, KeyError, TypeError, AttributeError):
        pass
    return None


def latest():
    """None while nothing has been published there."""
    from . import providers, text
    status, data, _ = providers._http(providers.MANIFEST, {})
    if status == 404:
        return None
    if status != 200:
        raise _problem(f"HTTP {status}")
    found = parse(data)
    if not found:
        raise _problem(text.UPDATE_ODD)
    return found


class Folder:
    """The app's own folder, and `.update` inside it: on the same disk, so that
    moving is one step."""

    def __init__(self, root=ROOT):
        self.root = Path(root)
        self.work = self.root / ".update"
        self.new, self.old, self.bad = (self.work / n for n in ("new", "old", "bad"))
        self.ready, self.trial, self.refused, self.tried = (self.work / f"{n}.json" for n in ("ready", "trial", "refused", "tried"))

    @property
    def checkout(self): return (self.root.parent / ".git").exists()

    def _read(self, path):
        try:
            found = json.loads(path.read_text("utf-8"))
            return found if isinstance(found, dict) else {}
        except (OSError, ValueError):
            return {}

    def _write(self, path, value):
        new = path.with_suffix(".tmp")
        _save(new, json.dumps(value).encode())
        _move(new, path)

    def _trial(self):
        """None: no version is on trial. One that cannot be read is half done."""
        if not self.trial.exists():
            return None
        return self._read(self.trial) or {"whole": False}

    # What not to try again by itself

    def is_refused(self, version): return self._read(self.refused).get("version") == version

    def note_try(self, version):
        """Before the app quits for it: an update that never arrives must not
        make the app start again every minute."""
        last = self._read(self.tried)
        self._write(self.tried, {"version": version, "at": time.time(), "tries": last.get("tries", 0) + 1 if last.get("version") == version else 1})

    def held(self, version):
        """Why this version waits for the button, or None."""
        from . import text
        if self.is_refused(version):
            return text.UPDATE_BROKEN
        last = self._read(self.tried)
        if last.get("version") == version and (last.get("tries", 0) >= 3 or 0 <= time.time() - last.get("at", 0) < 86400):
            return text.UPDATE_STUCK
        return None

    # Getting it

    def prepare(self, release):
        """Leaves a version that was tried out in `new`. Not on the main thread."""
        from . import providers, text
        try:
            self.ready.unlink(missing_ok=True)
            commit = None
            if self.checkout:
                commit, files = self._from_git()
            else:
                status, data, _ = providers._http(providers.DOWNLOADS + release.zip, {}, most=MOST_BYTES)
                if status != 200:
                    raise _problem(f"HTTP {status}")
                if hashlib.sha256(data).hexdigest() != release.sha256:
                    raise _problem(text.UPDATE_ODD)
                files = unpack(data)
            if version_of(files) != release.version:
                raise _problem(text.UPDATE_ODD)
            _remove(self.new)
            for name, data in files.items():
                _save(self.new / name, data)
            tried = works(self.new)
            if tried is False:
                self._write(self.refused, {"version": release.version})
            if not tried:
                raise _problem(text.UPDATE_BROKEN)
            self._write(self.ready, {"version": release.version, "commit": commit, "files": {n: hashlib.sha256(d).hexdigest() for n, d in files.items()}})
        except OSError:
            raise _problem(text.UPDATE_FOLDER) from None

    def _git(self, *args, given=b""):
        git = shutil.which("git")
        if not git:
            raise OSError("no git")
        env = {**os.environ, "GIT_TERMINAL_PROMPT": "0"}
        try:
            done = subprocess.run([git, "-C", str(self.root.parent), *args], input=given, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env, creationflags=QUIET, timeout=180)
        except subprocess.SubprocessError:
            raise OSError(f"git {args[0]}") from None
        if done.returncode:
            raise OSError(f"git {args[0]}")
        return done.stdout

    def _untouched(self): return self._git("branch", "--show-current").strip() == b"main" and not self._git("status", "--porcelain").strip()
    def _head(self): return self._git("rev-parse", "HEAD").strip().decode()

    def _from_git(self):
        """What main has now. Someone's own work is left alone."""
        from . import text
        try:
            if not self._untouched():
                raise OSError("own work")
            self._git("fetch", "--quiet", REPOSITORY, "main")
            commit = self._git("rev-parse", "FETCH_HEAD").strip().decode()
            self._git("merge-base", "--is-ancestor", "HEAD", commit)
            return commit, unpack(self._git("archive", "--format=zip", commit, "windows"), "windows/")
        except OSError:
            raise _problem(text.UPDATE_CHECKOUT) from None

    # Putting it in place, with the app gone

    def install(self):
        """True when the new version is there; otherwise all is as it was, or
        will be at the next start."""
        ready = self._read(self.ready)
        try:
            files = ready["files"]
            if START not in files or any(hashlib.sha256((self.new / n).read_bytes()).hexdigest() != sha for n, sha in files.items()):
                return False
            # What an earlier update left is no way back for this one.
            self.trial.unlink(missing_ok=True)
            _remove(self.old)
            self.old.mkdir()
        except (OSError, KeyError):
            return False
        done = self._forward(ready) if self.checkout else self._swap(ready)
        if done:
            self.ready.unlink(missing_ok=True)
            _remove(self.new, False)
        return done

    def _swap(self, ready):
        trial = {"version": ready["version"], "starts": 0, "whole": False}
        try:
            # Before the first move: a power cut leaves a way back.
            self._write(self.trial, trial)
            # The folder first; the start file is only ever replaced, never
            # away, and brings the folder back if it finds it missing.
            for item in sorted(self.new.iterdir(), key=lambda p: (p.is_file(), p.name)):
                here, there = self.root / item.name, self.old / item.name
                if here.is_dir():
                    _move(here, there)
                elif here.exists():
                    spare = self.work / "spare.tmp"  # whole before it counts
                    _save(spare, here.read_bytes())
                    _move(spare, there)
                _move(item, here)
            self._write(self.trial, {**trial, "whole": True})
            return True
        except OSError:
            try:
                self._restore()
            except OSError:
                pass  # the next start does it
            return False

    def _restore(self):
        """Can be stopped anywhere and done again: what is back has left `old`."""
        failed = None
        for there in sorted(self.old.iterdir(), key=lambda p: (p.is_file(), p.name)) if self.old.is_dir() else ():
            here = self.root / there.name
            try:
                if there.is_dir() and here.exists():
                    _remove(self.bad)
                    _move(here, self.bad)
                _move(there, here)
            except OSError as e:
                failed = e
        if failed:
            raise failed
        self.trial.unlink(missing_ok=True)
        _remove(self.old, False)
        _remove(self.bad, False)

    # The same for a git checkout

    def _forward(self, ready):
        trial = None
        try:
            # Windows moves no folder with an open file in it, and git would
            # stop halfway there.
            _move(self.root / "hmu", self.old / "hmu")
            _move(self.old / "hmu", self.root / "hmu")
            if not self._untouched():
                return False
            trial = {"version": ready["version"], "starts": 0, "whole": False, "before": self._head(), "commit": ready["commit"]}
            self._write(self.trial, trial)
            self._git("merge", "--ff-only", "--quiet", ready["commit"])
            self._write(self.trial, {**trial, "whole": True})
            return True
        except OSError:
            if trial and self._git_back(trial):
                self.trial.unlink(missing_ok=True)
            return False

    def _git_back(self, trial):
        """To the commit before, if nobody has gone on from there. Files that
        someone changed stay as they are."""
        try:
            before, commit, head = trial["before"], trial["commit"], self._head()
            if head == commit:
                self._git("reset", "--quiet", "--keep", before)
            elif head == before:
                self._undo(before, commit)
            else:
                return False
            return True
        except OSError:
            return False

    def _undo(self, before, commit):
        """After a merge that stopped halfway: only files that are exactly what
        the merge wrote are turned back."""
        def tree(of): return {line.split(b"\t", 1)[1]: line.split()[2] for line in self._git("ls-tree", "-r", "-z", of).split(b"\0") if line}
        was, wanted, top = tree(before), tree(commit), self.root.parent
        changed = [n for n in {*was, *wanted} if was.get(n) != wanted.get(n)]
        here = [n for n in changed if (top / os.fsdecode(n)).is_file()]
        now = dict(zip(here, self._git("hash-object", "--stdin-paths", given=b"\n".join(here) + b"\n").split())) if here else {}
        written = [n for n in changed if now.get(n) == wanted.get(n)]
        for name in written:
            if name not in was:
                (top / os.fsdecode(name)).unlink(missing_ok=True)
        back = [n for n in written if n in was]
        if back:
            self._git("checkout", "--quiet", "HEAD", "--pathspec-from-file=-", "--pathspec-file-nul", given=b"\0".join(b":(top,literal)" + n for n in back))

    # The first runs of a new version

    def starts(self):
        """Counts the starts of a version that has not proved itself. False: it
        failed twice, or came only half, and the one before is back."""
        trial = self._trial()
        if not trial:
            return True
        if "before" in trial and self._head() not in (trial["before"], trial["commit"]):
            self.trial.unlink(missing_ok=True)  # someone went on by hand
            return True
        if not trial.get("whole"):
            if "before" not in trial:
                self._restore()
            elif self._git_back(trial):
                self.trial.unlink(missing_ok=True)
            else:
                return True
            return False
        if trial.get("starts", 0) >= 2:
            return not self.take_back()
        self._write(self.trial, {**trial, "starts": trial.get("starts", 0) + 1})
        return True

    def take_back(self):
        """Until all is back the trial stays, so that the next start goes on."""
        trial = self._trial()
        if not trial or "before" not in trial and not (self.old / "hmu").is_dir():
            return False
        self._write(self.refused, {"version": trial.get("version")})
        if "before" in trial:
            if not self._git_back(trial):
                return False
            self.trial.unlink(missing_ok=True)
        else:
            self._write(self.trial, {**trial, "whole": False})
            self._restore()
        return True

    def proved(self):
        """It runs. The version before can go."""
        if (self._trial() or {"whole": True}).get("whole"):
            self.trial.unlink(missing_ok=True)
            _remove(self.old, False)
            _remove(self.bad, False)


def _save(path, data):
    """On the disk itself when this returns, should the power go."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())


def _move(a, b):
    """A virus scanner or the search index may be looking at it right now."""
    for tries in range(20):
        try:
            if b.is_file():
                os.chmod(b, stat.S_IREAD | stat.S_IWRITE)  # a read-only file is not replaced
            return os.replace(a, b)
        except PermissionError:
            if tries == 19:
                raise
            time.sleep(0.15)


def _remove(folder, must=True):
    if folder.exists():
        for path in folder.rglob("*"):
            try:
                os.chmod(path, stat.S_IREAD | stat.S_IWRITE)
            except OSError:
                pass
        shutil.rmtree(folder, ignore_errors=not must)


def unpack(data, prefix=""):
    """{name: bytes}. Names that lead out of the folder, or anywhere special,
    are refused, and so is a zip that is no app."""
    from . import text
    files, size = {}, 0
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            for info in z.infolist():
                if info.is_dir() or not info.filename.startswith(prefix):
                    continue
                name = info.filename[len(prefix):]
                parts = PurePosixPath(name).parts
                if not name or name.startswith("/") or "/".join(parts) != name or re.search(r'[\\:*?"<>|\x00-\x1f]', name) or any(p.startswith(".") and len(parts) > 1 or p != p.rstrip(". ") for p in parts):
                    raise ValueError(name)
                size += info.file_size
                if size > MOST_BYTES or len(files) >= MOST_FILES:
                    raise ValueError("too big")
                files[name] = z.read(info)
    except (ValueError, zipfile.BadZipFile, RuntimeError, NotImplementedError, EOFError):
        raise _problem(text.UPDATE_ODD) from None
    if START not in files or "hmu/update.py" not in files:
        raise _problem(text.UPDATE_ODD)
    return {n: d for n, d in files.items() if not n.startswith((".", "tests/"))}


def _version(source):
    found = re.search(rb'^VERSION = "([0-9.]+)"', source, re.M)
    return found.group(1).decode() if found else None


def version_of(files): return _version(files.get("hmu/providers.py", b""))


def version_of_folder(folder):
    try:
        return _version((folder / "hmu" / "providers.py").read_bytes())
    except OSError:
        return None


def python():
    beside = Path(sys.executable).with_name("pythonw.exe")
    return str(beside if beside.exists() else sys.executable)


def works(folder):
    """Starts it without a window: does everything load, and is it drawn?
    None: it could not be found out, which says nothing against it."""
    env = {**os.environ, "PYTHONDONTWRITEBYTECODE": "1", "QT_QPA_PLATFORM": "offscreen"}
    try:
        return subprocess.run([python(), str(folder / START), "--check"], cwd=str(folder), env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=QUIET, timeout=90).returncode == 0
    except (OSError, subprocess.SubprocessError):
        return None


def launch(root, *args):
    subprocess.Popen([python(), str(Path(root) / START), *args], cwd=str(root), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, close_fds=True)


def wait_for_end(pid, seconds=40):
    import ctypes
    kernel = ctypes.WinDLL("kernel32")
    kernel.OpenProcess.restype = ctypes.c_void_p
    process = kernel.OpenProcess(0x100000, False, int(pid))
    if not process:
        return True  # gone already
    ended = kernel.WaitForSingleObject(ctypes.c_void_p(process), int(seconds * 1000)) == 0
    kernel.CloseHandle(ctypes.c_void_p(process))
    return ended


def hand_over(version, root=ROOT):
    """Starts the helper that waits for this process to end."""
    Folder(root).note_try(version)
    launch(root, "--install", str(os.getpid()))


def helper(pid, root=ROOT):
    """Between two runs of the app. It stands in for the app meanwhile, so that
    nobody starts one in the middle."""
    import ctypes
    if not wait_for_end(pid, 600):
        return
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateMutexW.restype = ctypes.c_void_p
    mutex = kernel.CreateMutexW(None, False, "HowmuchusageWindows")
    if ctypes.get_last_error() == 183:
        return  # started again already
    try:
        Folder(root).install()
    finally:
        kernel.CloseHandle(ctypes.c_void_p(mutex))
        launch(root)
