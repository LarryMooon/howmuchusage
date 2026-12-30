"""Port of Sources/UsageCore/CatArt.swift: one animal of the house."""
from math import atan2, cos, hypot, pi, sin

from .cg import Path, T, color, ellipse, rounded
from .catpose import Pose
from .runners import GROUND, ear, leg_curve, quad, skull_path

COATS = ("tabby", "spots", "socks", "patch", "saddle")


class Theme:
    """Colors of the house: tones between the background and the ink."""
    __slots__ = ("dark", "look", "line", "background", "ink", "key")

    def __init__(self, dark, look):
        self.dark, self.look, self.line = dark, look, look == "line"
        # Evenings are warm: a dusky room, cream instead of white.
        self.background, self.ink = (0x22232B, 0xFFF3E2) if dark else (0xF2F4F7, 0x1C1F26)
        self.key = (dark, look)

    def __eq__(self, other): return isinstance(other, Theme) and self.key == other.key
    def __hash__(self): return hash(self.key)

    def tone(self, t, alpha=1.0):
        rgb = 0
        for shift in (16, 8, 0):
            a, b = (self.background >> shift) & 255, (self.ink >> shift) & 255
            rgb |= max(0, min(255, round(a + (b - a) * t))) << shift
        return color(rgb, alpha)

    # In a dark room cats stay light, with a dark outline.
    @property
    def fur(self): return color(0xFFF6EA) if self.dark and self.line else self.tone(0)
    @property
    def contour(self): return color(0x14151B) if self.dark and self.line else self.tone(1)
    # The far legs' outline: a little softer by day. In a dark room tones run
    # toward cream, a pale rim around the paws, so there it is plain black too.
    @property
    def far_contour(self): return self.contour if self.dark and self.line else self.tone(0.72)


def tube(path, f, r0, r1, middle=None, count=10):
    """A tube of changing width along a curve, as one outline."""
    def radius(t):
        return r0 + (r1 - r0) * t + ((middle - (r0 + r1) / 2) * sin(t * pi) if middle is not None else 0)
    left, right, first, last = [], [], 0.0, 0.0
    for i in range(count + 1):
        t = i / count
        c, a, b = f(t), f(max(0, t - 0.03)), f(min(1, t + 0.03))
        angle, r = atan2(b[1] - a[1], b[0] - a[0]), radius(t)
        if i == 0:
            first = angle
        if i == count:
            last = angle
        s, k = sin(angle) * r, cos(angle) * r
        left.append((c[0] + s, c[1] - k))
        right.append((c[0] - s, c[1] + k))
    path.lines(left)
    path.arc(f(1), radius(1), last - pi / 2, last + pi / 2)
    for q in reversed(right):
        path.line(q)
    path.arc(f(0), radius(0), first + pi / 2, first + pi * 1.5)
    path.close()


def paw_turn(curve, foot):
    """How far a paw is raised (0...1) and its angle. On the floor and in low
    steps it lies flat; a raised one points along its leg."""
    up = max(0, min(1, (GROUND - foot[1] - 3) / 4))
    a, b = curve(0.85), curve(1)
    dx, dy = b[0] - a[0], b[1] - a[1]
    length = max(0.01, hypot(dx, dy))
    # Blending directions, not angles: no sudden spin when a leg swings past the back.
    return up, atan2(dy / length * up, 1 - up + dx / length * up)


def leg(joint, foot, hind, k=1.0):
    path = Path()
    f, curve = leg_curve(joint, foot, hind)
    tube(path, curve, (2.1 if hind else 1.75) * k, 1.12 * k, count=8)
    # A raised paw is rounder, or the leg would end like a finger.
    up, angle = paw_turn(curve, foot)
    wide = 1.95 + 1.15 * up
    path.add(ellipse(-1.25, -1 - 0.55 * up, 3, wide), T(*f).rotateRadians(angle))
    return path


SKULL = skull_path(32)


def _steps(a, b, by):
    k = a
    while k <= b + 1e-9:
        yield k
        k += by


class CatArt:
    """Outlines are strokes with the filled shape on top; joining the shapes
    for every frame would cost ten times as much."""

    def __init__(self, kind, coat, tint, theme, head_scale=1.0):
        self.kind, self.coat, self.tint, self.theme, self.head_scale = kind, coat, tint, theme, head_scale
        self.eyes_shut = False
        self.gaze = 0.0

    def draw(self, values, c):
        pose = Pose(values)
        theme, coat = self.theme, self.coat
        line = theme.line
        ink = theme.contour if line else theme.tone(1)
        paper = theme.fur if line else theme.tone(0)
        tint = color(self.tint)
        hip, chest, head = pose.hip, pose.chest, pose.head
        shoulder, haunch = (chest[0] + 0.4, chest[1] + 1), (hip[0] + 0.2, hip[1] + 0.6)

        def clipped(path, body):
            c.save()
            c.add(path)
            c.clip()
            body()
            c.restore()

        def dot(x, y, rx, ry=None):
            ry = rx if ry is None else ry
            c.fill_color(tint)
            c.fill_ellipse(x - rx, y - ry, rx * 2, ry * 2)

        def stroke(a, b, w):
            c.stroke_color(tint)
            c.width(w)
            c.round_cap()
            c.move(a)
            c.line(b)
            c.stroke()

        def mass(paths, fill, edge):
            if line:
                c.stroke_color(edge)
                c.width(2.3)
                c.round_join()
                for path in paths:
                    c.add(path)
                    c.stroke()
            c.fill_color(paper if line else fill)
            for path in paths:
                c.add(path)
                c.fill()

        def sock(foot, path, start, r):
            # Colored paws, but not on a leg tucked into the body.
            if coat == "socks" and hypot(foot[0] - start[0], foot[1] - start[1]) > r + 0.6:
                clipped(path, lambda: dot(foot[0] + 0.2, foot[1] - 0.6, 2.5))

        # Far legs.
        far_front = leg((shoulder[0] + 0.8, shoulder[1]), pose.front[1], False, 0.92)
        far_hind = leg((haunch[0] + 0.8, haunch[1]), pose.hind[1], True, 0.92)
        mass([far_front, far_hind], theme.tone(0.66), theme.far_contour)
        c.save()
        c.alpha(1 if line else 0.7)
        sock(pose.front[1], far_front, chest, pose.chestR)
        sock(pose.hind[1], far_hind, hip, pose.hipR)
        c.restore()

        # Tail, trunk, neck, near legs.
        tail, t = Path(), pose.tail
        curve = quad(*t)
        if self.kind == "cat":
            tube(tail, curve, 1.3, 1, count=9)
        elif self.kind == "fox":
            tube(tail, lambda k: curve(k * 0.94), 1.3, 0.8, 2.4, 11)
        elif self.kind == "puppy":
            tip = (t[0][0] + (t[2][0] - t[0][0]) * 0.55, t[0][1] + min(-2.4, (t[2][1] - t[0][1]) * 0.6))
            tube(tail, quad(t[0], (t[0][0] - 2, t[0][1] - 0.4), tip), 1.35, 0.95, count=7)
        else:
            tail.ellipse(t[0][0] - 2.4, t[0][1] - 1.6, 3.8, 3.8)
        trunk = Path()
        back = quad(hip, ((hip[0] + chest[0]) / 2, (hip[1] + chest[1]) / 2 - pose.arch * 2), chest)
        tube(trunk, back, pose.hipR, pose.chestR, pose.middle, 12)
        neck = Path()
        tube(neck, lambda k: (chest[0] + (head[0] - chest[0]) * k, chest[1] - 0.4 + (head[1] + 0.8 - chest[1]) * k), 3, 2.9, count=8)
        near_front, near_hind = leg(shoulder, pose.front[0], False), leg(haunch, pose.hind[0], True)
        mass([tail, trunk, neck, near_front, near_hind], ink, ink)

        def tail_marks():
            if coat == "tabby":
                for k in (0.35, 0.65, 1):
                    dot(*curve(k), 0.8, 1.9)
            elif coat == "socks":
                for k in _steps(0.74, 1, 0.05):
                    dot(*curve(k), 2)
            elif coat in ("patch", "saddle"):
                for k in _steps(0.12, 1, 0.05):
                    dot(*curve(k), 2.6)
            else:
                dot(*curve(1), 2)
        clipped(tail, tail_marks)

        ax, ay = chest[0] - hip[0], chest[1] - hip[1]
        length, side = max(0.1, hypot(ax, ay)), -1 if pose.tilt > 0.5 else 1

        def on(k, h):
            q = back(k)
            return (q[0] + ay / length * side * h, q[1] - ax / length * side * h)

        def trunk_marks():
            if coat == "tabby":
                for k in (0.05, 0.36, 0.67):
                    stroke(on(k, 5), on(k + 0.03, 1.5), 1.3)
            elif coat == "spots":
                dot(*on(0.08, 1.9), 2.2)
                dot(*on(0.58, 2.5), 1.6)
            elif coat == "patch":
                dot(*on(0.1, 1.5), 3.9, 3.4)
            elif coat == "saddle":
                for k in _steps(-0.05, 0.85, 0.1):
                    dot(*on(k, 3), 2.7)
        clipped(trunk, trunk_marks)
        sock(pose.hind[0], near_hind, hip, pose.hipR)
        sock(pose.front[0], near_front, chest, pose.chestR)
        self._head(pose, (trunk, neck), c, ink, paper, tint)

    def _head(self, pose, body, c, ink, paper, tint):
        theme, coat, line, fold = self.theme, self.coat, self.theme.line, pose.ears
        turn = T(*pose.head).rotateRadians(pose.tilt).scale(self.head_scale, self.head_scale)
        if not line:
            # White on white: a thin shade under the chin keeps the head apart.
            c.save()
            for b in body:
                c.add(b)
            c.clip()
            c.stroke_color(theme.tone(0.8))
            c.width(1)
            c.add(SKULL.mapped(turn))
            c.stroke()
            c.restore()
        c.save()
        c.concat(turn)

        def fill(path, tone):
            c.fill_color(tone)
            c.add(path)
            c.fill()

        def dot(x, y, rx, ry, tone):
            c.fill_color(tone)
            c.fill_ellipse(x - rx, y - ry, rx * 2, ry * 2)

        ears, front, face = [], [], [SKULL]
        left_c, right_c = coat != "patch", coat != "spots"
        if self.kind == "cat":
            ears = [(ear((-5.1, -1), (-4.6 - fold * 0.9, -7.3 + fold * 0.9), (-0.9, -4.1), 0.8), left_c),
                    (ear((1.2, -4.1), (4.5 - fold * 0.9, -7.3 + fold * 0.9), (5.1, -1), 0.8), right_c)]
        elif self.kind == "fox":
            ears = [(ear((-5.2, -0.4), (-5 - fold * 1.1, -7.8 + fold), (-0.5, -3.9), 0.75), left_c),
                    (ear((0.9, -3.9), (4.7 - fold * 1.1, -7.8 + fold), (5.2, -0.4), 0.75), right_c)]
            face.append(ear((1.5, -0.8), (7.2, 2.5), (0.6, 4.4), 1))
        elif self.kind == "bunny":
            for x, lean, colored in ((-2.3, -0.12, left_c), (1.5, 0.12, right_c)):
                ears.append((rounded(-1.35, -6.6, 2.7, 7.4, 1.35).mapped(T(x, -2.4).rotateRadians(lean - fold * 1.25)), colored))
        else:
            face.append(ellipse(1, -0.3, 5.7, 4.5))
            front = [ellipse(-1.9, -0.9, 3.7, 7).mapped(T(-3.6, -2.6).rotateRadians(0.18 + fold * 0.75))]
        if line:
            c.stroke_color(ink)
            c.width(2.3 / self.head_scale)
            c.round_join()
            for path in [e for e, _ in ears] + face:
                c.add(path)
                c.stroke()
        for path, colored in ears:
            fill(path, tint if colored else paper if line else ink)
        for path in face:
            fill(path, paper if line else ink)
        c.save()
        c.add(SKULL)
        c.clip()
        if coat == "tabby":
            c.stroke_color(tint)
            c.width(0.95)
            c.round_cap()
            for x in (-0.7, 0.95, 2.6):
                c.move((x, -5.2))
                c.line((x, -2.2 if x == 0.95 else -2.9))
            c.stroke()
        elif coat == "spots":
            dot(-4, -3.2, 2.9, 2.9, tint)
        elif coat == "patch":
            dot(4.1, -2.2, 3.2, 3.3, tint)
        elif coat == "saddle":
            dot(-3.4, -4.2, 3.6, 3, tint)
            dot(5.2, -4.2, 3.6, 3, tint)
        c.restore()
        for path in front:
            fill(path, tint)
            c.stroke_color(ink if line else theme.tone(0.35))
            c.width(1.1 if line else 0.6)
            c.add(path)
            c.stroke()

        feature = ink if line else paper
        for x in (-1, 2.9):
            if self.eyes_shut or pose.mouth > 0.45:
                c.stroke_color(feature)
                c.width(0.75)
                c.round_cap()
                c.arc((x, 0.5), 0.85, 0.25, pi - 0.25)
                c.stroke()
            else:
                dot(x + self.gaze * 0.75, 0.7, 0.7, 0.98, feature)
        if pose.mouth > 0.2:
            dot(1, 2.7, 0.9 * pose.mouth + 0.3, 1.35 * pose.mouth, feature)
        else:
            dot(0.95 + self.gaze * 0.45, 2.3, 0.46, 0.34, feature)
        c.restore()
