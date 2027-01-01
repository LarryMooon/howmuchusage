"""The windows, with a pointer that is not there. Nothing appears on the
screen and nothing is asked of any server. Run: python -X utf8 test_windows.py"""
import os
import sys
import tempfile
import time
from pathlib import Path

os.environ.setdefault("QT_SCALE_FACTOR", "1.2")
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from PySide6.QtCore import QEvent, QPointF, QRectF, Qt  # noqa: E402
from PySide6.QtGui import QMouseEvent  # noqa: E402
from PySide6.QtWidgets import QApplication  # noqa: E402

qt = QApplication([])
from hmu import app as A, models as M, settings as S, win  # noqa: E402
from hmu.house import Child, Session  # noqa: E402

mouse = [QPointF(500, 500), False]
win.pointer = lambda: (QPointF(mouse[0]), mouse[1])
win.buttons = lambda: (mouse[1], False)
win.nobody_there = lambda: False
win.still = lambda: False  # whatever this PC prefers
win.front_is_ours = lambda: True
win.fullscreen_over_taskbar = lambda: False
real_items, win.taskbar_items = win.taskbar_items, lambda: None  # whatever is open on this PC
FOLDER = Path(tempfile.mkdtemp())


def make():
    s = S.Settings(FOLDER)
    s.hasLaunchedBefore, s.seenNews, s.claudeConnected = True, 2, True
    x, now = A.App(s), time.time()
    for w in (x.popover, x.floating, x.strip):
        w.setAttribute(Qt.WA_DontShowOnScreen)
    x.store.now = now
    x.store.apply(M.Snapshot("claude", [M.Window("session", 36, now + 7000, 300), M.Window("weekly", 47, now + 3e5, 10080)], "claudeOAuth", now), True)
    x.store.sessions = [Session("a", "claude", "one", "p", "working", [Child("k", "errand")]), Session("b", "claude", "two", "p", "resting")]
    x.render()
    return x


def t_(ko, en): return A.text.t(ko, en)


def spin(seconds=0.05):
    end = time.time() + seconds
    while time.time() < end:
        qt.processEvents()
        time.sleep(0.002)


def go(x, y, down=None, wait=0.1):
    mouse[0] = QPointF(x, y)
    if down is not None:
        mouse[1] = down
    spin(wait)


def click(panel, key):
    hit = next(h for h in panel.hits if key in str(h[6]))
    at = hit[0].center()
    for kind in (QEvent.MouseButtonPress, QEvent.MouseButtonRelease):
        mouse[1] = kind == QEvent.MouseButtonPress
        qt.sendEvent(panel, QMouseEvent(kind, at, panel.mapToGlobal(at), Qt.LeftButton, Qt.LeftButton, Qt.NoModifier))
    mouse[1] = False
    spin()


x = make()
s, f = x.settings, x.floating
area = QRectF(QApplication.primaryScreen().availableGeometry())


def test_popover():
    x.show_popover()
    spin(0.2)
    p = x.popover
    assert p.isVisible() and p.panel.house.isVisible() and p.panel.house.house.cats
    assert area.contains(p.body())
    x.busy = True  # a menu is open over it
    go(5, 5, True)
    go(5, 5, False)
    x.busy = False
    assert p.isVisible()
    inside = p.body().center()
    go(inside.x(), inside.y(), True)
    go(inside.x(), inside.y(), False)
    click(p.panel, "설정" if A.text.KOREAN else "Settings")
    assert p.panel.show_settings and not p.panel.house.isVisible()
    tall = p.body()
    assert area.contains(tall) or tall.height() > area.height()
    click(p.panel, "style silhouette")
    assert s.menuBarStyle == "silhouette"
    click(p.panel, "claude bunny")
    assert s.claudeRunner == "bunny" and x.icon_key[0] == "bunny"
    p.panel.close_settings()
    spin()


def test_nobody_piles_up():
    x.show_popover()
    spin(0.1)
    h = x.popover.panel.house
    before = h.sessions
    session = type(before[0]) if before else __import__("hmu.house", fromlist=["Session"]).Session
    h.away = True  # locked or asleep: the cats stand still
    for i in range(40):
        h.show_sessions([session(f"s{i}", "claude", "s", "", "working")], h.kinds, h.theme, h.still, h.border)
    assert h.outdated and not any(c.leaving for c in h.house.cats)
    h.away = False
    h._tick()
    assert not h.outdated and "s39" in [c.id for c in h.house.cats] and len(h.house.cats) < 5
    h.show_sessions(before, h.kinds, h.theme, h.still, h.border)
    x.popover.close_()


def test_renew_hint():
    x.show_popover()
    spin(0.1)
    p, turn_on, hide = x.popover.panel, A.text.t("켜기", "Turn on"), A.text.t("이 안내 숨기기", "Hide this hint")

    def shown():
        x.render()
        spin()
        return any(h[6] == turn_on for h in p.hits)
    assert not s.claudeAutoRefresh and shown()
    tall = p.height()
    click(p, turn_on)
    assert s.claudeAutoRefresh and x.store.claude.auto_refresh and not shown() and p.height() < tall
    x.store.set_auto_refresh(False)
    assert shown(), "switched off again, it is back"
    s.claudeConnected = False
    assert not shown(), "nothing to renew"
    s.claudeConnected = True
    assert shown()
    click(p, hide)
    assert not s.renewHint and not s.claudeAutoRefresh and not shown()
    s.renewHint = True
    # With an expired login it starts at once, not after the usual interval.
    state, kick, kicked = x.store.states["claude"], x.store.kick, []
    before = state.connection, state.poll
    x.store.kick = lambda p, *a: kicked.append(p)
    try:
        state.connection = ("setup", "expired", "")
        x.store.set_auto_refresh(True)
        assert state.connection[0] == "connecting" and state.poll is not before[1] and kicked == ["claude"]
    finally:
        x.store.kick = kick
        state.connection, state.poll = before
        x.store.set_auto_refresh(False)
    x.popover.close_()


def test_three_services():
    st, look, numbers, now = x.store, s.menuBarStyle, s.palNumbers, x.store.now
    agy, before = st.states["antigravity"], st.states["antigravity"].connection
    codex, kept = st.states["codex"], (st.states["codex"].snapshot, st.states["codex"].connection)
    windows = lambda a, b: [M.Window("session", a, now + 7000, 300), M.Window("weekly", b, now + 3e5, 10080)]  # noqa: E731
    try:
        s.palNumbers = True
        codex.snapshot, codex.connection = M.Snapshot("codex", windows(2, 93), "codexAppServer", now), ("connected", None, None)
        x.show_popover()
        x.popover.panel.open_settings()
        spin(0.1)
        click(x.popover.panel, t_("Antigravity 보이기", "Show Antigravity"))
        assert s.services == ["claude", "codex", "antigravity"] and not agy.snapshot
        agy.connection = ("setup", "agyOut", A.text.AGY_OUT)
        x.popover.panel.close_settings()
        spin(0.1)
        assert any(t_("Antigravity 연결", "Connect Antigravity") in str(h[6]) for h in x.popover.panel.hits)
        # Not connected it takes no room in the taskbar.
        assert len(x.figures.providers) == 2
        agy.snapshot, agy.connection = M.Snapshot("antigravity", [*windows(19, 34), M.Window("model", 60, now + 2e5, 10080, "Claude·GPT")], "antigravityStatusline", now, "Pro"), ("connected", None, None)
        for style, width in (("line", 206), ("silhouette", 206), ("pals", 204), ("bars", 308)):
            s.menuBarStyle = style
            x.render()
            spin(0.1)
            assert x.figures.width == width and x.figures.providers == ["claude", "codex", "antigravity"], (style, x.figures.width)
            x.popover.panel.refresh()
            x.popover.grab()
            if style != "bars":
                assert [x.figures.provider_at(at) for at in (20, 88, 156)] == ["claude", "codex", "antigravity"]
        s.menuBarStyle = "line"
        x.popover.close_()
        s.floating, s.floatRows = True, False
        x.render()
        spin(0.1)
        p = x.floating.panel
        p.grab()
        line, button = next(h[0] for h in p.hits if h[6] == "figures"), next(h[0] for h in p.hits if t_("작업 표시줄로 넣기", "Back into the taskbar") in str(h[6]))
        assert line.right() <= p.width() and not line.intersects(button)
        s.floating, s.floatRows = False, True
        s.show_service("antigravity", False)
        x.render()
        assert len(x.figures.providers) == 2
        for q in ("claude", "codex"):
            s.show_service(q, False)
        assert s.services == ["codex"], "one has to stay"
    finally:
        s.services, s.menuBarStyle, s.palNumbers, s.floating, s.floatRows = ["claude", "codex"], look, numbers, False, True
        agy.snapshot, agy.connection, codex.snapshot, codex.connection = None, before, *kept
        x.popover.close_()
        x.render()


def test_outside():
    x.show_popover()
    spin(0.1)
    at = x.popover.geometry()
    go(at.left() - 60, at.top() - 60, True)
    go(at.left() - 60, at.top() - 60, False)
    assert not x.popover.isVisible()
    x.toggle_popover()
    assert not x.popover.isVisible(), "the click that closed it must not open it"
    time.sleep(0.35)
    x.toggle_popover()
    assert x.popover.isVisible()


def test_other_app():
    x.popover.close_()
    x.show_popover()
    ours = win.front_is_ours
    win.front_is_ours = lambda: False  # Windows would not bring it forward
    spin(0.8)
    assert x.popover.isVisible()
    win.front_is_ours = lambda: True
    spin(0.1)
    win.front_is_ours = lambda: False  # and now someone switches away
    spin(0.1)
    assert not x.popover.isVisible()
    win.front_is_ours = ours


def test_drag_out():
    if not x.popover.isVisible():
        x.show_popover()
    spin(0.1)
    p = x.popover.panel
    title = next(h for h in p.hits if h[6] == "title")
    at = QPointF(p.mapToGlobal(title[0].center().toPoint()))
    go(at.x(), at.y(), True, 0)
    title[3]()
    go(at.x() - 30, at.y() - 20)
    assert s.floating and f.isVisible() and not x.popover.isVisible() and f.dragging
    assert not x.strip.isVisible(), "only the icon stays on the taskbar"
    go(700, 400)
    b = f.body()
    assert b.contains(QPointF(700, 400)) and b.height() > 200
    go(700, 400, False)
    assert not f.dragging and s.floatPlace


def drag(to, let_go=True):
    b = f.body()
    start = b.topLeft() + QPointF(40, 15)
    go(start.x(), start.y(), True, 0)
    f.drag()
    go(start.x() + 9, start.y())
    go(to.x(), to.y())
    if let_go:
        go(to.x(), to.y(), False, 0.35)


def test_snap():
    drag(QPointF(area.right() - 250, area.top() + 25))
    b = f.body()
    assert abs(area.right() - b.right() - 12) <= 1 and abs(b.top() - area.top() - 12) <= 1, b
    assert s.floatPlace[:2] == [1, 0]


def test_folding():
    before = f.body()
    s.floatFolded = True
    spin(0.1)
    b = f.body()
    assert b.height() == 32 and b.right() == before.right() and b.top() == before.top(), "the corner stays put"
    f.drag(lambda: setattr(s, "floatFolded", False))  # pressed and let go: a click
    spin(0.1)
    assert not s.floatFolded and f.body() == before
    s.floatRows = False
    spin(0.1)
    assert f.body().height() < before.height() and x.figures.timer.isActive()
    s.floatRows = True
    s.floatHouse = False
    spin(0.1)
    assert f.body().height() < 150 and not f.panel.house.isVisible()
    s.floatHouse = True
    spin(0.1)
    assert f.body() == before


def test_opacity():
    s.floatOpacity = 0.55
    spin(0.35)
    assert abs(f.windowOpacity() - 0.55) < 0.01
    f.enterEvent(None)
    spin(0.35)
    assert f.windowOpacity() > 0.99
    f.leaveEvent(None)
    s.floatOpacity = 1.0
    spin(0.3)


def test_ease():
    # The PC is busy, and the user wants fewer frames then.
    from hmu.house_view import HouseCanvas
    clock, load, real = [0.0, 0.0], [0.95], (win.system_times, win.saving_power)

    def times():
        clock[0] += load[0]
        clock[1] += 1.0
        return tuple(clock)

    def look(times):
        for _ in range(times):
            x._look_at_load()
        return x.easy
    win.system_times, win.saving_power = times, lambda: False
    try:
        assert not look(9), "off unless asked for"
        s.easeWhenBusy = True
        assert not look(3), "ten seconds are a short burst"
        assert look(1) and x.figures.easy and HouseCanvas.every and all(h.timer.interval() == 125 for h in HouseCanvas.every)
        load[0] = 0.2
        assert not look(3) and all(h.timer.interval() == 50 for h in HouseCanvas.every)
        win.saving_power = lambda: True
        assert look(1)
        s.easeWhenBusy = False
        assert not look(1)
    finally:
        win.system_times, win.saving_power = real
    busy, total = win.system_times()
    assert 0 < busy <= total and win.saving_power() in (True, False)


def test_restart():
    place, at = list(s.floatPlace), f.body()
    s.save()
    again = S.Settings(FOLDER)
    assert again.floating and again.floatPlace == place and again.menuBarStyle == "silhouette"
    s.floatAway = True
    x.render()
    assert not f.isVisible()
    s.floatAway = False
    x.render()
    assert f.isVisible() and f.body() == at


def test_back():
    drag(QPointF(area.center().x(), area.bottom() + 20), let_go=False)
    assert f.windowOpacity() < 0.5, "over the taskbar it shows what letting go does"
    go(mouse[0].x(), mouse[0].y(), False, 0.1)
    assert not s.floating and not f.isVisible() and x.strip.isVisible()


def test_strip():
    for style, digits in (("bars", 0), ("pals", 1), ("line", 1)):
        s.menuBarStyle = style
        spin(0.1)
        bar, right, _ = win.taskbar()
        g = QRectF(x.strip.geometry())
        assert g.right() <= right and g.height() == bar.height() and g.width() >= x.figures.width, (style, g)
        assert not x.strip.grab().isNull()
    x.figures.play("claude", False)
    assert x.figures.stage.scene[0] == "pet"


def test_free_spot():
    apps = [("StartButton", 0, 55), ("Appid: a", 55, 600)]
    spot = lambda items, right=1674, width=119: win.free_spot(right, width, items)  # noqa: E731
    assert spot(None) == spot([]) == spot(apps) == 1674
    assert spot(apps + [("WidgetsButton", 1510, 1662)]) == 1510, "beside the widgets"
    assert spot([("WidgetsButton", 8, 160), ("StartButton", 700, 745)]) == 1674, "centered: they are far left"
    assert spot([("WidgetsButton", 1400, 1500)]) == 1674, "wide enough between the two"
    assert spot(apps + [("Appid: b", 600, 1400), ("WidgetsButton", 1510, 1662)]) is None
    assert spot(apps + [("Appid: b", 600, 1391), ("WidgetsButton", 1510, 1662)]) == 1510, "just fits"
    assert spot(apps + [("Appid: b", 600, 1600)]) is None
    tray = [("SystemTrayIcon", 1646, 1678), ("NotifyItemIcon", 1678, 1710), ("SystemTrayIcon", 1806, 1876)]
    assert spot(apps + tray) == 1646, "one more icon than its window knows of"
    assert spot(apps + tray + [("WidgetsButton", 1482, 1634)]) == 1482 and spot(apps + tray, 1640) == 1640


def test_widgets():
    """The strip on this PC's taskbar, with others put on it."""
    bar, right, _ = win.taskbar()
    n, strip = x.strip.neighbours, x.strip
    look, n.PAUSE = n.look, 0

    def put(answer):
        n.look = answer
        n.stir()
        for _ in range(3):  # one may still be on its way with the old answer
            strip.place()
            spin(0.06)
        return strip.geometry()
    try:
        plain = put(lambda: None)
        assert strip.isVisible() and abs(right - plain.right()) <= 6
        for wide in (130, 90, 170):  # the weather gets longer and shorter
            g = put(lambda: [("StartButton", 0, 40), ("WidgetsButton", right - 10 - wide, right - 10)])
            assert strip.isVisible() and g.right() < right - 10 - wide and right - 10 - wide - g.right() <= 6 and g.width() == plain.width()
        assert put(lambda: [("StartButton", 0, 40)]) == plain, "switched off"
        put(lambda: [("Appid: a", 0, right - 200), ("WidgetsButton", right - 160, right - 10)])
        assert not strip.isVisible() and not x.anchor().isEmpty(), "only the icon stays, and still opens"
        assert put(lambda: [("StartButton", 0, 40)]) == plain and strip.isVisible()

        # Centered, or without widgets, by a choice in the settings: at once.
        real, n.PAUSE = win.taskbar_choices, 0.05
        put(lambda: [("WidgetsButton", right - 140, right - 10)])
        for _ in range(8):  # until it rests
            strip.place()
            spin(0.06)
        try:
            n.look = lambda: [("WidgetsButton", 4, 100)]
            strip.place()
            spin(0.06)
            assert strip.geometry() != plain, "nothing says that it moved"
            win.taskbar_choices = lambda: (1, 1)
            for _ in range(33):  # the answer comes from another thread
                strip.place()
                spin(0.06)
                if strip.geometry() == plain:
                    break
            assert strip.geometry() == plain
        finally:
            win.taskbar_choices, n.PAUSE = real, 0
        assert isinstance(real(), tuple)

        # Read while it slides: followed to where it rests, told only once.
        at = [right - 60]
        put(lambda: [("WidgetsButton", at[0] - 130, at[0])])
        n.stir()
        for at[0] in (right - 50, right - 40, right - 30, right - 20, right - 10):
            strip.place()
            spin(0.1)
        strip.place()
        spin(0.1)
        assert 0 < right - 140 - strip.geometry().right() <= 6

        # Once or twice without an answer changes nothing; then do without.
        beside = put(lambda: [("WidgetsButton", right - 140, right - 10)])

        def broken(): raise OSError("Explorer is gone")
        n.PAUSE = 100
        n.asked = -1e9
        assert put(broken) == beside
        for _ in range(3):
            n.asked = -1e9
            strip.place()
            spin(0.1)
        assert strip.geometry() == plain and strip.isVisible()
    finally:
        n.look, n.PAUSE = look, win.Neighbours.PAUSE


def test_neighbours_ask_little():
    asked, answers = [], []
    n = win.Neighbours(lambda work, done: answers.append((work, done)), lambda: None, lambda: asked.append(1) or [])

    def answer():
        work, done = answers.pop()
        done(work(), None)
    clock, real = [100.0], win.time.monotonic
    win.time.monotonic = lambda: clock[0]
    try:
        assert n.get("a") is None and not n.known and len(answers) == 1
        n.get("a")
        assert len(answers) == 1, "one question at a time"
        answer()
        assert n.known and n.get("a") == [] and not answers

        def beats(seconds, key):  # the app asks once a second
            before = len(asked)
            for _ in range(seconds):
                clock[0] += 1
                n.get(key)
                if answers:
                    answer()
            return len(asked) - before
        beats(5, "a")
        assert beats(60, "a") == 6, "at rest, every ten seconds"
        clock[0] += 0.5
        n.get("b")
        clock[0] += 0.5
        answers and answer()
        assert 2 <= beats(6, "b") <= 4, "a change is followed for some seconds"
        assert beats(60, "b") == 6
        clock[0] += 11
        n.get("b")
        assert len(answers) == 1
        n.items = [("WidgetsButton", 1, 2)]
        clock[0] += 6
        assert n.get("b") is None and len(answers) == 1, "Explorer hangs: do without, and do not pile up"
        answer()
        assert n.get("b") == []
    finally:
        win.time.monotonic = real


def test_real_taskbar():
    """What is there now can be read, or nothing is; never on the main thread."""
    out = []
    x.store.background(real_items, lambda *found: out.append(found))
    end = time.time() + 15
    while not out and time.time() < end:
        spin(0.05)
    items, error = out[0]
    assert error is None and (items is None or all(a < b for _, a, b in items)), out
    if sys.getwindowsversion().build >= 22000 and items is not None:
        assert any(id == "StartButton" for id, _, _ in items), items


def test_no_claude():
    """Asked to sign in without Claude Code: told in the app, no console."""
    from hmu import store as T, text
    st, started, opened = x.store, [], []
    find, popen, browse, read, korean = T.find_claude, T.subprocess.Popen, T.webbrowser.open, st.claude.read, text.KOREAN
    T.subprocess.Popen, T.webbrowser.open = lambda *a, **k: started.append(a[0]), opened.append

    def signed_out(): raise T.Problem("signedOut", text.SIGNED_OUT)
    st.claude.read = signed_out
    snapshot, st.states["claude"].snapshot = st.states["claude"].snapshot, None
    try:
        st._answered("claude", None, T.Problem("signedOut", text.SIGNED_OUT))
        x.popover.close_()
        x.show_popover()
        spin(0.1)
        panel = x.popover.panel
        T.find_claude = lambda: None
        click(panel, text.t("Claude Code로 로그인", "Sign in via Claude Code"))
        assert not started and st.states["claude"].connection == ("setup", "noClaude", text.NO_CLAUDE)
        for text.KOREAN, label, words in ((True, "설치 안내 열기", "설치"), (False, "How to install", "Install")):
            assert words in text.message(text.NO_CLAUDE)
            panel.refresh()
            spin(0.1)
            click(panel, label)
        text.KOREAN = korean
        assert opened == [T.CLAUDE_SETUP] * 2 and T.CLAUDE_SETUP.startswith("https://code.claude.com/docs/")
        st._answered("claude", None, T.Problem("signedOut", text.SIGNED_OUT))
        assert st.states["claude"].connection[1] == "noClaude", "it stays until it is installed"
        T.find_claude = lambda: r"C:\a b\claude.exe"
        st._answered("claude", None, T.Problem("signedOut", text.SIGNED_OUT))
        assert st.states["claude"].connection[1] == "signedOut" and not st.no_claude
        st.open_claude()
        assert started == [r'cmd /k ""C:\a b\claude.exe""']
    finally:
        T.find_claude, T.subprocess.Popen, T.webbrowser.open, st.claude.read, text.KOREAN = find, popen, browse, read, korean
        st.states["claude"].snapshot, st.states["claude"].connection = snapshot, ("connected", None, None)
        x.popover.close_()


def test_nobody_folds_it():
    """The bars fold with a click on their button and with nothing else."""
    rows = s.floatRows
    s.floating = True
    spin(0.2)
    for change in (lambda: x.store.changed.emit(), x.render, x._screens, x._beat, lambda: s.toggle("floatHouse"), lambda: s.toggle("floatHouse"),
                   lambda: setattr(s, "floatFolded", True), lambda: setattr(s, "floatFolded", False), x.reopen, f.panel.open_settings, f.panel.close_settings):
        change()
        spin(0.05)
        assert s.floatRows == rows
    p = f.panel
    for h in [h for h in p.hits if h[1] is None or h[3] or h[4]]:  # titles and the like: moving over and letting go
        qt.sendEvent(p, QMouseEvent(QEvent.MouseMove, h[0].center(), p.mapToGlobal(h[0].center()), Qt.NoButton, Qt.NoButton, Qt.NoModifier))
        qt.sendEvent(p, QMouseEvent(QEvent.MouseButtonRelease, h[0].center(), p.mapToGlobal(h[0].center()), Qt.LeftButton, Qt.NoButton, Qt.NoModifier))
        assert s.floatRows == rows
    click(p, "막대 접기" if A.text.KOREAN else "Fold the bars")
    assert s.floatRows is False
    s.floatRows = True
    s.floating = False
    spin(0.1)


def test_update_waits():
    """An update does not go in under someone's hands, and can be asked for."""
    st = x.store
    x.popover.close_()
    assert st.may_restart() and st.restart == x.quit
    x.show_popover()
    spin(0.1)
    assert not st.may_restart()
    asked = []
    st.install_update, st.update = lambda: asked.append(1), "99.0"
    try:
        x.popover.panel.refresh()
        spin()
        click(x.popover.panel, "업데이트" if A.text.KOREAN else "Update")
        assert asked == [1]
        st.updating = "getting"
        x.popover.panel.refresh()
        spin()
        assert not any(str(h[6]) in ("업데이트", "Update") for h in x.popover.panel.hits)
    finally:
        del st.install_update
        st.update = st.updating = None
    x.popover.close_()
    spin(0.3)
    st.states["codex"].connection, was = ("connecting", None, None), st.states["codex"].connection
    assert not st.may_restart(), "a sign-in is open in the browser"
    st.states["codex"].connection = was
    s.floating = True
    spin(0.2)
    f.hovering = False
    assert st.may_restart()
    f.panel.open_settings()
    assert not st.may_restart()
    f.panel.close_settings()
    s.floating = False
    spin(0.1)


def test_broken_settings():
    folder = Path(tempfile.mkdtemp())
    for content in ("{", "[]", '{"menuBarStyle": 5, "floatPlace": "x", "floatOpacity": "a", "showHouse": null}'):
        (folder / "settings.json").write_text(content)
        t = S.Settings(folder)
        assert t.menuBarStyle == "line" and t.floatPlace == [] and t.floatOpacity == 1 and t.showHouse is True


if __name__ == "__main__":
    for name, test in list(globals().items()):
        if name.startswith("test_"):
            test()
            print("ok", name[5:], flush=True)
    x.store.quitting = True
    sys.stdout.flush()
    os._exit(0)
