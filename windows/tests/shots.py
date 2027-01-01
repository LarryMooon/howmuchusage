"""Pictures of the windows with example values, to look at. Nothing appears on
the screen. Run: python -X utf8 shots.py <folder> [ko]"""
import ctypes
import os
import sys
import tempfile
import time
from pathlib import Path

os.environ.setdefault("QT_SCALE_FACTOR", "2")
if "ko" in sys.argv:
    ctypes.windll.kernel32.GetUserDefaultUILanguage = lambda: 0x412
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from PySide6.QtCore import QRectF, Qt  # noqa: E402
from PySide6.QtGui import QColor, QImage, QPainter  # noqa: E402
from PySide6.QtWidgets import QApplication  # noqa: E402

qt = QApplication([])
from hmu import app as A, models as M, settings as S, text, win  # noqa: E402
from hmu.house import Child, Session  # noqa: E402

out, dark = Path(sys.argv[1]), [True]
out.mkdir(parents=True, exist_ok=True)
win.light = lambda system=False: not dark[0]
win.nobody_there = lambda: False
win.still = lambda: False
win.taskbar_items = lambda: None
W = M.Window


def spin(seconds):
    end = time.time() + seconds
    while time.time() < end:
        qt.processEvents()
        time.sleep(0.002)


def bar(x, name):
    """The figures as the taskbar has them."""
    f, zoom = x.figures, 1.25
    image = QImage(round((f.width * zoom + 16) * 2), 80, QImage.Format_ARGB32_Premultiplied)
    image.setDevicePixelRatio(2)
    image.fill(QColor(0x2B3340 if dark[0] else 0xE6EBF2))
    p = QPainter(image)
    p.translate(8, (40 - 22 * zoom) / 2)
    p.scale(zoom, zoom)
    f.paint(p, x.bar_colors)
    p.end()
    image.save(str(out / name))


for dark[0] in (True, False):
    tone, now = "dark" if dark[0] else "light", time.time()
    s = S.Settings(Path(tempfile.mkdtemp()))
    s.hasLaunchedBefore, s.seenNews, s.claudeConnected, s.claudeAutoRefresh = True, S.NEWS, True, True
    s.menuBarStyle, s.palNumbers, s.autoUpdate = "line", True, False
    x = A.App(s)
    for w in (x.popover, x.floating, x.strip):
        w.setAttribute(Qt.WA_DontShowOnScreen)
    st = x.store
    two = lambda a, b: [W("session", a, now + 7000, 300), W("weekly", b, now + 3e5, 10080)]  # noqa: E731
    st.sessions = [Session("a", "claude", "shop", "shop", "working", [Child("k", "errand"), Child("l", "errand")]), Session("b", "codex", "site", "site", "working"),
                   Session("c", "antigravity", "game", "game", "working", [Child("m", "scout")])]
    for p, snap in (("claude", M.Snapshot("claude", two(28, 46), "claudeOAuth", now)), ("codex", M.Snapshot("codex", two(2, 93), "codexAppServer", now)),
                    ("antigravity", M.Snapshot("antigravity", [*two(19, 34), W("model", 60, now + 2e5, 10080, "Claude·GPT")], "antigravityStatusline", now, "Pro"))):
        st.states[p].snapshot, st.states[p].connection = snap, ("connected", None, None)
    st.now = now
    for n, services in ((2, ["claude", "codex"]), (3, ["claude", "codex", "antigravity"])):
        s.services = services
        for style in text.STYLES:
            s.menuBarStyle = style
            x.render()
            spin(0.05)
            bar(x, f"bar-{n}-{style}-{tone}.png")
        s.menuBarStyle = "line"
        x.render()
        x.show_popover()
        spin(1.5)
        x.popover.grab().save(str(out / f"popover-{n}-{tone}.png"))
        x.popover.panel.open_settings()
        x.popover.panel.more = True
        x.popover.panel.agy_connected = n == 3
        x.popover.panel.refresh()
        spin(0.2)
        x.popover.grab().save(str(out / f"settings-{n}-{tone}.png"))
        x.popover.panel.close_settings()
        x.popover.close_()
        s.floating, s.floatRows = True, False
        x.render()
        spin(0.4)
        x.floating.panel.grab().save(str(out / f"floating-{n}-{tone}.png"))
        s.floating, s.floatRows = False, True
        x.render()
    st.states["antigravity"].snapshot, st.states["antigravity"].connection = None, ("setup", "agyOut", text.AGY_OUT)
    s.showHouse = False
    x.show_popover()
    spin(0.3)
    x.popover.grab().save(str(out / f"connect-{tone}.png"))
    x.popover.close_()
    st.quitting = True
print(len(list(out.glob("*.png"))), "pictures")
sys.stdout.flush()
os._exit(0)
