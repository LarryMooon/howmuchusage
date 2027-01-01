"""UsageStore.swift: keeps the usage current. Every service has its own loop:
ask, wait as long as its server likes, ask again. Local use, a new network or
waking up only bring the next question closer."""
import os
import random
import shutil
import subprocess
import threading
import time
import webbrowser

from PySide6.QtCore import QObject, QTimer, Signal

from . import local, models, text
from . import update as updates
from .antigravity import Antigravity
from .models import PROVIDERS, POLICIES, Mood, Poll, Snapshot, Window
from .providers import GUIDE, VERSION, Claude, Codex, Problem, is_newer

LAST = {"claude": "lastClaude", "codex": "lastCodex"}  # Antigravity's is in a file of its own
CLAUDE_SETUP = text.t("https://code.claude.com/docs/ko/setup", "https://code.claude.com/docs/en/setup")


def find_claude():
    """Its installer leaves ~/.local/bin out of PATH."""
    found = shutil.which("claude")
    usual = local.HOME / ".local" / "bin" / "claude.exe"
    return found or (str(usual) if usual.is_file() else None)


class State:
    """connection: (kind, need, message); kind is idle, connecting,
    connected, setup or failing."""

    def __init__(self):
        self.snapshot, self.connection, self.refreshing, self.warning = None, ("idle", None, None), False, None
        self.poll, self.next_at = Poll(), None

    @property
    def needs_setup(self): return self.connection[0] == "setup"


class Loop(QObject):
    """A sleep whose end `wake` can only bring closer."""

    def __init__(self, parent, run):
        super().__init__(parent)
        self.timer, self.asleep, self.run = QTimer(self, singleShot=True, timeout=self._fire), False, run

    def sleep(self, seconds):
        self.asleep = True
        self.timer.start(int(max(0, seconds) * 1000))

    def wake(self, seconds):
        if self.asleep and self.timer.remainingTime() > seconds * 1000:
            self.timer.start(int(max(0, seconds) * 1000))

    def _fire(self):
        self.asleep = False
        self.run()


class Store(QObject):
    changed = Signal()
    _back = Signal(object)

    def __init__(self, settings, house_visible=lambda: False):
        super().__init__()
        self.settings, self.house_visible = settings, house_visible
        self.states = {p: State() for p in PROVIDERS}
        self.now, self.sessions, self.levels = time.time(), [], {}
        self.double_end = self.refresh_note = None
        self.no_claude = False  # asked for, but not installed
        self.update, self.update_note = None, None  # a newer version for Windows
        self.updating = None  # "getting", "ready"
        self.may_restart, self.restart = (lambda: False), (lambda: None)  # the app's
        self._release, self._asked_for, self._checking = None, False, False
        self.quitting = False
        self._back.connect(self._run_back)
        self.claude = Claude(auto_refresh=settings.claudeAutoRefresh)
        self.codex = Codex(settings.codexPath, push=lambda s: self._back.emit(lambda: self.apply(s, False)),
                           changed=lambda: self._back.emit(lambda: self.kick("codex")),
                           login=lambda ok, why: self._back.emit(lambda: self._codex_login(ok, why)))
        self.bridge, self.scanner, self.antigravity = local.Bridge(), local.SessionScanner(), Antigravity()
        self.loops = {p: Loop(self, lambda p=p: self._refresh(p)) for p in PROVIDERS}
        self._scanning = self._metering = False
        self.easy = False  # the PC is busy: look for sessions less often
        self._turn = self._activity_turn = 0
        self._log_seen = self._bridge_seen = self._agy_seen = None
        self._note = QTimer(self, singleShot=True, interval=6000, timeout=self._clear_note)
        self._clock_at = time.time()

    # Work off the main thread

    def background(self, work, done):
        """`done(value, error)` comes back on the main thread."""
        def job():
            try:
                value, error = work(), None
            except Exception as e:  # noqa: BLE001 - shown, never swallowed
                value, error = None, e
            if not self.quitting:
                self._back.emit(lambda: done(value, error))
        threading.Thread(target=job, daemon=True).start()

    def _run_back(self, call):
        if not self.quitting:
            call()

    def _timer(self, seconds, call):
        t = QTimer(self, interval=int(seconds * 1000), timeout=call)
        t.start()
        return t

    def start(self):
        self._load_local()
        now = time.time()
        for p in PROVIDERS:
            wait = 0
            # Codex reads are local and cheap; only Claude waits after a restart.
            if p == "claude":
                poll = self.states[p].poll
                wait = POLICIES[p].launch_delay(poll, now)
                if wait > 0:
                    wait = POLICIES[p].scheduled(wait, poll, self._next_reset(p, now), now, 0.5)
                    self.states[p].next_at = now + wait
            self.loops[p].sleep(wait)
        if self.settings.claudeConnected:
            self.background(self.claude.double_usage_end, self._double)
        self._timer(15, self._tick)
        self._timer(10, self._check_local)
        self._timer(2, self._session_turn)
        self.check_sessions()
        QTimer.singleShot(60_000, self.check_update)
        self._timer(6 * 3600, self.check_update)
        try:
            from PySide6.QtNetwork import QNetworkInformation
            if QNetworkInformation.loadDefaultBackend():
                info = self._network = QNetworkInformation.instance()
                self._online = info.reachability() == QNetworkInformation.Reachability.Online
                info.reachabilityChanged.connect(self._network_changed)
        except ImportError:
            pass

    def shutdown(self):
        self.quitting = True
        self.settings.save()
        self.codex.shutdown()

    def _network_changed(self, reach):
        online = reach.name == "Online"
        if online and not self._online:
            self.kick_all(2)
        self._online = online

    def _tick(self):
        self.now = now = time.time()
        if now - self._clock_at > 90:  # the PC slept; give Wi-Fi a moment
            self.kick_all(4)
        self._clock_at = now
        self.changed.emit()

    # Reading state

    def freshness(self, p):
        s = self.states[p].snapshot
        if not s:
            return None
        f = models.freshness(s.observed, self.now, POLICIES[p].live_window, POLICIES[p].stale_after)
        return "recent" if s.source == "claudeWeeklyCache" and f == "live" else f

    @property
    def visible(self):
        """Selected services that are set up or have data."""
        ready = [p for p in self.settings.providers if self.states[p].snapshot or not self.states[p].needs_setup]
        return ready or list(self.settings.providers)

    @property
    def refreshing(self): return any(s.refreshing for s in self.states.values())

    def lines(self, p):
        s = self.states[p].snapshot
        return models.headline_lines(s, self.freshness(p), self.now) if s else []

    def mood(self, p):
        """(mood, stale) of a service's animal."""
        s = self.states[p].snapshot
        if not s:
            return Mood(0, 0, waiting=True), False
        # A session can work for minutes without writing a token.
        busy = self.settings.runner_look and any(x.provider == p and x.state == "working" for x in self.sessions)
        mood = models.mood_for(s, self.freshness(p), self.now, max(self.levels.get(p, 0), 1 if busy else 0))
        return mood, any(line.level == "stale" for line in self.lines(p))

    @property
    def house_sessions(self): return [s for s in self.sessions if s.provider in self.settings.providers]

    def kittens(self, p): return sum(len(s.children) for s in self.sessions if s.provider == p)

    def _next_reset(self, p, now):
        s = self.states[p].snapshot
        return min((w.resets for w in s.headline if w.resets and w.resets > now), default=None) if s else None

    # Triggers

    def kick(self, p, after=0):
        """An early question, never closer than the service's minimum."""
        self.loops[p].wake(max(after, POLICIES[p].manual_wait(self.states[p].poll, time.time())))

    def kick_all(self, after=0):
        for p in PROVIDERS:
            self.kick(p, after)

    def _kick_when_due(self, p):
        # Not asked for by name: at most as often as active polling.
        last = self.states[p].poll.attempt
        self.kick(p, max(0, POLICIES[p].active - (time.time() - last)) if last else 0)

    def refresh_now(self):
        now, waiting = time.time(), []
        for p in self.settings.providers:
            wait = POLICIES[p].manual_wait(self.states[p].poll, now)
            if wait >= 1:
                waiting.append(f"{text.service(p)} " + (text.t(f"{int(wait)}초 뒤", f"in {int(wait)}s") if wait < 60 else text.t(text.duration(wait) + " 뒤", "in " + text.duration(wait))))
        self.kick_all()
        self.refresh_note = text.t("지금 확인하는 중…", "Checking now…") if not waiting else \
            text.t("확인하는 중 · ", "Checking now · ") + ", ".join(waiting) + text.t(" (너무 자주 물으면 막혀요)", " (rate limit)")
        self._note.start()
        self.changed.emit()

    def _clear_note(self):
        self.refresh_note = None
        self.changed.emit()

    def opened(self):
        self.now = time.time()
        for p in PROVIDERS:
            self._kick_when_due(p)
        self.changed.emit()

    # Accounts

    def _connection(self, p, kind, need=None, message=None):
        self.states[p].connection = (kind, need, message)
        self.changed.emit()

    def connect_claude(self):
        self.settings.claudeConnected = True
        self.claude.forget()
        self.states["claude"].poll = Poll()
        self._connection("claude", "connecting", None, "Reading Claude Code login…")
        self.kick("claude")

    def disconnect_claude(self):
        for key in ("weeklyPause", "lastClaude", "claudePoll"):
            setattr(self.settings, key, None)
        self.states["claude"].snapshot = self.double_end = None
        self.settings.claudeConnected = False
        self.claude.forget()
        self._connection("claude", "setup", "claudeNotConnected", text.NOT_CONNECTED)

    def load_antigravity(self):
        """Reads what the CLI last said; nothing is asked."""
        state, agy = self.states["antigravity"], self.antigravity
        if not agy.installed:
            state.snapshot = None
            return self._connection("antigravity", "setup", *(("agyOut", text.AGY_OUT) if agy.cli_present else ("noAgy", text.NO_AGY)))
        found = agy.snapshot()
        if not found:
            state.snapshot = None
            return self._connection("antigravity", "setup", "agyEmpty", text.AGY_EMPTY)
        # The file is the whole truth: nothing older is mixed in.
        state.poll.success(time.time(), found.differs(state.snapshot))
        state.snapshot = found
        self._connection("antigravity", "connected")

    def set_antigravity(self, on):
        """Points agy's statusline at this app, or gives the old one back."""
        if on:
            self.antigravity.install()
        else:
            self.antigravity.uninstall()
            self.antigravity.forget()
        self.load_antigravity()
        self.check_sessions()

    def connect_antigravity(self):
        try:
            self.set_antigravity(True)
        except (OSError, ValueError) as e:
            self._connection("antigravity", "failing", None, str(e))

    def set_auto_refresh(self, on):
        self.settings.claudeAutoRefresh = on
        self.claude.set_auto_refresh(on)
        if on and self.states["claude"].connection[1] == "expired":
            # At once, like "Retry": waiting out the interval looks broken.
            self.connect_claude()

    def open_claude(self):
        """A console with `claude`, which starts its own sign-in if needed."""
        program = find_claude()
        self.no_claude = program is None
        if self.no_claude:
            return self._connection("claude", "setup", "noClaude", text.NO_CLAUDE)
        try:
            # cmd takes the outer quotes away, so the path keeps its own.
            subprocess.Popen(f'cmd /k ""{program}""', creationflags=subprocess.CREATE_NEW_CONSOLE, cwd=str(local.HOME))
        except OSError as e:
            self._connection("claude", "failing", None, e.strerror)

    def open_claude_setup(self): webbrowser.open(CLAUDE_SETUP)

    def connect_codex(self):
        self._connection("codex", "connecting", None, "Starting ChatGPT sign-in…")

        def done(url, error):
            if error:
                return self._connection("codex", "failing", None, str(error))
            webbrowser.open(url)
            self._connection("codex", "connecting", None, "Finish signing in in your browser…")
        self.background(self.codex.start_login, done)

    def _codex_login(self, ok, why):
        if not ok:
            return self._connection("codex", "failing", None, why or "Sign-in did not complete.")
        self.states["codex"].poll = Poll()
        self._connection("codex", "connecting", None, "Signed in. Loading usage…")
        self.kick("codex")

    def set_codex_path(self, path):
        self.settings.codexPath = path
        self.states["codex"].poll = Poll()
        self.background(lambda: self.codex.set_path(path), lambda *_: self.kick("codex"))

    def set_bridge(self, on):
        (self.bridge.install if on else self.bridge.uninstall)()
        self.changed.emit()

    # The loop

    def _refresh(self, p):
        state = self.states[p]
        if p == "antigravity":
            self.load_antigravity()
            return self._sleep(p)
        if p == "claude":
            self._load_bridge()
            if not self.settings.claudeConnected:
                self._connection(p, "setup", "claudeNotConnected", text.NOT_CONNECTED)
                return self._sleep(p)
        state.refreshing, state.poll.attempt = True, time.time()
        self.changed.emit()
        self.background(getattr(self, p).read, lambda value, error: self._answered(p, value, error))

    def _answered(self, p, found, error):
        state, now = self.states[p], time.time()
        state.refreshing = False
        if p == "claude" and not self.settings.claudeConnected:
            return self._sleep(p)  # disconnected while it was asking
        if error is None:
            if p == "claude":
                weekly = found.weekly
                self.settings.weeklyPause = [found.observed, weekly.resets] if weekly and weekly.used >= 100 and weekly.resets and weekly.resets > now else None
                self.bridge.discard_if_contradicted(found)
            self.apply(found, True)
            state.connection = ("connected", None, None)
            if p == "claude":
                self.no_claude = False
                state.warning = self.claude.warning
                self._remember_poll()
                self.background(self.claude.double_usage_end, self._double)
        else:
            problem = error if isinstance(error, Problem) else Problem("failing", f"{type(error).__name__}: {error}")
            state.poll.failure(now, problem.retry_after)
            if p == "codex":
                self._load_codex_log()
            elif problem.kind == "limited":
                self._remember_poll()
            if problem.kind in ("limited", "failing"):
                state.connection = ("failing", None, str(problem))
            elif not (p == "codex" and state.connection[0] == "connecting" and problem.kind == "signedOut"):
                # "Finish signing in" stays while the browser is open.
                state.connection = ("setup", problem.kind, str(problem))
                if p == "claude" and self.no_claude:
                    # Until it is installed, that stays the thing to say.
                    self.no_claude = find_claude() is None
                    if self.no_claude:
                        state.connection = ("setup", "noClaude", text.NO_CLAUDE)
        self._sleep(p)
        self.changed.emit()

    def _sleep(self, p):
        state, policy, now = self.states[p], POLICIES[p], time.time()
        delay, need = policy.next_delay(state.poll, now), state.connection[1]
        if p == "claude" and need in ("expired", "signedOut", "noClaude"):
            delay = min(delay, 60)  # looking at the login again is cheap
        if need == "claudeNotConnected":
            delay = policy.idle
        delay = policy.scheduled(delay, state.poll, self._next_reset(p, now), now, random.random())
        state.next_at = now + delay
        self.loops[p].sleep(delay)

    def _double(self, end, _):
        self.double_end = end if self.settings.claudeConnected else None
        self.changed.emit()

    def apply(self, found, polled):
        """The newest observation wins; every source reports server values."""
        state, previous = self.states[found.provider], self.states[found.provider].snapshot
        state.snapshot = shown = models.merged(previous, found)
        differs, now = shown.differs(previous), time.time()
        if polled:
            state.poll.success(now, differs)
            if shown.active:
                # As shown, so a known early reset survives a restart too.
                setattr(self.settings, LAST[found.provider], shown.to_json())
        elif differs:
            state.poll.changed = now
        self.now = now
        self.changed.emit()

    def _remember_poll(self):
        poll = self.states["claude"].poll
        self.settings.claudePoll = [poll.attempt, poll.retry_until]

    # Local sources

    def _load_local(self):
        now = time.time()
        for p in LAST:
            saved = getattr(self.settings, LAST[p])
            if saved and (p != "claude" or self.settings.claudeConnected):
                try:
                    s = Snapshot.from_json(saved)
                    if now - s.observed < 8 * 86400:
                        self.apply(s, False)
                except (TypeError, KeyError, ValueError):
                    pass
        self._load_codex_log()
        pause = self.settings.weeklyPause
        if self.settings.claudeConnected and pause and pause[0] <= now < pause[1]:
            self.apply(Snapshot("claude", [Window("weekly", 100.0, pause[1])], "claudeWeeklyCache", pause[0]), False)
        self._load_bridge()
        poll, state = self.settings.claudePoll, self.states["claude"]
        # A time in the future means the clock was changed: ask at once.
        if state.snapshot and poll and poll[0] and poll[0] <= now:
            state.poll.attempt, state.poll.retry_until = poll
        self._bridge_seen = self.bridge.changed()
        self.background(local.codex_log_changed, lambda at, _: setattr(self, "_log_seen", at))

    def _load_codex_log(self): self.background(local.codex_log_snapshot, lambda s, _: s and self.apply(s, False))

    def _load_bridge(self):
        s = self.bridge.snapshot()
        if s:
            self.apply(s, False)

    def _check_local(self):
        """Local use means usage is moving, so ask the servers soon."""
        self._activity_turn += 1
        meter = self.settings.has_characters and self._activity_turn % 2 == 1

        def look():
            now = time.time()
            return local.codex_log_changed(), self.bridge.changed(), self.antigravity.changed(), {p: local.busy_level(p, now) for p in PROVIDERS} if meter else None

        def done(found, error):
            self._metering = False
            if error:
                return
            log, hint, agy, levels = found
            if agy != self._agy_seen:
                self._agy_seen = agy
                self.load_antigravity()
            if log and log != self._log_seen:
                self._log_seen = log
                self._load_codex_log()
                self.kick("codex")
            if hint and hint != self._bridge_seen:
                self._bridge_seen = hint
                self._load_bridge()
                self._kick_when_due("claude")
            if levels is not None and levels != self.levels:
                self.levels = levels
                self.changed.emit()
        if not self._metering:
            self._metering = True
            self.background(look, done)

    def _session_turn(self):
        self._turn += 1
        if self.house_visible() and not self.easy or self._turn % 3 == 0:
            self.check_sessions()

    def check_sessions(self):
        if self._scanning or not (self.settings.showHouse or self.settings.floating or self.settings.runner_look):
            return
        self._scanning = True

        def done(found, error):
            self._scanning = False
            if error is None and found != self.sessions:
                self.sessions = found
                self.changed.emit()
        self.background(lambda: self.scanner.scan() + self.antigravity.sessions(time.time()), done)

    # New versions

    def check_update(self, manual=False):
        if self.updating or self._checking:
            return
        self._checking = True
        if manual:
            self.update_note = text.t("확인 중…", "Checking…")
            self.changed.emit()

        def done(found, error):
            self._checking = False
            if error is None and found is None:
                self.update_note = text.t("아직 알릴 새 버전이 없어요", "No new version yet") if manual else None
            elif error is None:
                self._release = found if is_newer(found.version, VERSION) else None
                self.update = self._release and found.version
                self.update_note = text.t(f"새 버전 {found.version}", f"Version {found.version} is available") if self.update else text.t("최신 버전", "Up to date")
                if self.update and found.zip and self.settings.autoUpdate:
                    held = updates.Folder().held(found.version)
                    if not held:
                        return self._get_update(False)
                    self.update_note += ": " + text.message(held)
            elif manual:
                self.update_note = text.t("업데이트 확인 실패: ", "Update check failed: ") + text.message(str(error))
            self.changed.emit()
        self.background(updates.latest, done)

    def install_update(self):
        """The button: now, although someone is looking."""
        if self.updating == "ready":
            self._asked_for = True
            self._install_when_idle()
        elif not self.updating and self._release:
            if not self._release.zip:
                return webbrowser.open(GUIDE)
            self._get_update(True)

    def _get_update(self, asked_for):
        release = self._release
        self.updating, self._asked_for = "getting", asked_for
        self.update_note = text.t(f"새 버전 {release.version} 받는 중…", f"Getting version {release.version}…")
        self.changed.emit()

        def done(_, error):
            if error is None:
                self.updating = "ready"
                self.update_note = text.t(f"새 버전 {release.version}: 창을 닫으면 바뀌어요", f"Version {release.version} goes in when this closes")
                self._install_when_idle()
            else:
                self.updating = None
                self.update_note = text.t("업데이트 실패: ", "Update failed: ") + text.message(str(error))
            self.changed.emit()
        self.background(lambda: updates.Folder().prepare(release), done)

    def _install_when_idle(self):
        """Never while someone is looking, as on the Mac."""
        if self.quitting or self.updating != "ready":
            return
        if not (self._asked_for or self.settings.autoUpdate):
            self.updating = None  # switched off meanwhile; the button stays
            return self.changed.emit()
        if not (self._asked_for or self.may_restart()):
            return QTimer.singleShot(20_000, self._install_when_idle)
        try:
            updates.hand_over(self._release.version)
        except OSError as e:
            self.updating, self.update_note = None, text.t("업데이트 실패: ", "Update failed: ") + str(e.strerror or e)
            return self.changed.emit()
        self.restart()


RUN_KEY = r"Software\Microsoft\Windows\CurrentVersion\Run"


def launch_command():
    import sys
    from pathlib import Path
    python = Path(sys.executable).with_name("pythonw.exe")
    return f'"{python}" "{Path(__file__).resolve().parent.parent / "howmuchusage.pyw"}"'


def opens_at_login():
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, RUN_KEY) as k:
            return winreg.QueryValueEx(k, "Howmuchusage")[0] == launch_command()
    except OSError:
        return False


def set_open_at_login(on):
    import winreg
    with winreg.CreateKey(winreg.HKEY_CURRENT_USER, RUN_KEY) as k:
        if on:
            winreg.SetValueEx(k, "Howmuchusage", 0, winreg.REG_SZ, launch_command())
        elif opens_at_login():
            winreg.DeleteValue(k, "Howmuchusage")
