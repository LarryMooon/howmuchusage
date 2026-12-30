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
win.front_is_ours = lambda: True
win.fullscreen_over_taskbar = lambda: False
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
