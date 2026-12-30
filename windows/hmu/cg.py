"""The few CoreGraphics calls the original drawing code uses, on top of Qt.

Names and meaning follow CoreGraphics so the drawing files can stay line for
line comparable with Sources/UsageCore. Points are (x, y) tuples, y grows
downward everywhere.
"""
import math

from PySide6.QtCore import QPointF, QRectF, Qt
from PySide6.QtGui import QColor, QImage, QPainter, QPainterPath, QPen, QRadialGradient, QTransform


def color(rgb, alpha=1.0):
    q = QColor((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255)
    q.setAlphaF(max(0.0, min(1.0, alpha)))
    return q


def gray(level, alpha=1.0):
    q = QColor.fromRgbF(level, level, level)
    q.setAlphaF(alpha)
    return q


def T(x=0.0, y=0.0):
    """CGAffineTransform(translationX:y:). Qt chains like CG: the last one
    added is applied first."""
    return QTransform.fromTranslate(x, y)


class Path:
    __slots__ = ("q",)

    def __init__(self, q=None):
        self.q = q if q is not None else QPainterPath()
        self.q.setFillRule(Qt.WindingFill)

    def move(self, p): self.q.moveTo(p[0], p[1])
    def line(self, p): self.q.lineTo(p[0], p[1])
    def quad(self, to, control): self.q.quadTo(control[0], control[1], to[0], to[1])
    def curve(self, to, c1, c2): self.q.cubicTo(c1[0], c1[1], c2[0], c2[1], to[0], to[1])
    def close(self): self.q.closeSubpath()
    def ellipse(self, x, y, w, h): self.q.addEllipse(QRectF(x, y, w, h))
    def rect(self, x, y, w, h): self.q.addRect(QRectF(x, y, w, h))
    def add(self, other, transform=None): self.q.addPath(transform.map(other.q) if transform is not None else other.q)

    def rrect(self, x, y, w, h, r):
        self.q.addRoundedRect(QRectF(x, y, w, h), r, r)

    def lines(self, points):
        self.move(points[0])
        for p in points[1:]:
            self.line(p)

    def arc(self, center, r, start, end):
        """Angles grow from start to end (CG's clockwise: false)."""
        sweep = end - start
        while sweep < 0:
            sweep += 2 * math.pi
        box = QRectF(center[0] - r, center[1] - r, r * 2, r * 2)
        if self.q.isEmpty():
            self.q.arcMoveTo(box, -math.degrees(start))
        self.q.arcTo(box, -math.degrees(start), -math.degrees(sweep))

    def arc_tangent(self, t1, t2, r):
        here = self.q.currentPosition()
        ax, ay, bx, by = here.x() - t1[0], here.y() - t1[1], t2[0] - t1[0], t2[1] - t1[1]
        la, lb = math.hypot(ax, ay), math.hypot(bx, by)
        if la < 1e-6 or lb < 1e-6:
            return self.line(t1)
        ax, ay, bx, by = ax / la, ay / la, bx / lb, by / lb
        between = math.acos(max(-1.0, min(1.0, ax * bx + ay * by)))
        if between < 1e-4 or math.pi - between < 1e-4:
            return self.line(t1)
        reach = r / math.tan(between / 2)
        first, last = (t1[0] + ax * reach, t1[1] + ay * reach), (t1[0] + bx * reach, t1[1] + by * reach)
        self.line(first)
        # A cubic for the arc; the turn is always under half a circle.
        k = 4 / 3 * math.tan((math.pi - between) / 4) * r
        self.curve(last, (first[0] - ax * k, first[1] - ay * k), (last[0] - bx * k, last[1] - by * k))

    def mapped(self, transform):
        return Path(transform.map(self.q))


def rounded(x, y, w, h, r):
    p = Path()
    p.rrect(x, y, w, h, r)
    return p


def ellipse(x, y, w, h):
    p = Path()
    p.ellipse(x, y, w, h)
    return p


NORMAL = QPainter.CompositionMode_SourceOver
COPY = QPainter.CompositionMode_Source
CLEAR = QPainter.CompositionMode_Clear
DEST_OUT = QPainter.CompositionMode_DestinationOut


class Ctx:
    """A drawing context with CoreGraphics' state: colors, line and path."""

    def __init__(self, painter, device=None):
        self.p = painter
        self.device = device
        painter.setRenderHint(QPainter.Antialiasing, True)
        painter.setRenderHint(QPainter.SmoothPixmapTransform, True)
        self.fill_c = self.stroke_c = QColor(0, 0, 0)
        self.w, self.cap, self.join, self.dash = 1.0, Qt.FlatCap, Qt.SvgMiterJoin, None
        self.path = Path()
        self.stack = []
        self.layers = []

    # State
    def save(self):
        self.p.save()
        self.stack.append((self.fill_c, self.stroke_c, self.w, self.cap, self.join, self.dash))

    def restore(self):
        self.p.restore()
        self.fill_c, self.stroke_c, self.w, self.cap, self.join, self.dash = self.stack.pop()

    def fill_color(self, c): self.fill_c = c
    def stroke_color(self, c): self.stroke_c = c
    def width(self, w): self.w = w
    def round_cap(self): self.cap = Qt.RoundCap
    def round_join(self): self.join = Qt.RoundJoin
    def set_dash(self, lengths): self.dash = lengths or None
    def alpha(self, a): self.p.setOpacity(max(0.0, min(1.0, a)))
    def blend(self, mode): self.p.setCompositionMode(mode)
    def translate(self, x, y): self.p.translate(x, y)
    def scale(self, x, y): self.p.scale(x, y)
    def rotate(self, a): self.p.rotate(math.degrees(a))
    def concat(self, t): self.p.setTransform(t, True)

    # Path
    def add(self, path): self.path.add(path)
    def move(self, p): self.path.move(p)
    def line(self, p): self.path.line(p)
    def lines(self, ps): self.path.lines(ps)
    def quad(self, to, control): self.path.quad(to, control)
    def curve(self, to, c1, c2): self.path.curve(to, c1, c2)
    def arc(self, center, r, a, b): self.path.arc(center, r, a, b)
    def close(self): self.path.close()

    def _take(self):
        path, self.path = self.path, Path()
        return path.q

    def _pen(self):
        pen = QPen(self.stroke_c, self.w, Qt.SolidLine, self.cap, self.join)
        pen.setMiterLimit(10)
        if self.dash:
            # Qt counts dashes in line widths.
            pen.setDashPattern([d / self.w for d in self.dash])
        return pen

    def fill(self): self.p.fillPath(self._take(), self.fill_c)
    def stroke(self): self.p.strokePath(self._take(), self._pen())

    def fill_stroke(self):
        q = self._take()
        self.p.fillPath(q, self.fill_c)
        self.p.strokePath(q, self._pen())

    def clip(self): self.p.setClipPath(self._take(), Qt.IntersectClip)
    def clip_rect(self, x, y, w, h): self.p.setClipRect(QRectF(x, y, w, h), Qt.IntersectClip)

    def fill_ellipse(self, x, y, w, h):
        self.p.setPen(Qt.NoPen)
        self.p.setBrush(self.fill_c)
        self.p.drawEllipse(QRectF(x, y, w, h))

    def stroke_ellipse(self, x, y, w, h):
        self.p.setPen(self._pen())
        self.p.setBrush(Qt.NoBrush)
        self.p.drawEllipse(QRectF(x, y, w, h))

    def fill_rect(self, x, y, w, h): self.p.fillRect(QRectF(x, y, w, h), self.fill_c)

    def radial(self, stops, center, radius):
        g = QRadialGradient(QPointF(*center), radius)
        for at, c in stops:
            g.setColorAt(at, c)
        box = QPainterPath()
        box.addEllipse(QPointF(*center), radius, radius)
        self.p.fillPath(box, g)

    # Transparency layers: everything inside is mixed first, then laid down
    # with the alpha that was set before.
    def begin_layer(self):
        image = QImage(self.device.size(), QImage.Format_ARGB32_Premultiplied)
        image.setDevicePixelRatio(self.device.devicePixelRatio())
        image.fill(0)
        painter = QPainter(image)
        painter.setRenderHint(QPainter.Antialiasing, True)
        painter.setTransform(self.p.transform())
        self.layers.append((self.p, self.device))
        self.p, self.device = painter, image

    def end_layer(self):
        self.p.end()
        image = self.device
        self.p, self.device = self.layers.pop()
        self.p.save()
        self.p.resetTransform()
        self.p.drawImage(QPointF(0, 0), image)
        self.p.restore()


def bitmap(width, height, sx, sy, draw, ox=0.0, oy=0.0):
    """A picture of `width` × `height` pixels; `sx`, `sy` pixels per point,
    with the point (ox, oy) in its top left corner."""
    if width <= 0 or height <= 0:
        return None
    image = QImage(width, height, QImage.Format_ARGB32_Premultiplied)
    image.fill(0)
    painter = QPainter(image)
    c = Ctx(painter, image)
    painter.scale(sx, sy)
    painter.translate(-ox, -oy)
    try:
        draw(c)
    finally:
        painter.end()
    return image
