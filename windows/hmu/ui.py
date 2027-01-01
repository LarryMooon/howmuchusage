"""What SwiftUI gave the original: text, buttons, switches, icons and windows
with a shadow. A `Panel` draws itself from top to bottom each time and keeps
where the clickable things are."""
import math

from PySide6.QtCore import QEvent, QPointF, QRectF, Qt, Signal
from PySide6.QtGui import QColor, QFont, QFontMetricsF, QImage, QPainter, QPainterPath, QPen, QPixmap, QTextLayout, QTextOption
from PySide6.QtWidgets import QToolTip, QWidget

from . import win
from .catart import Theme

FAMILIES = ["Segoe UI Variable Text", "Segoe UI", "Malgun Gothic"]
WEIGHTS = dict(regular=QFont.Normal, medium=QFont.Medium, semibold=QFont.DemiBold, bold=QFont.Bold, heavy=QFont.ExtraBold)
_fonts = {}


def font(size, weight="regular"):
    """A font by its size in points of the layout."""
    key = (size, weight)
    if key not in _fonts:
        f = QFont()
        f.setFamilies(FAMILIES)
        f.setPointSizeF(size * 0.75)
        f.setWeight(WEIGHTS[weight])
        f.setHintingPreference(QFont.PreferNoHinting)
        _fonts[key] = f, QFontMetricsF(f)
    return _fonts[key]


def advance(s, size, weight="regular"): return font(size, weight)[1].horizontalAdvance(s)


class Colors:
    """The system colors of both appearances."""

    def __init__(self, dark):
        self.dark, self.theme = dark, Theme(dark, "silhouette")
        ink = 255 if dark else 0
        self.primary, self.secondary, self.tertiary = (QColor(ink, ink, ink, round(255 * a)) for a in ((0.88, 0.58, 0.28) if dark else (0.86, 0.54, 0.28)))
        self.accent = QColor(0x0A84FF if dark else 0x007AFF)
        self.green, self.yellow = QColor(0x32D74B if dark else 0x28CD41), QColor(0xFFD60A if dark else 0xFFCC00)
        self.red, self.orange = QColor(0xFF453A if dark else 0xFF3B30), QColor(0xFF9F0A if dark else 0xF08300)
        self.background = self.theme.tone(0)
        self.border = self.theme.tone(0.24 if dark else 0.16)

    def ink(self, alpha):
        c = QColor(self.primary)
        c.setAlphaF(alpha)
        return c

    def level(self, level):
        return dict(good=self.green, warning=self.yellow, critical=self.red, stale=self.secondary)[level]


SERVICE = {"claude": QColor.fromRgbF(1, 0.58, 0.25), "codex": QColor.fromRgbF(0.31, 0.68, 0.95), "antigravity": QColor.fromRgbF(0.69, 0.55, 1)}
GOLD = QColor.fromRgbF(0.91, 0.67, 0.13)


def icon(p, name, cx, cy, size, color, weight=1.0):
    """The few symbols the app uses, in a box of `size`."""
    p.save()
    p.translate(cx, cy)
    k = size / 14
    p.scale(k, k)
    p.setPen(QPen(color, 1.35 * weight, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
    p.setBrush(Qt.NoBrush)

    def lines(*runs):
        path = QPainterPath()
        for run in runs:
            path.moveTo(*run[0])
            for at in run[1:]:
                path.lineTo(*at)
        p.drawPath(path)

    def solid(path):
        p.fillPath(path, color)
    if name == "refresh":
        p.drawArc(QRectF(-5, -5, 10, 10), 30 * 16, 300 * 16)
        path = QPainterPath(QPointF(5.9, -5.4))
        path.lineTo(5.9, -1.2); path.lineTo(1.9, -2.0); path.closeSubpath()
        solid(path)
    elif name == "takeout":
        p.drawRoundedRect(QRectF(-6.5, -5, 13, 10), 2, 2)
        path = QPainterPath()
        path.addRoundedRect(QRectF(-0.2, -0.4, 5, 3.8), 0.8, 0.8)
        solid(path)
        lines([(-4.4, -3), (-1.6, -0.6)], [(-4.5, -0.6), (-4.5, -3.1), (-1.9, -3.1)])
    elif name == "gear":
        path = QPainterPath()
        for i in range(32):
            a, r = i * math.pi / 16, 6.2 if i % 4 in (0, 1) else 4.8
            at = QPointF(math.cos(a - 0.1) * r, math.sin(a - 0.1) * r)
            path.lineTo(at) if i else path.moveTo(at)
        path.closeSubpath()
        p.drawPath(path)
        p.drawEllipse(QPointF(0, 0), 2, 2)
    elif name == "opacity":
        p.drawEllipse(QPointF(0, 0), 5.6, 5.6)
        path = QPainterPath(QPointF(0, -5.6))
        path.arcTo(QRectF(-5.6, -5.6, 11.2, 11.2), 90, 180)
        solid(path)
    elif name in ("house", "house.fill"):
        body = QPainterPath(QPointF(-4.4, -0.8))
        for at in ((-4.4, 5.2), (4.4, 5.2), (4.4, -0.8), (0, -4.6)):
            body.lineTo(*at)
        body.closeSubpath()
        lines([(-6.4, 0.2), (0, -5.6), (6.4, 0.2)])
        if name == "house.fill":
            door = QPainterPath()
            door.addRect(QRectF(-1.3, 1.6, 2.6, 4))
            solid(body.subtracted(door))
        else:
            lines([(-4.4, 0), (-4.4, 5.2), (4.4, 5.2), (4.4, 0)], [(-1.3, 5), (-1.3, 1.8), (1.3, 1.8), (1.3, 5)])
    elif name == "minus": lines([(-5, 0), (5, 0)])
    elif name == "back":  # into the taskbar
        p.drawRoundedRect(QRectF(-6.5, -5, 13, 10), 2, 2)
        path = QPainterPath()
        path.addRect(QRectF(-6, 2.4, 12, 2.4))
        solid(path)
        lines([(0, -3.2), (0, 1)], [(-1.8, -0.7), (0, 1.1), (1.8, -0.7)])
    elif name == "up": lines([(-4.4, 2.2), (0, -2.2), (4.4, 2.2)])
    elif name == "down": lines([(-4.4, -2.2), (0, 2.2), (4.4, -2.2)])
    elif name == "left": lines([(2.4, -5), (-2.6, 0), (2.4, 5)])
    elif name == "right": lines([(-2.4, -5), (2.6, 0), (-2.4, 5)])
    elif name == "close": lines([(-4.4, -4.4), (4.4, 4.4)], [(4.4, -4.4), (-4.4, 4.4)])
    elif name == "number": lines([(-1.2, -5.4), (-2.8, 5.4)], [(2.8, -5.4), (1.2, 5.4)], [(-5, -2), (5.4, -2)], [(-5.4, 2), (5, 2)])
    elif name == "compact": lines([(5.4, -5.4), (1.2, -1.2)], [(1.2, -4.6), (1.2, -1.2), (4.6, -1.2)], [(-5.4, 5.4), (-1.2, 1.2)], [(-1.2, 4.6), (-1.2, 1.2), (-4.6, 1.2)])
    elif name == "expand": lines([(-5, -5), (5, 5)], [(-5, -1), (-5, -5), (-1, -5)], [(5, 1), (5, 5), (1, 5)])
    elif name == "window":
        p.drawRoundedRect(QRectF(-6.4, -5, 12.8, 10), 2, 2)
        path = QPainterPath()
        path.addRoundedRect(QRectF(-6.4, -5, 12.8, 3.4), 1.6, 1.6)
        solid(path)
    elif name == "power":
        p.drawArc(QRectF(-5, -4.6, 10, 10), 125 * 16, 290 * 16)
        lines([(0, -6), (0, -0.4)])
    elif name == "download":
        p.drawEllipse(QPointF(0, 0), 6, 6)
        lines([(0, -3), (0, 3)], [(-2.4, 0.8), (0, 3.1), (2.4, 0.8)])
    elif name == "hourglass": lines([(-3.6, -5.6), (3.6, -5.6), (3.6, -4), (-3.6, 4), (-3.6, 5.6), (3.6, 5.6), (3.6, 4), (-3.6, -4), (-3.6, -5.6)])
    elif name == "warning":
        lines([(0, -5.4), (6, 5), (-6, 5), (0, -5.4)], [(0, -1.6), (0, 1.6)], [(0, 3.2), (0, 3.3)])
    p.restore()


def layout(s, size, weight, width):
    """Text broken into lines (words, or anywhere if need be)."""
    out = QTextLayout(s, font(size, weight)[0])
    option = QTextOption()
    option.setWrapMode(QTextOption.WrapAtWordBoundaryOrAnywhere)
    out.setTextOption(option)
    out.beginLayout()
    y = 0.0
    while True:
        line = out.createLine()
        if not line.isValid():
            break
        line.setLineWidth(width)
        line.setPosition(QPointF(0, y))
        y += max(line.height(), size * 1.3)
    out.endLayout()
    return out, y


class Panel(QWidget):
    """Subclasses write `compose(p)`, which draws and answers the height; with
    `self.measuring` set, `p` leads nowhere."""
    resized = Signal()

    def __init__(self, parent, width):
        super().__init__(parent)
        self.setMouseTracking(True)
        self.setAttribute(Qt.WA_NoSystemBackground)
        self.colors, self.hits, self.pressed, self.over = Colors(True), [], None, None
        self.measuring, self.wide = False, width
        self.painted = 1 << 20  # nothing is drawn below this line
        self._pad = QImage(1, 1, QImage.Format_ARGB32_Premultiplied)
        self.resize(width, 10)

    def refresh(self):
        """Lays itself out again and paints."""
        self.measuring = True
        p = QPainter(self._pad)
        try:
            height = math.ceil(self.compose(p))
        finally:
            p.end()
            self.measuring = False
        if (self.width(), self.height()) != (self.wide, height):
            self.resize(self.wide, height)
            self.resized.emit()
        self.update()

    def paintEvent(self, e):
        if e.rect().top() >= self.painted:
            return  # only the cats below have moved
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.setRenderHint(QPainter.TextAntialiasing)
        self.hits = []
        self.compose(p)
        p.end()

    # Pieces; all take the painter first

    def text(self, p, s, x, y, size, weight="regular", color=None, width=None, height=None, align="left", shrink=1.0, elide=None):
        """One line in a box, vertically centered; answers its width."""
        f, m = font(size, weight)
        w = m.horizontalAdvance(s)
        if width is not None and w > width:
            if shrink < 1:
                size = max(size * shrink, size * width / w - 0.05)
                f, m = font(round(size, 1), weight)
                w = m.horizontalAdvance(s)
            if w > width and elide is not None:
                s = m.elidedText(s, elide, width)
                w = m.horizontalAdvance(s)
        if not self.measuring:
            box = w if width is None else width
            left = x if align == "left" else x + box - w if align == "right" else x + (box - w) / 2
            high = height or m.height()
            p.setFont(f)
            p.setPen(color or self.colors.primary)
            p.drawText(QPointF(left, y + (high - m.height()) / 2 + m.ascent()), s)
        return w

    def wrapped(self, p, s, x, y, width, size, weight="regular", color=None):
        """Answers its height."""
        lines, height = layout(s, size, weight, width)
        if not self.measuring:
            p.setPen(color or self.colors.secondary)
            lines.draw(p, QPointF(x, y))
        return height

    def hit(self, rect, action=None, tip="", press=None, slide=None, hand=False, key=None):
        """`action` on a click, `press` as the button goes down, `slide` while
        it is held."""
        if not self.measuring:
            self.hits.append((QRectF(*rect), action, tip, press, slide, hand, key or tip))

    def is_over(self, key): return self.over == key

    def icon_button(self, p, name, x, y, tip, action, on=False, size=12, box=(20, 18)):
        c = self.colors
        if not self.measuring:
            if self.is_over(tip):
                p.setPen(Qt.NoPen)
                p.setBrush(c.ink(0.09))
                p.drawRoundedRect(QRectF(x, y, *box), 5, 5)
            icon(p, name, x + box[0] / 2, y + box[1] / 2, size, c.accent if on else c.secondary)
        self.hit((x, y, *box), action, tip)

    def push_button(self, p, label, x, y, action, prominent=False, tip="", height=20):
        """A small bordered button; answers its width."""
        c, w = self.colors, advance(label, 11, "medium" if prominent else "regular") + 18
        if not self.measuring:
            p.setPen(Qt.NoPen)
            fill = QColor(c.accent) if prominent else c.ink(0.16 if self.is_over(label) else 0.1)
            p.setBrush(fill)
            p.drawRoundedRect(QRectF(x, y, w, height), 5.5, 5.5)
        self.text(p, label, x, y, 11, "medium" if prominent else "regular", QColor(255, 255, 255) if prominent else c.primary, w, height, "center")
        self.hit((x, y, w, height), action, tip, key=label)
        return w

    def link(self, p, label, x, y, size, action, height=None, tip=""):
        w = self.text(p, label, x, y, size, color=self.colors.accent, height=height)
        h = height or size * 1.4
        if not self.measuring and self.is_over(label):
            p.setPen(QPen(self.colors.accent, 0.7))
            p.drawLine(QPointF(x, y + h / 2 + size * 0.58), QPointF(x + w, y + h / 2 + size * 0.58))
        self.hit((x, y, w, h), action, tip, hand=True, key=label)
        return w

    def switch(self, p, x, y, on, action, key):
        """26 × 15, as macOS draws the small one."""
        c = self.colors
        if not self.measuring:
            p.setPen(Qt.NoPen)
            p.setBrush(c.accent if on else c.ink(0.2))
            p.drawRoundedRect(QRectF(x, y, 26, 15), 7.5, 7.5)
            p.setBrush(QColor(255, 255, 255))
            p.drawEllipse(QRectF(x + (12.5 if on else 1.5), y + 1.5, 12, 12))
        self.hit((x - 4, y - 5, 34, 25), action, key=key)

    def capsule(self, p, x, y, w, h, color):
        if not self.measuring and w > 0:
            p.setPen(Qt.NoPen)
            p.setBrush(color)
            p.drawRoundedRect(QRectF(x, y, w, h), h / 2, h / 2)

    # Pointer

    def _at(self, pos):
        for h in reversed(self.hits):
            if h[0].contains(pos):
                return h

    def mouseMoveEvent(self, e):
        if self.pressed and self.pressed[4]:
            return self.pressed[4](e.position())
        h = self._at(e.position())
        over = h[6] if h else None
        if over != self.over:
            self.over = over
            self.setCursor(Qt.OpenHandCursor if h and h[3] else Qt.PointingHandCursor if h and h[5] else Qt.ArrowCursor)
            self.update()

    def leaveEvent(self, _):
        if self.over is not None:
            self.over = None
            self.update()

    def mousePressEvent(self, e):
        if e.button() != Qt.LeftButton:
            return super().mousePressEvent(e)
        self.pressed = h = self._at(e.position())
        if h and h[3]:
            self.pressed = None
            h[3]()
        elif h and h[4]:
            h[4](e.position())

    def mouseReleaseEvent(self, e):
        h, self.pressed = self.pressed, None
        if h and h[1] and h[0].contains(e.position()):
            h[1]()

    def event(self, e):
        if e.type() == QEvent.ToolTip:
            h = self._at(QPointF(e.pos()))
            if h and h[2]:
                QToolTip.showText(e.globalPos(), h[2], self, h[0].toRect())
            else:
                QToolTip.hideText()
            return True
        return super().event(e)


SHADOW = 18  # room around a sheet for its shadow
ARROW = 9


class Sheet(QWidget):
    """A borderless window on top: rounded, in the room's color, with a shadow
    and, for a popover, an arrow. Its place is told by its body."""

    def __init__(self, radius=14, focus=False):
        flags = Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.NoDropShadowWindowHint
        super().__init__(None, flags if focus else flags | Qt.WindowDoesNotAcceptFocus)
        self.setAttribute(Qt.WA_TranslucentBackground)
        if not focus:
            self.setAttribute(Qt.WA_ShowWithoutActivating)
        self.setWindowTitle("Howmuchusage")
        self.radius, self.colors, self.arrow, self.arrow_up = radius, Colors(True), None, False
        self._back = self._back_key = None

    def set_colors(self, colors):
        if colors.dark != self.colors.dark:
            self.colors, self._back = colors, None
            self.update()

    def body(self): return QRectF(self.geometry()).adjusted(SHADOW, SHADOW, -SHADOW, -SHADOW)

    def place(self, x, y, w, h, arrow=None, arrow_up=False):
        if (arrow, arrow_up) != (self.arrow, self.arrow_up):
            self.arrow, self.arrow_up, self._back = arrow, arrow_up, None
        self.setGeometry(round(x) - SHADOW, round(y) - SHADOW, math.ceil(w) + 2 * SHADOW, math.ceil(h) + 2 * SHADOW)

    def outline(self):
        r = QRectF(self.rect()).adjusted(SHADOW, SHADOW, -SHADOW, -SHADOW)
        path = QPainterPath()
        path.addRoundedRect(r, self.radius, self.radius)
        if self.arrow is not None:
            x, y, d = r.left() + self.arrow, r.top() if self.arrow_up else r.bottom(), -ARROW if self.arrow_up else ARROW
            tip = QPainterPath(QPointF(x - 13, y - d * 0.1))
            tip.cubicTo(QPointF(x - 7, y), QPointF(x - 3.5, y + d), QPointF(x, y + d))
            tip.cubicTo(QPointF(x + 3.5, y + d), QPointF(x + 7, y), QPointF(x + 13, y - d * 0.1))
            tip.closeSubpath()
            path = path.united(tip)
        return path

    def back(self):
        """The empty window as a picture: shadow, color, border."""
        k = self.devicePixelRatioF()
        if self._back is None or self._back_key != (self.width(), self.height(), k):
            self._back_key = self.width(), self.height(), k
            image = QPixmap(math.ceil(self.width() * k), math.ceil(self.height() * k))
            image.setDevicePixelRatio(k)
            image.fill(Qt.transparent)
            p = QPainter(image)
            p.setRenderHint(QPainter.Antialiasing)
            path = self.outline()
            # A soft shadow from wide, faint strokes.
            p.setBrush(Qt.NoBrush)
            for i in range(SHADOW - 5, 0, -1):
                p.setPen(QPen(QColor(0, 0, 0, round((11 if self.colors.dark else 7) * (1 - i / SHADOW) ** 1.5) + 1), i * 2, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
                p.drawPath(path.translated(0, 3))
            p.fillPath(path, self.colors.background)
            p.setPen(QPen(self.colors.border, 0.8))
            p.drawPath(path)
            p.end()
            self._back = image
        return self._back

    def paintEvent(self, e):
        p = QPainter(self)
        p.setCompositionMode(QPainter.CompositionMode_Source)
        p.setClipRect(e.rect())
        p.drawPixmap(0, 0, self.back())

    def showEvent(self, e):
        super().showEvent(e)
        win.raise_window(self)
