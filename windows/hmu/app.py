"""StatusItemController.swift and FloatingWindow.swift: the figures on the
taskbar, the popover over them, and the window that stays on top.

Windows has no menu bar for programs. The figures sit on the taskbar instead,
left of the clock, and the animal's face among the notification icons."""
import time
import webbrowser
from contextlib import contextmanager

from PySide6.QtCore import QEasingCurve, QObject, QPointF, QRect, QRectF, Qt, QTimer, QVariantAnimation
from PySide6.QtGui import QAction, QColor, QCursor, QKeySequence, QPainter, QShortcut
from PySide6.QtWidgets import QApplication, QMenu, QSystemTrayIcon, QWidget

from . import figures, runners, text, win
from .house_view import HouseCanvas
from .models import Workload
from .panels import AUTHOR, NewsPanel, UsagePanel
from .settings import NEWS
from .store import Store
from .text import t
from .ui import SHADOW, Colors, Sheet, icon


class Strip(QWidget):
    """The figures on the taskbar."""

    def __init__(self, app):
        super().__init__(None, Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus | Qt.NoDropShadowWindowHint)
        self.setAttribute(Qt.WA_TranslucentBackground)
        self.setAttribute(Qt.WA_ShowWithoutActivating)
        self.setWindowTitle("Howmuchusage")
        self.app, self.zoom = app, 1.25
        self.neighbours = win.Neighbours(app.store.background, self.place)
        self.hover = QTimer(self, singleShot=True, interval=700, timeout=self._pet)

    def place(self):
        """Left of the notification area, and of the widgets when they are
        there; it moves and hides with the taskbar. Without room between them
        and the app buttons only the icon stays."""
        spot = None if self.app.settings.floating or win.fullscreen_over_taskbar() else win.taskbar()
        if not spot:
            return self.hide()
        bar, right, _ = spot
        self.zoom = max(1, min(1.6, bar.height() * 0.69 / figures.HEIGHT))
        w = round(self.app.figures.width * self.zoom) + 8
        items = self.neighbours.get((bar, right, w, win.taskbar_choices()))
        if not self.neighbours.known:
            return self.hide()  # a moment, instead of a flash over the widgets
        right = win.free_spot(right, w + 4, items)
        if right is None:
            return self.hide()
        rect = QRect(round(right) - w - 4, round(bar.y()), w, round(bar.height()))
        if self.geometry() != rect:
            self.setGeometry(rect)
        if self.isHidden():
            self.show()
        win.raise_window(self)

    def paintEvent(self, _):
        p = QPainter(self)
        # Not quite nothing, so that the gaps take clicks too.
        p.fillRect(self.rect(), self.app.bar_colors.ink(0.05 if self.underMouse() else 0.006))
        p.translate(4, (self.height() - figures.HEIGHT * self.zoom) / 2)
        p.scale(self.zoom, self.zoom)
        self.app.figures.paint(p, self.app.bar_colors)

    def _pet(self):
        # Passing over on the way elsewhere is not petting.
        x = (self.mapFromGlobal(QCursor.pos()).x() - 4) / self.zoom
        self.app.figures.play(self.app.figures.provider_at(x), False)

    def enterEvent(self, _): self.hover.start(); self.update()
    def leaveEvent(self, _): self.hover.stop(); self.update()

    def mousePressEvent(self, e):
        self.hover.stop()
        if e.modifiers() & Qt.AltModifier and self.app.settings.runner_look:
            self.app.figures.play(self.app.figures.provider_at((e.position().x() - 4) / self.zoom), True)
        elif e.button() in (Qt.LeftButton, Qt.RightButton):
            self.app.toggle_popover()


class Popover(Sheet):
    """Closes with a click anywhere else, or when another app comes forward."""

    def __init__(self, app, stays=0.0):
        super().__init__(12, focus=True)
        self.app, self.stays, self.panel = app, stays, None
        self.shown_at = self.closed_at = 0.0
        self.watch = QTimer(self, interval=30, timeout=self._watch)
        self.held = self.was_ours = False
        self.front = None

    def set_panel(self, panel):
        self.panel = panel
        panel.move(SHADOW, SHADOW)
        panel.resized.connect(self.fit)

    def fit(self):
        """Over the figures, its arrow on their middle."""
        a = self.app.anchor()
        w, h = self.panel.width(), self.panel.height()
        free = win.screen_at(a.center()).availableGeometry()
        up = a.center().y() < free.center().y()
        x = max(free.left() + 8, min(a.center().x() - w / 2, free.right() - w - 8))
        y = max(a.bottom(), free.top()) + 11 if up else min(a.top(), free.bottom() + 1) - 11 - h
        y = max(free.top() + 4, y)
        self.place(x, y, w, h, max(24, min(w - 24, a.center().x() - x)), up)

    def open(self):
        self.panel.refresh()
        self.fit()
        self.shown_at, self.held = time.time(), any(win.buttons())
        self.front, self.was_ours = win.user.GetForegroundWindow(), False
        self.show()
        self.watch.start()

    def close_(self):
        self.watch.stop()
        self.hide()

    def _watch(self):
        down, was = any(win.buttons()), self.held
        self.held = down
        if self.app.busy or not self.isVisible():
            return
        age = time.time() - self.shown_at
        at = win.pointer()[0].toPoint()
        inside = any(w.isVisible() and w.frameGeometry().contains(at) for w in QApplication.topLevelWidgets())
        # Windows may refuse to bring it forward; only a switch away counts.
        front, ours = win.user.GetForegroundWindow(), win.front_is_ours()
        left = not ours and (self.was_ours or front != self.front)
        self.was_ours = self.was_ours or ours
        if (down and not was and not inside and age > self.stays) or (left and not self.stays and age > 0.5):
            self.closed_at = time.time()
            self.close_()
        elif left and age <= 0.5:
            self.front, self.was_ours = front, False  # news of the switch before


class FoldedBar(QWidget):
    """The window folded to one line. A click opens it, a drag moves it."""

    def __init__(self, parent, app):
        super().__init__(parent)
        self.app = app
        self.setToolTip(t("눌러서 펼치기, 끌어서 옮기기", "Click to open, drag to move"))

    def fit(self):
        self.resize(round(self.app.figures.width) + 38, 32)
        return self.size()

    def paintEvent(self, _):
        p, c = QPainter(self), self.app.colors
        p.save()
        p.translate(11, 5)
        self.app.figures.paint(p, c)
        p.restore()
        p.setRenderHint(QPainter.Antialiasing)
        icon(p, "expand", self.width() - 17, 16, 8.5, c.tertiary, 1.4)

    def mousePressEvent(self, e):
        if e.button() == Qt.LeftButton:
            self.app.floating.drag(lambda: setattr(self.app.settings, "floatFolded", False))


class Floating(Sheet):
    """Whether it is out, folded or see-through is kept in the settings, and
    this class only follows them, so every gesture takes the same path."""

    def __init__(self, app):
        super().__init__(14)
        self.app, self.settings = app, app.settings
        self.panel, self.fold = UsagePanel(self, app, True), FoldedBar(self, app)
        self.panel.move(SHADOW, SHADOW)
        self.fold.move(SHADOW, SHADOW)
        self.panel.resized.connect(self.fit)
        self.corner, self.dragging, self.hovering = None, False, False
        self.fading = QVariantAnimation(self, duration=180, valueChanged=self.setWindowOpacity)
        self.sliding = QVariantAnimation(self, duration=160, easingCurve=QEasingCurve.OutCubic, valueChanged=lambda at: self._put(QRectF(at, self._frame().size())))

    def _frame(self): return self.body()
    def _put(self, r): self.place(r.x(), r.y(), r.width(), r.height())
    def _size(self): return self.fold.fit() if self.settings.floatFolded else self.panel.size()

    @property
    def shows_figures(self): return self.settings.floating and not self.settings.floatAway and (self.settings.floatFolded or self.panel.figures_shown)

    @property
    def in_use(self): return self.isVisible() and (self.dragging or self.hovering or self.panel.show_settings)

    def apply(self):
        """Makes the window what the settings say."""
        s = self.settings
        if not s.floating or s.floatAway:
            self.panel.show_settings = self.panel.adjusting = self.hovering = False
            if self.isVisible():
                self.hide()
            if not s.floating and s.floatAway:
                s.floatAway = False  # whenever it comes out again, it is seen
            return
        if s.floatFolded:
            self.panel.show_settings = self.panel.adjusting = False
        self.set_colors(self.app.colors)
        self.panel.colors = self.app.colors
        self.panel.setVisible(not s.floatFolded)
        self.fold.setVisible(s.floatFolded)
        if s.floatFolded:
            self.fold.update()
        else:
            self.panel.refresh()
        if self.isVisible():
            self.fit()
        else:
            if not self.dragging:
                self._restore()
            self.setWindowOpacity(1 if self.dragging else s.floatOpacity)
            self.show()
        self.fade()

    # Size and place

    def fit(self):
        """The corner nearest to the edges of the screen stays put."""
        size, old = self._size(), self._frame()
        if not self.settings.floating or (round(old.width()), round(old.height())) == (size.width(), size.height()):
            return
        self.sliding.stop()
        # While it is held, the title stays under the pointer.
        right, bottom = (False, False) if self.dragging else self.corner or self._nearest(old)
        new = QRectF(old.right() - size.width() if right else old.x(), old.bottom() - size.height() if bottom else old.y(), size.width(), size.height())
        self._put(new if self.dragging else self._inside(new))

    def _area(self, r): return QRectF(win.screen_at(r.center()).availableGeometry())

    def _nearest(self, r):
        a = self._area(r)
        return r.center().x() > a.center().x(), r.center().y() > a.center().y()

    def _inside(self, r):
        a = self._area(r)
        return QRectF(max(a.left(), min(r.x(), a.right() - r.width())), max(a.top(), min(r.y(), a.bottom() - r.height())), r.width(), r.height())

    def stay_on_screen(self):
        if self.isVisible() and not self.dragging:
            r = self._frame()
            if self._inside(r) != r:
                self._put(self._inside(r))

    def _settle(self):
        """Near an edge it lines up with it, a little inside."""
        now, reach, gap = self._frame(), 28, 12
        r, a = self._inside(now), self._area(now)
        if r.left() - a.left() < reach: r.moveLeft(a.left() + gap)
        elif a.right() - r.right() < reach: r.moveRight(a.right() - gap)
        if r.top() - a.top() < reach: r.moveTop(a.top() + gap)
        elif a.bottom() - r.bottom() < reach: r.moveBottom(a.bottom() - gap)
        self.corner = self._nearest(r)
        self._remember(r)
        if r != now:
            self.sliding.setStartValue(now.topLeft())
            self.sliding.setEndValue(r.topLeft())
            self.sliding.start()

    def _remember(self, r):
        right, bottom = self.corner or self._nearest(r)
        self.settings.floatPlace = [int(right), int(bottom), round(r.right() if right else r.left()), round(r.bottom() if bottom else r.top())]

    def _restore(self):
        size, place = self._size(), self.settings.floatPlace
        if not place:
            a = QRectF(QApplication.primaryScreen().availableGeometry())
            self.corner, r = (True, False), QRectF(a.right() - size.width() - 12, a.top() + 12, size.width(), size.height())
        else:
            right, bottom, x, y = place
            self.corner = bool(right), bool(bottom)
            r = self._inside(QRectF(x - size.width() if right else x, y - size.height() if bottom else y, size.width(), size.height()))
        self._put(r)

    # Out of the taskbar and back

    def take_out(self, start=None):
        """With `start`, a drag that has just begun there."""
        s, old = self.settings, self.app.popover.body() if self.app.popover.isVisible() else None
        self.panel.show_settings = False
        self.panel.colors = self.app.colors
        s.floatAway = s.floatFolded = False
        self.panel.refresh()
        size = self.panel.size()
        self.dragging = start is not None
        if old and start:
            # Where the popover was, but the title under the pointer.
            self.corner = None
            self._put(QRectF(min(max(start.x() - size.width() + 40, old.left()), start.x() - 60), old.top(), size.width(), size.height()))
        s.floating = True
        self.app.render()
        if start:
            self.drag(at=start, threshold=0)

    def drag(self, click=lambda: None, threshold=4, at=None):
        grip = QPointF()
        over = False

        def begin(start):
            nonlocal grip
            self.sliding.stop()
            self.dragging, grip = True, start - self._frame().topLeft()

        def move(at):
            nonlocal over
            self.move(round(at.x() - grip.x()) - SHADOW, round(at.y() - grip.y()) - SHADOW)
            # Over the taskbar it shows that letting go puts it back.
            now = win.on_taskbar(at)
            if now != over:
                over = now
                self.fading.stop()
                self.setWindowOpacity(0.45 if now else 1)

        def end(moved):
            self.dragging = False
            if not moved:
                return click()
            if over:
                self.settings.floating = False
            else:
                self._settle()
            self.fade()
        win.Follow(threshold, begin, move, end, at)

    # Opacity

    def fade(self):
        """See-through while working elsewhere, solid under the pointer."""
        if self.dragging or not self.isVisible():
            return
        goal = 1.0 if self.hovering and not self.panel.adjusting else self.settings.floatOpacity
        if self.panel.adjusting:
            self.fading.stop()
            return self.setWindowOpacity(goal)
        if abs(self.windowOpacity() - goal) > 0.005 and not (self.fading.state() == self.fading.State.Running and self.fading.endValue() == goal):
            self.fading.stop()
            self.fading.setStartValue(self.windowOpacity())
            self.fading.setEndValue(goal)
            self.fading.start()

    def enterEvent(self, _): self.hovering = True; self.fade()
    def leaveEvent(self, _): self.hovering = False; self.fade()

    def contextMenuEvent(self, e):
        if self.settings.floatFolded or self.panel.figures_shown:
            self.app.floating_menu().exec(e.globalPos())


class App(QObject):
    def __init__(self, settings, store=None):
        super().__init__()
        self.settings = settings
        self.store = store or Store(settings, HouseCanvas.any_visible)
        self.figures = figures.Figures(self.store)
        self.busy = self.unseen = self.still = self.easy = self.was_floating = False
        self.workload, self._times = Workload(), None
        self.colors, self.bar_colors = Colors(not win.light()), Colors(not win.light(True))
        self.icon_key, self._queued = None, False

        self.popover = Popover(self)
        self.popover.set_panel(UsagePanel(self.popover, self, False))
        self.news = None
        self.floating = Floating(self)
        self.strip = Strip(self)
        self.tray = QSystemTrayIcon(self)
        self.tray.activated.connect(self._tray)
        for keys, action in (("Ctrl+R", self.store.refresh_now), ("Ctrl+Q", self.quit), ("Esc", self._escape)):
            QShortcut(QKeySequence(keys), self.popover, action)

        self.store.may_restart, self.store.restart = self.nobody_looks, self.quit
        self.store.changed.connect(self.queue)
        settings.changed.connect(self.queue)
        self.figures.moved.connect(self._figures_moved)
        self._beat_turn = 0
        self.beat = QTimer(self, interval=1000, timeout=self._beat)
        for signal in (self.app.screenAdded, self.app.screenRemoved, self.app.primaryScreenChanged):
            signal.connect(lambda *_: QTimer.singleShot(500, self._screens))

    @property
    def app(self): return QApplication.instance()

    def start(self):
        self.store.start()
        self.render()
        self.tray.show()
        self.beat.start()
        self._watch_front()
        s = self.settings
        if not s.hasLaunchedBefore:
            # Everything is new to a new user.
            s.hasLaunchedBefore, s.seenNews = True, NEWS
            QTimer.singleShot(600, self.show_popover)
        else:
            QTimer.singleShot(4000, self._news_if_due)

    def nobody_looks(self):
        """An update may go in: no window or menu is open or in use, and no sign-in."""
        if self.busy or self.popover.isVisible() or self.news and self.news.isVisible() or any(s.connection[0] == "connecting" for s in self.store.states.values()):
            return False
        return not self.floating.in_use

    def quit(self):
        self.store.shutdown()
        self.tray.hide()
        self.app.quit()

    # Following store and settings

    def queue(self):
        """Many changes, one redraw."""
        if not self._queued:
            self._queued = True
            QTimer.singleShot(0, self.render)

    def render(self):
        self._queued = False
        s = self.settings
        self.still = s.reduceMotion or win.still()
        if self.was_floating != s.floating:
            self.was_floating = s.floating
            if s.floating:  # one of the two is enough
                self.popover.close_()
        for sheet in (self.popover, self.news):
            if sheet:
                sheet.set_colors(self.colors)
                sheet.panel.colors = self.colors
                if sheet.isVisible():
                    sheet.panel.refresh()
        on = not self.unseen and (self.floating.shows_figures if s.floating else True)
        self.figures.easy = self.easy
        self.figures.update(self.still, on, s.floating)
        self.floating.apply()
        self.strip.place()
        self._show_icon()

    def _figures_moved(self):
        if not self.settings.floating:
            self.strip.update()
        elif self.settings.floatFolded:
            self.floating.fold.update()
        elif self.floating.panel.figures_shown:
            self.floating.panel.update(0, 0, self.floating.panel.width(), 36)

    def _show_icon(self):
        """The animal's face; it still tells when something runs out."""
        levels = [line.level for p in self.store.visible for line in self.store.lines(p)]
        c = self.bar_colors
        tint = "red" if "critical" in levels else "orange" if "warning" in levels else "primary"
        key = (self.settings.claudeRunner, tint, c.dark)
        if key != self.icon_key:
            self.icon_key = key
            self.tray.setIcon(figures.face_icon(self.settings.claudeRunner, QColor((runners.critical if tint == "red" else runners.warning)(c.dark)) if tint != "primary" else c.primary))
        tip = figures.tooltip(self.store)
        if self.tray.toolTip() != tip:
            self.tray.setToolTip(tip)
        if self.strip.toolTip() != tip:
            self.strip.setToolTip(tip)

    def _beat(self):
        """Once a second: the taskbar's place, colors, and who is there."""
        self._beat_turn += 1
        if not self.settings.floating:
            self.strip.place()
        if self._beat_turn % 5 == 0:
            self._look_at_load()
        if self._beat_turn % 3:
            return
        dark, bar = not win.light(), not win.light(True)
        gone = win.nobody_there()
        if (dark, bar, gone) != (self.colors.dark, self.bar_colors.dark, self.unseen):
            back = self.unseen and not gone
            self.colors, self.bar_colors, self.unseen = Colors(dark), Colors(bar), gone
            self.render()
            if back:
                QTimer.singleShot(4000, self._news_if_due)

    def _look_at_load(self):
        """The PC is busy and the user wants fewer frames then."""
        s = self.settings
        # Nothing to spare where nothing moves.
        if s.easeWhenBusy and not self.still and (s.has_characters or HouseCanvas.any_visible()):
            last, self._times = self._times, win.system_times()
            if last and self._times and self._times[1] > last[1]:
                self.workload.note((self._times[0] - last[0]) / (self._times[1] - last[1]), win.saving_power(), 5.0)
            easy = self.workload.busy
        else:
            self.workload, self._times, easy = Workload(), None, False
        if easy != self.easy:
            self.easy = self.store.easy = easy
            HouseCanvas.ease(easy)
            self.render()

    def _watch_front(self):
        """The taskbar covers the strip when it comes forward; do not wait for
        the next second then."""
        import ctypes
        kind = ctypes.WINFUNCTYPE(None, ctypes.c_void_p, ctypes.c_uint, ctypes.c_void_p, ctypes.c_long, ctypes.c_long, ctypes.c_uint, ctypes.c_uint)

        def look_again():
            self.strip.neighbours.stir()
            if not self.settings.floating:
                self.strip.place()

        def front(*_):
            if not self.settings.floating:
                QTimer.singleShot(0, self.strip.place)
            QTimer.singleShot(700, look_again)  # perhaps it has a new button, which slides in
        self._front_hook = kind(front)
        win.user.SetWinEventHook.argtypes = (ctypes.c_uint, ctypes.c_uint, ctypes.c_void_p, kind, ctypes.c_uint, ctypes.c_uint, ctypes.c_uint)
        win.user.SetWinEventHook.restype = ctypes.c_void_p
        win.user.SetWinEventHook(3, 3, None, self._front_hook, 0, 0, 0)

    def _screens(self):
        self.floating.stay_on_screen()
        self.render()

    # The popover

    def anchor(self):
        """What the popover belongs to, on the screen."""
        if self.strip.isVisible():
            return QRectF(self.strip.geometry())
        r = QRectF(self.tray.geometry())
        if r.width() > 0 and QApplication.screenAt(r.center().toPoint()):
            return r
        a = QApplication.primaryScreen().availableGeometry()
        return QRectF(a.right() - 60, a.bottom() + 1, 40, 40)

    def show_popover(self):
        if self.popover.isVisible():
            return
        self.close_news()
        self.store.opened()
        self.popover.open()
        self.popover.activateWindow()

    def toggle_popover(self):
        if self.popover.isVisible():
            self.popover.close_()
        elif time.time() - self.popover.closed_at > 0.3:  # else this very click closed it
            self.show_popover()

    def _escape(self):
        panel = self.popover.panel
        panel.close_settings() if panel.show_settings else self.popover.close_()

    def take_out(self, start=None):
        self.floating.take_out(start)
        self.popover.close_()

    def drag_out(self):
        """A press on the popover's title: dragged, it becomes the window."""
        begun = []

        def begin(start):
            begun.append(start)
        follow = win.Follow(4, begin, lambda at: None, lambda moved: None)

        def look():
            if begun:
                timer.stop()
                follow.timer.stop()
                self.take_out(begun[0])
            elif win.Follow.now is not follow:
                timer.stop()
        timer = QTimer(follow, interval=8, timeout=look)
        timer.start()

    def reopen(self):
        """Started again: brings the usage to the front."""
        if self.settings.floating:
            self.store.opened()
            self.settings.floatAway = False
            self.render()
            win.raise_window(self.floating)
        else:
            self.show_popover()

    # News

    def _news_if_due(self):
        if self.settings.seenNews >= NEWS or self.news or self.popover.isVisible() or self.unseen:
            return
        self.settings.seenNews = NEWS
        self.news = Popover(self, stays=3.0)
        self.news.set_colors(self.colors)
        self.news.set_panel(NewsPanel(self.news, self, self.close_news))
        self.news.panel.colors = self.colors
        self.news.setAttribute(Qt.WA_ShowWithoutActivating)
        self.news.open()

    def close_news(self):
        if self.news:
            HouseCanvas.every.remove(self.news.panel.house)
            self.news.close_()
            self.news.deleteLater()
            self.news = None

    # Menus

    def menu(self):
        m = QMenu()
        m.aboutToShow.connect(lambda: setattr(self, "busy", True))
        # The click that closes it must not close the popover as well.
        m.aboutToHide.connect(lambda: QTimer.singleShot(100, lambda: setattr(self, "busy", False)))
        self._menu = m
        return m

    @contextmanager
    def dialog(self):
        self.busy = True
        try:
            yield
        finally:
            self.busy = False

    def floating_menu(self):
        """For the icon and the folded window, which have no room for buttons."""
        s, m = self.settings, self.menu()

        def fold():
            s.floatFolded = not s.floatFolded
            s.floatAway = False
        if s.floating:
            m.addAction(t("작업 표시줄로 넣기", "Back into the taskbar"), lambda: setattr(s, "floating", False))
            m.addAction(t("펼치기", "Open") if s.floatFolded else t("한 줄로 접기", "Fold to one line"), fold)
            self._check(m.addAction(t("고양이 집", "Cat house"), lambda: s.toggle("floatHouse")), s.floatHouse)
            steps = m.addMenu(t("투명도", "Opacity"))
            for step in (100, 85, 70, 55, 40):
                self._check(steps.addAction(f"{step}%", lambda step=step: setattr(s, "floatOpacity", step / 100)), round(s.floatOpacity * 100) == step)
        else:
            m.addAction(t("사용량 보기", "Show the usage"), self.show_popover)
            m.addAction(t("창으로 띄우기", "Floating window"), self.take_out)
        m.addSeparator()
        m.addAction(t("지금 다시 확인", "Check now"), self.store.refresh_now)
        m.addAction(t("원작: LarryMooon ↗", "Original by LarryMooon ↗"), lambda: webbrowser.open(AUTHOR))
        m.addAction(t("종료", "Quit"), self.quit)
        return m

    @staticmethod
    def _check(action: QAction, on):
        action.setCheckable(True)
        action.setChecked(on)

    def _tray(self, reason):
        if reason == QSystemTrayIcon.Context:
            self.floating_menu().exec(QCursor.pos())
        elif reason == QSystemTrayIcon.Trigger:
            s = self.settings
            if not s.floating:
                return self.toggle_popover()
            if s.floatAway:
                self.store.opened()
            s.floatAway = not s.floatAway
            self.render()
