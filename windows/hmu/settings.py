"""AppSettings.swift: what the user chose, and what must survive a restart."""
import json

from PySide6.QtCore import QObject, QTimer, Signal

from .local import SUPPORT, write_atomic
from .models import PROVIDERS

NEWS = 2  # counts releases with something worth announcing; 2: the cat house
DEFAULTS = dict(
    services=("claude", "codex"), menuBarSize="auto", menuBarStyle="bars", claudePal="fox", codexPal="cat", claudeRunner="cat", codexRunner="cat",
    antigravityPal="whale", antigravityRunner="cat",
    showHouse=True, floating=False, floatFolded=False, floatHouse=True, floatRows=True, floatAway=False, floatOpacity=1.0, floatPlace=[],
    reduceMotion=False, easeWhenBusy=False, palNumbers=False, autoUpdate=True, claudeConnected=False, claudeAutoRefresh=False, renewHint=True, codexPath=None,
    hasLaunchedBefore=False, seenNews=0,
    # Not choices: the last values and when the servers were last asked.
    lastClaude=None, lastCodex=None, claudePoll=None, weeklyPause=None)
CHOICES = dict(menuBarSize=("auto", "full", "compact"), menuBarStyle=("silhouette", "line", "pals", "bars"),
               claudePal=("fox", "cat", "whale", "snail"), codexPal=("fox", "cat", "whale", "snail"),
               claudeRunner=("cat", "puppy", "bunny", "fox"), codexRunner=("cat", "puppy", "bunny", "fox"),
               antigravityPal=("fox", "cat", "whale", "snail"), antigravityRunner=("cat", "puppy", "bunny", "fox"))


class Settings(QObject):
    """Every setting is an attribute; setting one saves it and tells."""
    changed = Signal()

    def __init__(self, folder=SUPPORT):
        super().__init__()
        self.__dict__["file"] = folder / "settings.json"
        try:
            saved = json.loads(self.file.read_text("utf-8"))
            assert isinstance(saved, dict)
        except (OSError, ValueError, AssertionError):
            saved = {}
        d = {**DEFAULTS, **{k: v for k, v in saved.items() if k in DEFAULTS}}
        # Until 2.8.6 it was "both", "claude" or "codex".
        chosen = saved.get("services", [saved.get("displayMode")])
        d["services"] = [p for p in PROVIDERS if isinstance(chosen, list) and p in chosen] or list(DEFAULTS["services"])
        for key, allowed in CHOICES.items():
            if d[key] not in allowed:
                d[key] = DEFAULTS[key]
        for key, default in DEFAULTS.items():
            if isinstance(default, bool) and not isinstance(d[key], bool):
                d[key] = default
        if not isinstance(d["floatOpacity"], (int, float)):
            d["floatOpacity"] = 1.0
        d["floatOpacity"] = min(1, max(0.25, d["floatOpacity"]))
        if not (isinstance(d["floatPlace"], list) and len(d["floatPlace"]) == 4 and all(isinstance(v, (int, float)) for v in d["floatPlace"])):
            d["floatPlace"] = []
        if not d["hasLaunchedBefore"]:
            # Someone new starts with the line cats and their numbers.
            if saved.get("menuBarStyle") not in CHOICES["menuBarStyle"]:
                d["menuBarStyle"] = "line"
            if "palNumbers" not in saved:
                d["palNumbers"] = True
            # Who ran the first Windows version has already chosen to read
            # Claude's usage here.
            if (folder / "config.json").exists():
                d["claudeConnected"] = saved.get("claudeConnected", True)
        self.__dict__["d"] = d
        self.__dict__["_save"] = QTimer(self, singleShot=True, interval=300, timeout=self.save)

    def __getattr__(self, key):
        try:
            return self.__dict__["d"][key]
        except KeyError:
            raise AttributeError(key) from None

    def __setattr__(self, key, value):
        if key not in DEFAULTS:
            return super().__setattr__(key, value)
        if self.d[key] != value:
            self.d[key] = value
            self._save.start()
            self.changed.emit()

    def toggle(self, key): setattr(self, key, not getattr(self, key))

    def save(self):
        self._save.stop()
        try:
            write_atomic(self.file, json.dumps(self.d, ensure_ascii=False, indent=1).encode("utf-8"))
        except OSError:
            pass

    @property
    def providers(self): return tuple(self.services)

    def show_service(self, p, shown):
        """Always in the same order, and never none."""
        chosen = [q for q in PROVIDERS if (shown if q == p else q in self.services)]
        if chosen:
            self.services = chosen

    @property
    def runner_look(self): return self.menuBarStyle if self.menuBarStyle in ("silhouette", "line") else None

    @property
    def has_characters(self): return self.menuBarStyle != "bars"

    def runner(self, p): return getattr(self, p + "Runner")
    def pal(self, p): return getattr(self, p + "Pal")

    @property
    def house_kinds(self): return {p: self.runner(p) for p in self.providers}
