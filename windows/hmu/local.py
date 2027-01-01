"""What runs on this PC: sessions and subagents, how busy they are, the Codex
logs and the optional Claude Code statusline hint. Names, folders, states and
counts only, never what was said."""
import ctypes
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from datetime import datetime, timedelta
from pathlib import Path

from . import models
from .house import Child, Session

HOME = Path.home()
CLAUDE = HOME / ".claude"
CODEX_SESSIONS = HOME / ".codex" / "sessions"
SUPPORT = Path(os.environ.get("LOCALAPPDATA") or HOME) / "Howmuchusage"
QUIET, LINGERING = 900, 3600
NO_WINDOW = 0x08000000


def alive(pid):
    kernel = ctypes.windll.kernel32
    kernel.OpenProcess.restype = ctypes.c_void_p
    handle = kernel.OpenProcess(0x1000, False, int(pid))
    if not handle:
        return False
    code = ctypes.c_ulong()
    kernel.GetExitCodeProcess(ctypes.c_void_p(handle), ctypes.byref(code))
    kernel.CloseHandle(ctypes.c_void_p(handle))
    return code.value == 259


def walk(root, suffix, since):
    """(path, stat) of files written since then, however deep."""
    stack = [str(root)]
    while stack:
        try:
            entries = list(os.scandir(stack.pop()))
        except OSError:
            continue
        for e in entries:
            try:
                if e.is_symlink() or e.name.startswith("."):
                    continue
                if e.is_dir():
                    stack.append(e.path)
                elif e.name.endswith(suffix):
                    # os.stat: a folder listing can lag behind a file being written.
                    s = os.stat(e.path)
                    if s.st_mtime >= since:
                        yield e.path, s
            except OSError:
                continue


class CodexLogs:
    """The logs written lately. They lie in folders by day and only ever add
    up, so all of them are looked through about once a minute, for old sessions
    taken up again; in between only those known to be in use and the folders of
    today and yesterday."""
    EVERY, KEPT = 50, LINGERING

    def __init__(self, root):
        self.root, self.known, self.full, self.lock = Path(root), {}, None, threading.Lock()

    def since(self, start, now):
        """[(path, stat)] of files written since then, an hour back at most."""
        with self.lock:
            oldest = now - self.KEPT
            if self.full is None or not 0 <= now - self.full < self.EVERY:
                self.known, self.full = dict(walk(self.root, ".jsonl", oldest)), now
            else:
                for path in list(self.known):
                    try:
                        self.known[path] = os.stat(path)
                    except OSError:
                        del self.known[path]
                for days in (0, 1):
                    folder = self.root / (datetime.fromtimestamp(now) - timedelta(days=days)).strftime("%Y/%m/%d")
                    self.known.update(walk(folder, ".jsonl", oldest))
            return [(path, stat) for path, stat in self.known.items() if stat.st_mtime >= max(start, oldest)]


_indexes = {}


def codex_index(root):
    """One for everybody who asks about the same folder."""
    return _indexes.setdefault(str(root), CodexLogs(root))


def tail(path, size):
    """The end of a file, and whether it starts in the middle."""
    with open(path, "rb") as f:
        total = f.seek(0, 2)
        f.seek(max(0, total - size))
        return f.read(), total > size


def _folder(path):
    if not path or path == "/" or os.path.normcase(os.path.normpath(path)) == os.path.normcase(str(HOME)):
        return ""
    return re.split(r"[\\/]", path.rstrip("\\/"))[-1]


def _first(*names): return next((n.strip() for n in names if isinstance(n, str) and n.strip()), "")


class SessionScanner:
    def __init__(self, claude=CLAUDE, codex=CODEX_SESSIONS, is_alive=alive):
        self.claude_home, self.codex_root, self.is_alive = Path(claude), Path(codex), is_alive
        self.heads = {}

    def scan(self, now=None):
        now = now or time.time()
        return self._claude(now) + self._codex(now)

    # Claude Code: one status file per running process

    def _claude(self, now):
        out, seen = [], set()
        try:
            # The files beside them hold keys; only the .json ones are opened.
            files = sorted(p for p in (self.claude_home / "sessions").iterdir() if p.suffix == ".json")
        except OSError:
            return out
        for path in files:
            try:
                s = json.loads(path.read_text("utf-8"))
                id, pid = s["sessionId"], int(s["pid"])
                if not isinstance(id, str) or id in seen or not self.is_alive(pid):
                    continue
            except (OSError, ValueError, KeyError, TypeError):
                continue
            seen.add(id)
            project, children = _folder(s.get("cwd")), self._subagents(s, id, now)
            status = s.get("status")
            state = "waiting" if s.get("waitingFor") is not None or status == "waiting" else \
                "resting" if status is None or (status == "idle" and not children) else "working"
            out.append(Session(id, "claude", _first(s.get("name"), project, "Claude"), project, state, children))
        return out

    def _subagents(self, s, id, now):
        projects = self.claude_home / "projects"
        root = projects / re.sub(r"[^A-Za-z0-9]", "-", s.get("cwd") or "") / id / "subagents"
        if not root.exists():
            # The session may have started in another folder.
            try:
                root = next(p for p in (d / id / "subagents" for d in projects.iterdir()) if p.exists())
            except (OSError, StopIteration):
                return []
        started, found = (models.number(s.get("startedAt")) or 0) / 1000, []
        # Left-over logs of interrupted agents never say "finished", but they
        # are older than this process or long quiet.
        for log, stat in walk(root, ".jsonl", max(started, now - QUIET)):
            about = Path(log[:-6] + ".meta.json")
            try:
                info, born = json.loads(about.read_text("utf-8")), about.stat()
                if info.get("finished") is True:
                    continue
            except (OSError, ValueError, AttributeError):
                continue
            name = os.path.basename(log)[:-6]
            found.append((getattr(born, "st_birthtime", born.st_ctime), name, _first(info.get("description"), info.get("agentType"), "Subagent")))
        return [Child(name, title) for _, name, title in sorted(found)]

    # Codex: a session log that says when a turn starts and ends

    def _codex(self, now):
        sessions, children = [], {}
        scratch = os.path.normcase(os.environ.get("TEMP", "\0"))
        for path, stat in codex_index(self.codex_root).since(now - LINGERING, now):
            head = self._head(path)
            if not head:
                continue
            id, cwd, parent, nick = head
            running = stat.st_mtime >= now - QUIET and self._running(path)
            if parent:
                if running:
                    children.setdefault(parent, []).append(Child(id, nick or "Subagent"))
                continue
            # Scratch folders have no name worth showing.
            project = "" if os.path.normcase(cwd).startswith(scratch) or cwd.startswith("/tmp") else _folder(cwd)
            sessions.append(Session(id, "codex", project or "Codex", project, "working" if running else "resting"))
        for s in sessions:
            if s.id in children:
                s.children, s.state = sorted(children[s.id], key=lambda c: c.id), "working"
        return sessions

    def _head(self, path):
        if path not in self.heads:
            try:
                with open(path, "rb") as f:
                    payload = json.loads(f.readline(2_000_000))["payload"]
                source = payload.get("source")
                sub = source.get("subagent") if isinstance(source, dict) else None
                spawn = (sub.get("thread_spawn") if isinstance(sub, dict) else None) or {}
                self.heads[path] = (payload["id"], payload.get("cwd") or "", spawn.get("parent_thread_id"), payload.get("agent_nickname") or spawn.get("agent_nickname"))
            except (OSError, ValueError, KeyError, TypeError, AttributeError):
                return None
        return self.heads[path]

    @staticmethod
    def _running(path):
        # The last start or end of a turn decides. Look at the tail first; a
        # long turn may have started far back.
        for reach in (262_144, 8_388_608):
            try:
                data, cut = tail(path, reach)
            except OSError:
                return False
            start = data.rfind(b'"type":"task_started"')
            end = max(data.rfind(b'"type":"task_complete"'), data.rfind(b'"type":"turn_aborted"'))
            if start >= 0 or end >= 0:
                return start > end
            if not cut:
                return False
        return True


# How hard they work

def _count(v):
    v = models.number(v)
    return int(v) if v is not None and v >= 0 and v == int(v) else None


def _lines(path, needle):
    try:
        data, cut = tail(path, 131_072)
    except OSError:
        return
    if needle not in data:
        return
    lines = data.split(b"\n")
    for line in lines[1:] if cut else lines:
        if needle in line:
            try:
                entry = json.loads(line)
                when = models.date(entry["timestamp"])
            except (ValueError, KeyError, TypeError):
                continue
            if when is not None:
                yield entry, when


def output_tokens(provider, now, window=60, claude=CLAUDE / "projects", codex=CODEX_SESSIONS):
    """Output tokens written in the last `window` seconds."""
    start = now - window
    if provider == "antigravity":
        return 0  # its CLI tells its state instead
    if provider == "claude":
        # One count per response, sometimes logged more than once.
        largest = {}
        for path, _ in walk(claude, ".jsonl", start):
            parts = os.path.relpath(path, claude).split(os.sep)
            if len(parts) != 2 and "subagents" not in parts[2:-1]:
                continue
            for entry, when in _lines(path, b'"output_tokens"'):
                message = entry.get("message")
                usage = message.get("usage") if isinstance(message, dict) else None
                if not start <= when <= now or not isinstance(usage, dict):
                    continue
                nested = sum(_count(i.get("output_tokens")) or 0 for i in usage.get("iterations") or [] if isinstance(i, dict))
                key = message.get("id") or entry.get("uuid") or id(entry)
                largest[key] = max(largest.get(key, 0), nested or _count(usage.get("output_tokens")) or 0)
        return sum(largest.values())
    total = 0
    for path, _ in codex_index(codex).since(start, now):
        # The log keeps a running total per session; count its growth.
        previous = None
        for entry, when in _lines(path, b'"token_count"'):
            payload = entry.get("payload")
            info = payload.get("info") if isinstance(payload, dict) and payload.get("type") == "token_count" else None
            count = _count((info.get("total_token_usage") or {}).get("output_tokens")) if isinstance(info, dict) else None
            if count is None or when > now:
                continue
            if when >= start:
                if previous is not None:
                    total += max(0, count - previous)
                else:
                    total += min(count, _count((info.get("last_token_usage") or {}).get("output_tokens")) or 0)
            previous = count
    return total


def busy_level(provider, now):
    n = output_tokens(provider, now)
    return 0 if n <= 0 else 1 if n < 2000 else 2


# Codex' own logs, when its app-server is not available

def codex_logs(days, root=CODEX_SESSIONS):
    files = []
    for k in range(days):
        folder = root / (datetime.now() - timedelta(days=k)).strftime("%Y/%m/%d")
        try:
            for p in folder.iterdir():
                if p.suffix == ".jsonl":
                    files.append((p.stat().st_mtime, p))
        except OSError:
            continue
    return sorted(files, key=lambda f: f[0], reverse=True)


def codex_log_changed():
    files = codex_logs(2)
    return files[0][0] if files else None


def codex_log_snapshot():
    found = []
    for _, path in codex_logs(8)[:3]:
        try:
            data, cut = tail(path, 2_000_000)
        except OSError:
            continue
        found.append(models.parse_codex_log(data.split(b"\n", 1)[-1] if cut else data))
    return models.newest(found)


# The statusline hint

def write_atomic(path, data):
    """Whole or not at all: a half-written login or settings file would break
    Claude Code."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    new = path.with_name(path.name + f".{os.getpid()}.new")
    try:
        with open(new, "wb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        for tries in range(10):
            try:
                return os.replace(new, path)
            except PermissionError:  # another program is reading it right now
                if tries == 9:
                    raise
                time.sleep(0.05)
    finally:
        new.unlink(missing_ok=True)


class Bridge:
    """Points Claude Code's statusline at this app, which saves `rate_limits`
    and then runs whatever statusline was there before. Off by default."""
    MARK = "--statusline-bridge"

    def __init__(self, support=SUPPORT, settings=CLAUDE / "settings.json"):
        self.support, self.settings = Path(support), Path(settings)
        self.file, self.previous = self.support / "claude-statusline.json", self.support / "statusline-previous.json"

    @property
    def command(self):
        python = Path(sys.executable).with_name("python.exe")
        script = Path(__file__).resolve().parent.parent / "howmuchusage.pyw"
        # Forward slashes and quotes suit both Git Bash and cmd.
        return f'"{python.as_posix()}" "{script.as_posix()}" {self.MARK}'

    def _read(self):
        try:
            text = self.settings.read_text("utf-8-sig")
        except FileNotFoundError:
            return {}
        try:
            data = json.loads(text) if text.strip() else {}
        except ValueError:
            data = None
        if not isinstance(data, dict):
            raise ValueError(f"~/{self.settings.parent.relative_to(HOME).as_posix() if self.settings.is_relative_to(HOME) else self.settings.parent.name}/settings.json is not valid JSON; left untouched.")
        return data

    def _write(self, data): write_atomic(self.settings, (json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode("utf-8"))

    @property
    def installed(self):
        try:
            line = self._read().get("statusLine")
        except (OSError, ValueError):
            return False
        return isinstance(line, dict) and self.MARK in str(line.get("command"))

    def install(self):
        settings = self._read()
        if self.settings.exists():
            shutil.copyfile(self.settings, str(self.settings) + ".howmuchusage-backup")
        old = settings.get("statusLine") if isinstance(settings.get("statusLine"), dict) else None
        if self.MARK not in str((old or {}).get("command")):
            write_atomic(self.previous, json.dumps({"statusLine": old} if old else {}, ensure_ascii=False).encode("utf-8"))
        self._prepare()
        # Installed twice, `old` is this app's; what was there before counts.
        settings["statusLine"] = self._line(self._before() if self.MARK in str((old or {}).get("command")) else old)
        self._write(settings)

    def _prepare(self): pass

    def _line(self, old):
        line = {"type": "command", "command": self.command, "padding": (old or {}).get("padding", 0)}
        if old and "refreshInterval" in old:
            line["refreshInterval"] = old["refreshInterval"]
        return line

    def _before(self):
        try:
            return json.loads(self.previous.read_text("utf-8")).get("statusLine")
        except (OSError, ValueError, AttributeError):
            return None

    def uninstall(self):
        settings = self._read()
        if not self.installed:
            return
        old = self._before()
        if old:
            settings["statusLine"] = old
        else:
            settings.pop("statusLine", None)
        self._write(settings)
        self.previous.unlink(missing_ok=True)

    def snapshot(self):
        try:
            d = json.loads(self.file.read_text("utf-8"))
            return models.parse_statusline(d["rate_limits"], float(d["observed_at"]))
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            return None

    def changed(self):
        try:
            return self.file.stat().st_mtime
        except OSError:
            return None

    def discard_if_contradicted(self, account):
        """After an early reset the saved value would refuse every live one."""
        saved = self.snapshot()
        if account.active and saved and saved.observed < account.observed and \
                any(a.same(o) and a.used < o.used - 0.5 for o in saved.windows for a in account.windows):
            self.file.unlink(missing_ok=True)

    def run(self, data, now=None):
        """Inside Claude Code's statusline call: save, then print what the
        previous statusline would."""
        now = now or time.time()
        try:
            limits = json.loads(data.decode("utf-8")).get("rate_limits")
        except (ValueError, AttributeError):
            limits = None
        if isinstance(limits, dict) and limits:
            saved, new = self.snapshot(), models.parse_statusline(limits, now)
            # Unchanged values keep their older time: never overclaim freshness.
            if new and not (saved and (new.stale_against(saved) or not new.differs(saved))):
                try:
                    write_atomic(self.file, json.dumps({"observed_at": now, "rate_limits": limits}).encode("utf-8"))
                except OSError:
                    pass
        command = (self._before() or {}).get("command")
        if command:
            bash = os.environ.get("CLAUDE_CODE_GIT_BASH_PATH") or next((p for p in (r"C:\Program Files\Git\bin\bash.exe",) if os.path.exists(p)), None)
            try:
                done = subprocess.run([bash, "-c", command] if bash else command, shell=not bash, input=data, stdout=subprocess.PIPE,
                                      stderr=subprocess.DEVNULL, timeout=10, creationflags=NO_WINDOW)
                return done.stdout
            except (OSError, subprocess.SubprocessError):
                pass
        parts = []
        for key, name in (("five_hour", "5h"), ("seven_day", "7d")):
            used = models.number(((limits or {}).get(key) or {}).get("used_percentage")) if isinstance(limits, dict) else None
            if used is not None:
                parts.append(f"{name} {max(0, min(100, 100 - models.rnd(used)))}% left")
        return (" · ".join(parts) + "\n").encode("utf-8")
