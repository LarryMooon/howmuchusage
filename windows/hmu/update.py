"""UpdateController.swift, AppUpdater.swift: keeps the app current.

`latest.json` names a zip and its SHA-256. The zip is unpacked beside the app,
tried out there, and put in place by a helper once the app has quit. The version
before stays until the new one has run for a while; one that does not start is
taken back and not installed again. A git checkout is moved forward by git
instead, and only when nothing in it was changed.

What runs around a restart needs nothing but Python itself."""
import hashlib
import io
import json
import os
import re
import shutil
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
        self.new, self.old, self.trial, self.refused = (self.work / n for n in ("new", "old", "trial.json", "refused.json"))

    @property
    def checkout(self): return (self.root.parent / ".git").exists()

    def _read(self, path):
        try:
            found = json.loads(path.read_text("utf-8"))
            return found if isinstance(found, dict) else {}
        except (OSError, ValueError):
            return {}

    def _write(self, path, value):
        path.parent.mkdir(exist_ok=True)
        new = path.with_suffix(".tmp")
        new.write_text(json.dumps(value), "utf-8")
        os.replace(new, path)

    def is_refused(self, version): return self._read(self.refused).get("version") == version

    # Getting it

    def prepare(self, release):
        """Leaves a version that was tried out in `new`. Not on the main thread."""
        from . import providers, text
        try:
            if self.checkout:
                files = self._from_git(release)
            else:
                status, data, _ = providers._http(providers.DOWNLOADS + release.zip, {})
                if status != 200:
                    raise _problem(f"HTTP {status}")
                if hashlib.sha256(data).hexdigest() != release.sha256:
                    raise _problem(text.UPDATE_ODD)
                files = unpack(data)
            if version_of(files) != release.version:
                raise _problem(text.UPDATE_ODD)
            if self.new.exists():
                shutil.rmtree(self.new)
            for name, data in files.items():
                path = self.new / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)
        except OSError:
            raise _problem(text.UPDATE_FOLDER) from None
        if not works(self.new):
            self._write(self.refused, {"version": release.version})
            raise _problem(text.UPDATE_BROKEN)

    def _git(self, *args):
        git = shutil.which("git")
        if not git:
            raise OSError("no git")
        env = {**os.environ, "GIT_TERMINAL_PROMPT": "0"}
        done = subprocess.run([git, "-C", str(self.root.parent), *args], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env, creationflags=QUIET, timeout=180)
        if done.returncode:
            raise OSError(f"git {args[0]}")
        return done.stdout

    def _from_git(self, release):
        """What main has now. Someone's own work is left alone."""
        from . import text
        try:
            if self._git("branch", "--show-current").strip() != b"main" or self._git("status", "--porcelain").strip():
                raise _problem(text.UPDATE_CHECKOUT)
            self._git("fetch", "--quiet", REPOSITORY, "main")
            commit = self._git("rev-parse", "FETCH_HEAD").strip().decode()
            self._git("merge-base", "--is-ancestor", "HEAD", commit)
            files = unpack(self._git("archive", "--format=zip", commit, "windows"), "windows/")
        except (OSError, subprocess.SubprocessError):
            raise _problem(text.UPDATE_CHECKOUT) from None
        self._write(self.work / "commit.json", {"commit": commit})
        return files

    # Putting it in place, with the app gone

    def install(self):
        """True when the new version is there; otherwise all is as it was."""
        version = version_of_folder(self.new)
        if not version:
            return False
        if self.checkout:
            try:
                if self._git("branch", "--show-current").strip() != b"main" or self._git("status", "--porcelain").strip():
                    return False
                self._git("merge", "--ff-only", "--quiet", self._read(self.work / "commit.json")["commit"])
            except (OSError, KeyError, subprocess.SubprocessError):
                return False
            shutil.rmtree(self.work, ignore_errors=True)
            return True
        moved = []
        try:
            if self.old.exists():
                shutil.rmtree(self.old)
            self.old.mkdir()
            # Before the first move: a power cut leaves a way back.
            self._write(self.trial, {"version": version, "starts": 0, "whole": False})
            # The folder first; the start file is only ever replaced, never
            # away, and brings the folder back if it finds it missing.
            for item in sorted(self.new.iterdir(), key=lambda p: (p.is_file(), p.name)):
                here, there = self.root / item.name, self.old / item.name
                if here.is_dir():
                    moved.append(item.name)
                    _move(here, there)
                elif here.exists():
                    shutil.copy2(here, there)
                    moved.append(item.name)
                else:
                    moved.append(item.name)
                _move(item, here)
            self._write(self.trial, {"version": version, "starts": 0, "whole": True})
            shutil.rmtree(self.new, ignore_errors=True)
            return True
        except OSError:
            self._restore(moved)
            self.trial.unlink(missing_ok=True)
            return False

    def _restore(self, names):
        for name in names:
            here, there = self.root / name, self.old / name
            if there.is_dir():
                if here.exists():
                    shutil.rmtree(self.work / "bad", ignore_errors=True)
                    _move(here, self.work / "bad")
                _move(there, here)
            elif there.exists():
                _move(there, here)
        shutil.rmtree(self.work / "bad", ignore_errors=True)

    # The first runs of a new version

    def starts(self):
        """Counts the starts of a version that has not proved itself. False: it
        failed twice, or came only half, and the one before is back."""
        trial = self._read(self.trial)
        if not trial:
            return True
        if not trial.get("whole"):
            self.trial.unlink(missing_ok=True)
            self._restore([p.name for p in self.old.iterdir()] if self.old.is_dir() else [])
            self.proved()
            return False
        if trial.get("starts", 0) >= 2:
            return not self.take_back()
        self._write(self.trial, {**trial, "starts": trial.get("starts", 0) + 1})
        return True

    def take_back(self):
        trial = self._read(self.trial)
        if not trial or not (self.old / "hmu").is_dir():
            return False
        self._write(self.refused, {"version": trial.get("version")})
        self.trial.unlink(missing_ok=True)
        self._restore([p.name for p in self.old.iterdir()])
        shutil.rmtree(self.old, ignore_errors=True)
        return True

    def proved(self):
        """It runs. The version before can go."""
        self.trial.unlink(missing_ok=True)
        for left in (self.old, self.work / "bad"):
            shutil.rmtree(left, ignore_errors=True)


def _move(a, b):
    """A virus scanner or the search index may be looking at it right now."""
    for tries in range(20):
        try:
            return os.replace(a, b)
        except PermissionError:
            if tries == 19:
                raise
            time.sleep(0.15)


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
    """Starts it without a window: does everything load, and is it drawn?"""
    env = {**os.environ, "PYTHONDONTWRITEBYTECODE": "1", "QT_QPA_PLATFORM": "offscreen"}
    try:
        return subprocess.run([python(), str(folder / START), "--check"], cwd=str(folder), env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=QUIET, timeout=90).returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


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


def hand_over(root=ROOT):
    """Starts the helper that waits for this process to end."""
    launch(root, "--install", str(os.getpid()))


def helper(pid, root=ROOT):
    """Between two runs of the app. It stands in for the app meanwhile, so that
    nobody starts one in the middle."""
    import ctypes
    if not wait_for_end(pid):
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
