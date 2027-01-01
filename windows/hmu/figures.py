"""StatusItemController.swift: what the menu bar item shows, in one place for
the taskbar, the folded window and the line above the house."""
import random
import time

from PySide6.QtCore import QObject, QPointF, QRectF, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QIcon, QPainter, QPainterPath, QPen, QPixmap

from . import models, pals, runners, stage, text
from .cg import bitmap
from .ui import GOLD, font

HEIGHT = 22  # of a menu bar
NUMBERS = 26
TOP, MARGIN = 5, 4


class Figures(QObject):
    moved = Signal()

    def __init__(self, store):
        super().__init__()
        self.store, self.settings = store, store.settings
        self.stage, self.pals = stage.Stage(time.time()), pals.Animator(time.time())
        self.width, self.providers, self.numbers, self.blocks, self.spread = 60, [], {}, [], 0
        self.compact = self.still = self.easy = self.on = False
        self.picture = self.content = None
        self._kept, self._pals = {}, {}
        self.timer = QTimer(self, timeout=self._tick)
        self.timer.setTimerType(Qt.PreciseTimer)

    def update(self, still, on, floating):
        """Takes over the values. `on`: someone may be watching."""
        st, se, now = self.store, self.settings, time.time()
        self.still, self.on, self.providers = still, on, st.visible
        look = se.runner_look
        if not se.has_characters:
            self.picture = self.content = None
            self.compact = se.menuBarSize == "compact" or (floating and not se.floatFolded and se.menuBarSize == "auto")
            self.blocks = [(models.TAGS[p], *self._rows(p)) for p in self.providers]
            n = max(1, len(self.blocks))
            self.width = n * (13 + (22 if self.compact else 84)) + (n - 1) * 5 + 2
            self.timer.stop()
            return self.moved.emit()
        self.blocks = []
        moods = [(p, *st.mood(p)) for p in self.providers]
        # Numbers sit outside a pair, and behind each one of three.
        self.spread = NUMBERS if se.palNumbers and len(moods) > 2 else 0
        if look:
            self.stage.look, self.stage.still, self.stage.spread = look, still, self.spread
            self.stage.update([stage.Actor(p, se.runner(p), m, stale, st.kittens(p)) for p, m, stale in moods], now)
            figures = stage.row_width(len(moods), self.spread)
        else:
            self.pals.still = still
            self.pals.update([(p, se.pal(p), m, stale) for p, m, stale in moods], now)
            figures = pals.pair_width(len(moods), self.spread)
        self.numbers = {p: self._numbers(p) for p in self.providers} if se.palNumbers else {}
        self.width = figures + 4 + (0 if self.spread else NUMBERS * len(self.numbers))
        self._show()
        self._schedule()

    def _rows(self, p):
        s = self.store.states[p].snapshot
        if not s:
            return [None, None], ("5h", "1w")
        lines = self.store.lines(p)
        if s.session or s.weekly:
            return [None if len(lines) == 1 and not s.session else lines[0], lines[-1] if s.weekly else None], ("5h", "1w")
        # A plan without either window shows what it has.
        return ((lines + [None, None])[:2], ("", "")) if lines else ([None, None], ("5h", "1w"))

    def _numbers(self, p):
        """Top: 5 hours, bottom: week."""
        s = self.store.states[p].snapshot
        if not s:
            return [("--", "stale")] * 2
        rows = models.slots(s, self.store.freshness(p), self.store.now)
        # One limit, one number, drawn larger.
        if rows[0] and rows[0].unlimited and rows[1]:
            return [(rows[1].percent, rows[1].level)]
        return [("", "stale") if r is None else ("Ⅱ", "critical") if r.paused else (r.percent, r.level) for r in rows]

    # Motion

    def _schedule(self):
        if self.still or not self.on:
            return self.timer.stop()
        # Every other picture is enough while the PC is busy; they are drawn
        # for the time, so nobody walks slower.
        interval = round((self.stage if self.settings.runner_look else self.pals).interval * (2000 if self.easy else 1000))
        if not self.timer.isActive() or self.timer.interval() != interval:
            self.timer.start(interval)

    def _tick(self):
        now = time.time()
        (self.stage.advance if self.settings.runner_look else self.pals.tick)(now)
        self._show()
        self._schedule()

    def _show(self):
        now = time.time()
        picture = self.stage.picture(now) if self.settings.runner_look else None
        content = None if picture else self.pals.content(now, self.spread)
        # Equal pictures are not drawn again.
        if (picture, content) != (self.picture, self.content):
            self.picture, self.content = picture, content
            self.moved.emit()

    def play(self, provider, snack):
        """A hand on the pet: hovering strokes it, Alt-click brings a snack or
        a somersault."""
        if not self.settings.runner_look or self.stage.scene:
            return
        for i, a in enumerate(self.stage.actors):
            if a.provider == provider:
                self.stage.play(random.choice(("snack", "hop")) if snack else "pet", i, time.time())
                self._show()
                self._schedule()

    def provider_at(self, x):
        if not self.providers:
            return None
        if len(self.providers) > 2:
            return self.providers[max(0, min(len(self.providers) - 1, int((x - 2) // self.cell)))]
        left, right = (NUMBERS if side else 0 for side in self.sides)
        return self.providers[0 if len(self.providers) < 2 or x < left + (self.width - left - right) / 2 else 1]

    @property
    def cell(self):
        """From one figure to the next. Pals and runners share it."""
        return stage.WIDTH + stage.GAP + self.spread

    @property
    def sides(self):
        """Whether numbers stand left and right of one or two figures."""
        if not self.numbers or self.spread:
            return False, False
        alone = len(self.providers) == 1
        return not alone or self.providers[0] == "claude", not alone or self.providers[0] != "claude"

    # Drawing, into `width` × HEIGHT

    def paint(self, p, colors):
        p.setRenderHints(QPainter.Antialiasing | QPainter.TextAntialiasing | QPainter.SmoothPixmapTransform)
        if not self.settings.has_characters:
            x = 1
            for block in self.blocks:
                self._block(p, colors, x, *block)
                x += 13 + (22 if self.compact else 84) + 5
            return
        self._draw_numbers(p, colors)
        x = 2 + (NUMBERS if self.sides[0] else 0)
        k = abs(p.combinedTransform().m11()) * p.device().devicePixelRatioF()
        if self.picture:
            pic = self.picture
            w, h = pic.width, HEIGHT + TOP
            # Scenes mix the two and pass quickly; the rest is drawn once.
            for one in [pic] if pic.scene else [pic.alone(i) for i in range(len(pic.figures))]:
                key = (one, colors.dark, k)
                image = self._kept.get(key)
                if image is None:
                    image = bitmap(round(w * k), round(h * k), k, k, lambda c: one.draw(c, colors.dark), 0, -TOP)
                    if not one.scene:
                        if len(self._kept) >= 240:
                            self._kept.clear()
                        self._kept[key] = image
                p.drawImage(QRectF(x, -TOP, w, h), image)
        elif self.content and self.content[0]:
            key = (self.content, colors.dark)
            image = self._pals.get(key)
            if image is None:
                w, h = self._pals_width() + MARGIN * 2, pals.HEIGHT + MARGIN * 2

                def draw(c):
                    c.p.setRenderHint(QPainter.Antialiasing, False)
                    pals.paint(c, self.content, colors.dark)
                # Whole screen pixels for every pal pixel, then to size.
                n = max(1, round(k + 0.49))
                image = bitmap(w * n, h * n, n, n, draw, -MARGIN, -MARGIN)
                if len(self._pals) >= 64:
                    self._pals.clear()
                self._pals[key] = image
            p.drawImage(QRectF(x - MARGIN, (HEIGHT - pals.HEIGHT) / 2 - MARGIN, self._pals_width() + MARGIN * 2, pals.HEIGHT + MARGIN * 2), image)

    def _pals_width(self): return pals.pair_width(max(2, len(self.providers)), self.spread)

    def _text(self, p, s, x, cy, width, size, weight, color, align="left"):
        f, m = font(size, weight)
        w = m.horizontalAdvance(s)
        p.setFont(f)
        p.setPen(color)
        p.drawText(QPointF(x if align == "left" else x + width - w if align == "right" else x + (width - w) / 2, cy + m.capHeight() / 2), s)

    def _color(self, colors, level):
        # The red and orange of the animals, so a number and its animal match.
        alarm = {"critical": runners.critical, "warning": runners.warning}.get(level)
        return colors.ink(0.6) if level == "stale" else QColor(alarm(colors.dark)) if alarm else colors.level(level)

    def _draw_numbers(self, p, colors):
        for slot, (provider, rows) in enumerate(self.numbers.items()):
            left = slot == 0 and self.sides[0]
            x, align = (2 + slot * self.cell + stage.WIDTH + 1, "left") if self.spread else (1, "right") if left else (self.width - NUMBERS - 1, "left")
            for i, (s, level) in enumerate(rows):
                color = colors.primary if level == "good" else self._color(colors, level)
                only = len(rows) == 1
                size = (7.5 if len(s) > 3 else 9.2) if only else 7.4
                self._text(p, s, x, HEIGHT / 2 if only else HEIGHT * (0.25 + 0.5 * i), NUMBERS - 2, size, "bold", color, align)

    def _block(self, p, colors, x, tag, rows, names):
        self._text(p, tag, x, HEIGHT / 2, 13, 7.6, "heavy", colors.primary)
        x += 13
        for i, line in enumerate(rows):
            name, cy = names[i], HEIGHT * (0.25 + 0.5 * i)
            if line is None and not name:
                continue
            if line and line.paused:
                color = self._color(colors, line.level)
                self._text(p, "Paused" if self.compact else f"{line.label}  Paused", x, cy, 22, 6 if self.compact else 7.2, "bold", color, "right" if self.compact else "left")
            elif self.compact:
                s = "--" if line is None else ("~" if line.approximate else "") + line.percent
                self._text(p, s, x, cy, 22, 7.4, "bold", colors.primary if line and line.level == "good" else self._color(colors, line.level if line else "stale"), "right")
            elif line is None:
                self._text(p, f"{name} --", x + 1, cy, 82, 7.2, "semibold", colors.ink(0.6))
            else:
                stale = line.level == "stale"
                ink = colors.ink(0.6) if stale else colors.primary
                self._text(p, line.label, x + 1, cy, 22, 7.2, "semibold", ink)
                p.setPen(Qt.NoPen)
                p.setBrush(colors.ink(0.25))
                p.drawRoundedRect(QRectF(x + 25, cy - 1.5, 30, 3), 1.5, 1.5)
                fill = 30 * max(0, min(100, line.remaining or 0)) / 100
                if fill > 0:
                    p.setBrush(GOLD if line.unlimited and not stale else self._color(colors, line.level))
                    p.drawRoundedRect(QRectF(x + 25, cy - 1.5, max(fill, 3), 3), 1.5, 1.5)
                self._text(p, line.percent, x + 58, cy, 25, 7.2, "semibold", ink, "right")


def tooltip(store):
    out = []
    for p in store.visible:
        s = store.states[p].snapshot
        if not s:
            out.append(text.service(p) + ": " + text.t("연결 안 됨", "not connected"))
            continue
        parts = []
        for line in store.lines(p):
            name = text.window_label(line.label)
            if line.paused: parts.append(name + text.t(" 쉼", " paused"))
            elif line.unlimited: parts.append(name + text.t(" 한도 없음", " no limit"))
            elif line.remaining is None: parts.append(name + text.t(" 확인 중", " confirming"))
            else: parts.append(f"{name} {'~' if line.approximate else ''}{line.remaining}%" + text.t(" 남음", " left"))
        out.append(f"{text.service(p)}: {', '.join(parts)} · {text.age(s.observed, store.now)}")
    return "\n".join(out)


def runner_image(kind, look, provider, mood, dark, k, stale=False, scale=1):
    """A runner sitting still."""
    picture = stage.Picture(look, (stage.Figure(provider, kind, mood, "sleep" if mood.sleeping else "sit", 1, stale=stale),))
    return bitmap(round(picture.width * scale * k), round((HEIGHT + 3) * scale * k), scale * k, scale * k, lambda c: picture.draw(c, dark), 0, -2.5)


def pal_image(kind, provider, mood, dark, k):
    c = pals.Canvas()
    c.draw(kind, mood)

    def draw(ctx):
        ctx.p.setRenderHint(QPainter.Antialiasing, False)
        pals.paint(ctx, (c.pixels, ((provider, mood.waiting, False),)), dark)
    n = max(1, round(k + 0.49))
    return bitmap(pals.WIDTH * n, (pals.HEIGHT + 2) * n, n, n, draw, 0, -1)


def face_icon(kind, color):
    """The animal's face in one color; eyes and nose are holes."""
    out = QIcon()
    for size in (16, 20, 24, 32, 48):
        image = QPixmap(size, size)
        image.fill(Qt.transparent)
        p = QPainter(image)
        p.setRenderHint(QPainter.Antialiasing)
        p.scale(size / 19, size / 19)
        p.translate(-0.5, 0.2)
        face, soft = QPainterPath(), QPainterPath()
        face.setFillRule(Qt.WindingFill)

        def ear(*points):
            face.moveTo(*points[0])
            face.lineTo(*points[1])
            face.lineTo(*points[2])
            face.closeSubpath()
        if kind == "cat": ear((3.4, 9), (3.8, 2.6), (9, 6)); ear((16.6, 9), (16.2, 2.6), (11, 6))
        elif kind == "fox": ear((3, 9), (2.8, 1.8), (9.4, 6)); ear((17, 9), (17.2, 1.8), (10.6, 6))
        else:
            for x in ((5.4, 11.2) if kind == "bunny" else (0.9, 15.1)):
                soft.addRoundedRect(QRectF(x, 0.8, 3.4, 8) if kind == "bunny" else QRectF(x, 5.4, 4, 8.4), 1.7, 1.7)
        p.setPen(QPen(color, 1.6, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
        p.setBrush(color)
        p.drawPath(face)
        p.setPen(Qt.NoPen)
        p.drawPath(soft)
        p.drawRoundedRect(QRectF(2.6, 5, 14.8, 11.2), 6.4, 5.6)
        p.setCompositionMode(QPainter.CompositionMode_DestinationOut)
        for x in (5.9, 12.1):
            p.drawEllipse(QRectF(x, 9.4, 2, 2.7))
        p.drawEllipse(QRectF(9.1, 12.4, 1.8, 1.2))
        p.end()
        out.addPixmap(image)
    return out
