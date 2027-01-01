"""HouseView.swift: the cat house on screen. It only moves while it is seen."""
import math
import time
from datetime import datetime

from PySide6.QtCore import QPointF, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QImage, QPainter, QPainterPath, QPen
from PySide6.QtWidgets import QWidget

from . import housedraw, text, win
from .catart import Theme
from .cg import Ctx, bitmap
from .house import CatHouse, H, W
from .ui import SERVICE, advance, font


class HouseCanvas(QWidget):
    seen = Signal()
    every = []
    easy = False

    def __init__(self, parent, width, press=None, round_corners=0):
        super().__init__(parent)
        self.setMouseTracking(True)
        self.resize(width, round(H * width / W))
        self.zoom, self.press, self.corner = width / W, press, round_corners
        self.theme, self.still, self.border = Theme(True, "silhouette"), False, None
        self.house, self.sessions, self.kinds = CatHouse(), [], {}
        self.pointer = self.pointed = self._room = self._room_key = self._tag = None
        self.sprites, self.turn, self.away, self.last = [], 0, False, time.monotonic()
        self.outdated = False  # sessions came or went while nobody was there
        self.timer = QTimer(self, interval=125 if HouseCanvas.easy else 50, timeout=self._tick)
        self.timer.setTimerType(Qt.PreciseTimer)
        HouseCanvas.every.append(self)

    @staticmethod
    def any_visible(): return any(h.isVisible() for h in HouseCanvas.every)

    @staticmethod
    def ease(on):
        """The PC is busy: fewer frames, at the same pace."""
        HouseCanvas.easy = on
        for h in HouseCanvas.every:
            h.timer.setInterval(125 if on else 50)

    def show_sessions(self, sessions, kinds, theme, still, border=None):
        changed = theme != self.theme or border != self.border
        self.theme, self.border = theme, border
        if still != self.still:
            self.still = still
            self._run_or_rest()
        # The first list of sessions finds them at home already.
        first = not self.kinds or (not self.sessions and sessions)
        if first or sessions != self.sessions or kinds != self.kinds:
            self.sessions, self.kinds, changed = sessions, kinds, True
            # Unseen changes need no entrances. With nobody there the cats
            # stand still: whoever left would pile up.
            if self.away and not first and not still and self.timer.isActive():
                self.outdated = True
            elif first or still or not self.timer.isActive():
                self.house.settle(sessions, kinds, greeting=not still and self.isVisible())
            else:
                self.house.update(sessions, kinds)
        if changed:
            self.refresh()

    def showEvent(self, _):
        if self.kinds:
            self.house.settle(self.sessions, self.kinds, greeting=not self.still)
        self._run_or_rest()
        QTimer.singleShot(0, self.seen.emit)

    def hideEvent(self, _):
        self.timer.stop()
        self.pointer = self.pointed = None
        # The last house has closed: its pictures are of no use now.
        QTimer.singleShot(5000, lambda: HouseCanvas.any_visible() or housedraw.forget())

    def _run_or_rest(self):
        self.last = time.monotonic()
        self.timer.start() if self.isVisible() and not self.still else self.timer.stop()
        self.refresh()

    def _tick(self):
        now = time.monotonic()
        self.turn += 1
        # Nobody can see it: the house waits, and wakes without a jump.
        if self.turn % 60 == 0 or (self.away and self.turn % 20 == 0):
            self.away = win.nobody_there()
        if self.away:
            self.last = now
            return
        if self.outdated:
            self.outdated = False
            self.house.settle(self.sessions, self.kinds, greeting=True)
        # Sleepers breathe slowly; every other frame will do.
        if self.house.quiet and self.pointer is None and self.turn % 2:
            return
        passed, self.last = now - self.last, now
        # Small steps, however few pictures there are.
        passed = min(0.3, passed)
        steps = max(1, math.ceil(passed / 0.07))
        for _ in range(steps):
            self.house.advance(passed / steps)
        self._point()
        self.refresh()

    def refresh(self):
        if not self.kinds or not self.isVisible():
            return
        k = self.devicePixelRatioF() * self.zoom
        now = datetime.now()
        # The clock on the wall belongs to the furniture: once a minute.
        key = (self.theme.key, k, now.hour, now.minute, self.border.rgba() if self.border else None)
        if key != self._room_key:
            self._room_key, self._room = key, self._draw_room(k, now)
            self.sprites = None
        old = self.sprites
        self.sprites = housedraw.sprites(self.house, self.theme, k, now)
        tag = self._make_tag()
        if old is None:
            self._shown = self._places(tag)
            return self.update()
        # Only where something moved is painted again.
        places, dirty = self._places(tag), []
        for id, place in places.items():
            if self._shown.get(id) != place:
                dirty.append(place[0])
                if id in self._shown:
                    dirty.append(self._shown[id][0])
        dirty += [p[0] for id, p in self._shown.items() if id not in places]
        self._shown = places
        for r in dirty:
            self.update(r)

    def _places(self, tag):
        out, z = {}, self.zoom
        for order, s in enumerate(self.sprites):
            r = s.transform.mapRect(QRectF(*s.frame))
            out[s.id] = (QRectF(r.x() * z, r.y() * z, r.width() * z, r.height() * z).toAlignedRect().adjusted(-1, -1, 1, 1), id(s.image), s.transform, round(s.alpha, 2), order)
        if tag:
            x, y, image, w, h = tag
            out["tag"] = (QRectF(x * z, y * z, w * z, h * z).toAlignedRect().adjusted(-1, -1, 1, 1), id(image), x, y)
        if self.house.hidden_adults:
            out["extra"] = (QRectF((W - 60) * z, 172 * z, 60 * z, 20 * z).toAlignedRect(), self.house.hidden_adults)
        return out

    def _draw_room(self, k, now):
        image = QImage(math.ceil(self.width() * self.devicePixelRatioF()), math.ceil(self.height() * self.devicePixelRatioF()), QImage.Format_ARGB32_Premultiplied)
        image.fill(0)
        p = QPainter(image)
        c = Ctx(p, image)
        p.scale(k, k)
        housedraw.draw_room(c, self.theme, k, now)
        p.resetTransform()
        if self.corner:
            # The window's round corners.
            p.scale(self.devicePixelRatioF(), self.devicePixelRatioF())
            cut = QPainterPath()
            cut.addRect(QRectF(self.rect()))
            p.setCompositionMode(QPainter.CompositionMode_DestinationOut)
            p.fillPath(cut.subtracted(self._shape()), QColor(0, 0, 0))
        p.end()
        image.setDevicePixelRatio(self.devicePixelRatioF())
        return image

    def _shape(self):
        path = QPainterPath()
        path.addRoundedRect(QRectF(0, -40, self.width(), self.height() + 40), self.corner, self.corner)
        return path

    def paintEvent(self, e):
        if not self._room or self.sprites is None:
            return
        p = QPainter(self)
        p.setClipRect(e.rect())
        p.drawImage(0, 0, self._room)
        p.setRenderHints(QPainter.Antialiasing | QPainter.SmoothPixmapTransform)
        if self.corner:
            p.setClipPath(self._shape(), Qt.IntersectClip)
        p.save()
        p.scale(self.zoom, self.zoom)
        area = QRectF(e.rect())
        housedraw.draw_sprites(p, [s for s in self.sprites if self._shown[s.id][0].intersects(area.toAlignedRect())])
        # "+3" for the sessions the house has no room for.
        if self.house.hidden_adults:
            p.setFont(font(9, "semibold")[0])
            p.setPen(self.theme.tone(0.6))
            p.drawText(QRectF(W - 66, 174, 60, 14), Qt.AlignRight | Qt.AlignVCenter, f"+{self.house.hidden_adults}")
        tag = self._make_tag()
        if tag:
            x, y, image, w, h = tag
            p.drawImage(QRectF(x, y, w, h), image)
        p.restore()
        if self.border:
            p.setPen(QPen(self.border, 0.8))
            p.setBrush(Qt.NoBrush)
            p.drawPath(self._shape())

    def _make_tag(self):
        """The name tag over whom the pointer is on; it moves with its cat."""
        label = self.pointed
        if not label:
            return None
        title, detail = text.tag(label)
        key = (title, detail, label.provider, self.theme.key)
        if not self._tag or self._tag[0] != key:
            name, more, margin = text.short(title, 24), text.short(detail, 34), 5
            width, height = max(advance(name, 10, "bold") + 9, advance(more, 9, "medium")) + 14, 29 if detail else 17
            w, h = math.ceil(width + margin * 2), height + margin * 2
            k = self.devicePixelRatioF() * self.zoom

            def draw(c):
                p = c.p
                p.setPen(Qt.NoPen)
                for i in range(4, 0, -1):
                    p.setBrush(QColor(0, 0, 0, 15))
                    p.drawRoundedRect(QRectF(margin, margin + 1, width, height).adjusted(-i, -i, i, i), 7 + i, 7 + i)
                p.setBrush(self.theme.tone(0.16 if self.theme.dark else 0, 0.97))
                p.drawRoundedRect(QRectF(margin, margin, width, height), 7, 7)
                p.setBrush(SERVICE[label.provider])
                p.drawEllipse(QRectF(margin + 7, margin + 6, 5, 5))
                p.setPen(self.theme.tone(1))
                f, m = font(10, "bold")
                p.setFont(f)
                p.drawText(QPointF(margin + 16, margin + 8.6 + m.capHeight() / 2), name)
                if detail:
                    f, m = font(9, "medium")
                    p.setFont(f)
                    p.setPen(self.theme.tone(0.68))
                    p.drawText(QPointF(margin + 7, margin + 20.6 + m.capHeight() / 2), more)
            self._tag = key, bitmap(math.ceil(w * k), math.ceil(h * k), k, k, draw), w, h
        _, image, w, h = self._tag
        x, y = label.anchor
        return round(min(W - w, max(0, x - w / 2))), round(max(0, y - h + 3)), image, w, h

    # Pointer

    def _point(self):
        self.pointed = self.house.label(self.pointer) if self.pointer else None
        shape = Qt.PointingHandCursor if self.pointed else Qt.ArrowCursor
        if self.cursor().shape() != shape:
            self.setCursor(shape)

    def _place(self, at): return at.x() / self.zoom, at.y() / self.zoom

    def mouseMoveEvent(self, e):
        self.pointer = self._place(e.position())
        if self.still:
            self._point()
            self.refresh()

    def leaveEvent(self, _):
        self.pointer = None
        self._point()
        self.refresh()

    def mousePressEvent(self, e):
        if e.button() != Qt.LeftButton:
            return super().mousePressEvent(e)
        at = self._place(e.position())
        # Moved: the window goes along. Let go in place: a click.
        self.press(lambda: self.tap(at)) if self.press else self.tap(at)

    def tap(self, at):
        if not self.still:
            self.house.tap(at)
            self.refresh()
