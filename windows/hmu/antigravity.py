"""Sources/UsageCore/AntigravityModels.swift and AntigravityBridge.swift.

Antigravity's usage comes only from its CLI: `agy` runs the statusline command
whenever its state changes and hands over the limits it knows, documented at
https://antigravity.google/docs/cli/statusline. Only limits, the folder's name,
the state and running subagents are taken: no e-mail, no titles, no paths. The
app never starts `agy` and never talks to Google's servers."""
import ctypes
import hashlib
import json
import os
import subprocess
import sys
import time
from pathlib import Path

from . import local, models
from .house import Child, Session

SETTINGS = local.HOME / ".gemini" / "antigravity-cli" / "settings.json"
SIGN_OF_LIFE = 20  # a quiet session's file is written again this often
ENDS = (("-five-hour", "session"), ("-5h", "session"), ("-session", "session"), ("-weekly", "weekly"))


# What agy says

def buckets(quota, now):
    """{id: [left 0...1, resets or None]}, or None."""
    out = {}
    for id, one in quota.items() if isinstance(quota, dict) else ():
        # A count without its total says nothing about how much is left.
        if not isinstance(one, dict) or one.get("disabled") is True:
            continue
        left = models.number(one.get("remaining_fraction"))
        if left is None or not 0 <= left <= 1.001:
            continue
        resets = models.date(one.get("reset_time")) if isinstance(one.get("reset_time"), str) else None
        wait = models.number(one.get("reset_in_seconds"))
        if resets is None and wait and wait > 0:
            resets = float(round(now + wait))
        # Zero and earlier stand for "no reset scheduled".
        out[id] = [min(1.0, left), resets if resets and resets >= 946684800 else None]
    return out or None


def report(data, now):
    """(limits, plan, session) of one statusline call."""
    try:
        root = json.loads(data.decode("utf-8-sig"))
    except ValueError:
        return None
    if not isinstance(root, dict):
        return None
    space = root.get("workspace") if isinstance(root.get("workspace"), dict) else {}
    folder = local._first(space.get("project_dir"), space.get("current_dir"), root.get("cwd"))
    project = folder.replace("\\", "/").rstrip("/").split("/")[-1]
    state = "waiting" if root.get("tool_confirmation_pending") is True else "working" if root.get("agent_state") in ("working", "tool_use", "reviewing") else "resting"
    children = [[f"{i}-{name}", name] for i, one in enumerate(root.get("subagents") or []) if isinstance(one, dict) and one.get("status") == "running"
                for name in [local._first(one.get("name"), one.get("role"), "Subagent")]]
    plan = root.get("plan_tier")
    return buckets(root.get("quota"), now), plan if isinstance(plan, str) and plan else None, \
        {"id": local._first(root.get("conversation_id"), root.get("session_id")), "project": project, "state": state, "children": children, "updated": now}


def same(a, b):
    if a.keys() != b.keys():
        return False
    for id, (left, resets) in a.items():
        other = b[id]
        if abs(left - other[0]) >= 0.0005:
            return False
        # An untouched window has no fixed end: it moves along with now.
        if left <= 0.9995 and abs((resets or 0) - (other[1] or 0)) >= 120:
            return False
    return True


def is_news(new, seen, saved, now):
    """Every redraw carries a session's last-known limits, so an idle one
    repeats old values long after another one learned newer ones."""
    if seen:
        return not same(new, seen)
    # First words of a session may be old ones too: it was idle since before
    # this app listened, or is resumed from last week. Within one window usage
    # only grows, so more left than known is not believed until the session
    # reports a change.
    for id, (left, end) in ((saved or {}).get("buckets") or {}).items():
        if id not in new or not end or end <= now:
            continue
        other, at = new[id]
        if at and abs(at - end) > models.SAME_WINDOW:
            if at < end:
                return False
        elif other > left + 0.005:
            return False
    return True


def snapshot(saved):
    families = {}
    for id, (left, resets) in saved["buckets"].items():
        for end, kind in ENDS:
            if id.endswith(end) and id != end:
                families.setdefault(id[:-len(end)], []).append((kind, left, resets))
                break
    if not families:
        return None
    main = "gemini" if "gemini" in families else min(families)
    minutes = {"session": 300, "weekly": 10080}
    windows = [models.Window(kind, (1 - left) * 100, resets, minutes[kind]) for kind, left, resets in sorted(families[main], key=lambda b: b[0])]
    # Claude and GPT have limits of their own. They take a line once used.
    for family in sorted(families):
        if family != main:
            name = "Claude·GPT" if family == "3p" else family.capitalize()
            windows += [models.Window("model", (1 - left) * 100, resets, minutes[kind], name + (" 5h" if kind == "session" else ""))
                        for kind, left, resets in sorted(families[family], key=lambda b: b[0], reverse=True) if left < 0.995]
    return models.Snapshot("antigravity", windows, "antigravityStatusline", saved["observed"], saved.get("plan"))


# The hook in agy's settings

class Antigravity(local.Bridge):
    MARK = "antigravity-statusline.cmd"

    def __init__(self, folder=local.SUPPORT / "antigravity", settings=SETTINGS):
        super().__init__(folder, settings)
        self.file, self.sessions_folder, self.script = self.support / "quota.json", self.support / "sessions", self.support / self.MARK

    @property
    def cli_present(self): return self.settings.parent.is_dir()

    @property
    def command(self):
        """agy gives this to `cmd /c`, where quotes are easily lost. So it is
        one path without any: a folder with a space goes by its short name."""
        folder = str(self.support)
        if os.name == "nt" and any(c in folder for c in " &()^;,=+'`"):
            room = ctypes.create_unicode_buffer(1024)
            if ctypes.windll.kernel32.GetShortPathNameW(folder, room, 1024):
                folder = room.value
        return os.path.join(folder, self.MARK)

    def _prepare(self):
        python, app = Path(sys.executable).with_name("python.exe"), Path(__file__).resolve().parent.parent / "howmuchusage.pyw"
        python, app = (str(p).replace("%", "%%") for p in (python, app))
        text = f'@echo off\r\nif exist "{app}" "{python}" "{app}" --antigravity-statusline\r\n'
        local.write_atomic(self.script, text.encode("oem" if os.name == "nt" else "utf-8", "replace"))

    def _line(self, old):
        own = (old or {}).get("command") and old.get("enabled") is not False
        line = {"type": "command", "command": self.command, "padding": (old or {}).get("padding", 0)}
        # Without a script of the user's own, the built-in line stays.
        if not own:
            line["stack_with_default"] = True
        elif "stack_with_default" in old:
            line["stack_with_default"] = old["stack_with_default"]
        return line

    def saved(self):
        try:
            d = json.loads(self.file.read_text("utf-8"))
            return d if isinstance(d["buckets"], dict) and float(d["observed"]) else None
        except (OSError, ValueError, KeyError, TypeError):
            return None

    def snapshot(self):
        saved = self.saved()
        try:
            return snapshot(saved) if saved else None
        except (ValueError, TypeError, KeyError):
            return None

    def forget(self):
        for path in [self.file, self.script, *self._files()]:
            path.unlink(missing_ok=True)

    def run(self, data, now=None):
        now = now or time.time()
        try:
            self._save(report(data, now), now)
        except OSError:
            pass
        before = self._before() or {}
        if before.get("command") and before.get("enabled") is not False:
            try:
                return subprocess.run(before["command"], shell=True, input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=4,
                                      creationflags=local.NO_WINDOW if os.name == "nt" else 0).stdout
            except (OSError, subprocess.SubprocessError):
                pass
        return b""

    def _save(self, found, now):
        if not found:
            return
        limits, plan, session = found
        # Before the first message a conversation has no id yet.
        name = session["id"] or "new " + session["project"]
        # A file for each: sessions never write over each other.
        file = self.sessions_folder / (hashlib.sha256(name.encode("utf-8")).hexdigest()[:24] + ".json")
        before = self._load(file)
        session["seen"] = limits or (before or {}).get("seen")
        if limits and is_news(limits, (before or {}).get("seen"), self.saved(), now):
            local.write_atomic(self.file, json.dumps({"observed": now, "plan": plan, "buckets": limits}).encode("utf-8"))
        if before and {**before, "updated": now} == session and 0 <= now - before["updated"] < SIGN_OF_LIFE:
            return
        local.write_atomic(file, json.dumps(session, ensure_ascii=False).encode("utf-8"))
        if before is None:
            for old in self._files():
                if now - old.stat().st_mtime > 86400:
                    old.unlink(missing_ok=True)

    @staticmethod
    def _load(file):
        try:
            d = json.loads(file.read_text("utf-8"))
            return d if isinstance(d, dict) and isinstance(d.get("updated"), (int, float)) else None
        except (OSError, ValueError):
            return None

    def _files(self):
        try:
            return [p for p in self.sessions_folder.iterdir() if p.suffix == ".json"]
        except OSError:
            return []

    def sessions(self, now):
        """agy does not say when it quits, so a session fades by its silence."""
        out = []
        for file in self._files():
            d = self._load(file)
            if not d or not d.get("id") or now - d["updated"] >= local.LINGERING:
                continue
            quiet, project = now - d["updated"] > local.QUIET, d.get("project") or ""
            out.append(Session("agy-" + d["id"], "antigravity", project or "Antigravity", project, "resting" if quiet else d.get("state", "resting"),
                               [] if quiet else [Child(*c) for c in d.get("children") or []]))
        return sorted(out, key=lambda s: s.id)
