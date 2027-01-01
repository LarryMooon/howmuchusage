"""Port of Sources/UsageCore/Runners.swift: one skeleton for every animal.

The gallop follows Eadweard Muybridge's "Cat; galloping" (Animal Locomotion,
plate 720, 1887).
"""
import math
from math import cos, pi, sin

from PySide6.QtCore import QRectF

from .cg import COPY, DEST_OUT, NORMAL, Path, T, color, ellipse, rounded

KINDS = ("cat", "puppy", "bunny", "fox")
LOOKS = ("silhouette", "line")
STEPS = {"run": 8, "walk": 8, "sit": 12, "loaf": 12, "sleep": 6, "stretch": 4, "groom": 6, "belly": 6}
WIDTH, HEIGHT, GROUND = 40.0, 22.0, 20.0
HEAD_RX, HEAD_RY = 5.45, 4.55


class Skeleton:
    __slots__ = ("hip", "hipR", "chest", "chestR", "arch", "head", "tilt", "front", "hind",
                 "tailRoot", "tailBend", "tailTip", "ears", "bun")

    def __init__(s):
        s.hip = s.chest = s.head = s.tailRoot = s.tailBend = s.tailTip = (0.0, 0.0)
        s.hipR, s.chestR, s.arch, s.tilt, s.ears = 3.7, 3.5, 0.0, 0.0, 0.0
        s.front, s.hind, s.bun = [None, None], [None, None], False


GALLOP = [
    [11.6, 12.4, 23.0, 11.8, -0.3, 29.8, 8.9, 31.8, 16.6, 30.0, 17.8, 4.6, 17.8, 6.4, 18.8, -7.2, 0.4],
    [12.0, 11.7, 22.9, 12.5, 0.2, 29.5, 9.5, 27.6, 20.0, 30.8, 18.2, 6.0, 16.8, 8.0, 17.6, -7.4, 1.6],
    [13.4, 10.4, 22.5, 12.8, 1.0, 29.0, 9.9, 23.6, 20.0, 27.2, 20.0, 11.0, 17.0, 9.2, 16.2, -7.8, 2.2],
    [15.0, 10.5, 21.9, 12.2, 2.3, 28.5, 9.9, 19.4, 18.8, 22.4, 19.8, 21.0, 18.2, 18.2, 17.4, -8.2, 1.8],
    [14.7, 11.6, 21.7, 11.9, 2.0, 28.2, 9.5, 20.4, 16.8, 23.4, 17.6, 21.2, 20.0, 18.4, 20.0, -8.2, 0.2],
    [13.6, 12.7, 22.0, 11.7, 0.9, 28.5, 9.0, 24.6, 16.4, 26.2, 16.6, 17.0, 20.0, 14.4, 20.0, -7.8, -1.8],
    [12.5, 12.5, 22.6, 10.9, 0.1, 29.2, 8.2, 28.4, 15.0, 27.2, 16.0, 11.6, 20.0, 9.4, 20.0, -7.2, -3.4],
    [11.8, 12.0, 23.0, 10.8, -0.3, 29.8, 8.0, 31.4, 14.4, 29.8, 15.8, 6.4, 19.4, 7.8, 19.8, -6.9, -2.4],
]


def skeleton(move, step):
    count = STEPS[move]
    u = (step % count) / count
    wave = sin(u * 2 * pi)
    s = Skeleton()
    if move == "run":
        k = GALLOP[step % 8]
        short = max(0, k[2] - k[0] - 8) * 0.45
        s.hip, s.chest, s.arch, s.head = (k[0] + short, k[1]), (k[2], k[3]), k[4], (k[5], k[6])
        s.front = [(k[7], k[8]), (k[9], k[10])]
        s.hind = [(k[11] + short * 0.8, k[12]), (k[13] + short * 0.8, k[14])]
        r = s.tailRoot = (s.hip[0] - 2.8, s.hip[1] - 1.4)
        s.tailTip = (r[0] + k[15], r[1] + k[16])
        s.tailBend = (r[0] + k[15] * 0.5, r[1] + k[16] * 0.35 - 1.2)
        s.ears = 0.75
        s.tilt = (k[6] - k[3] + 2.6) * 0.05
    elif move == "walk":
        bob = cos(u * 4 * pi) * 0.35
        s.hip, s.chest, s.arch = (13.8, 12.0 + bob), (22.4, 12.0 - bob), 0.5
        s.head = (28.6, 8.6 - bob * 0.8)

        def foot(center, phase):
            q, stance, reach = (u + phase) % 1, 0.62, 3.3
            if q < stance:
                return (center + reach - 2 * reach * q / stance, GROUND)
            v = (q - stance) / (1 - stance)
            return (center - reach + 2 * reach * (1 - cos(v * pi)) / 2, GROUND - sin(v * pi) * 2.1)
        s.hind = [foot(13.2, 0), foot(14.0, 0.5)]
        s.front = [foot(23.0, 0.75), foot(23.8, 0.25)]
        s.tailRoot, s.tailBend, s.tailTip = (11.0, 10.8), (6.8, 10.6 + wave * 0.6), (5.8 + wave * 0.8, 4.8 + wave * 0.5)
    elif move == "sit":
        b = wave * 0.22
        s.hip, s.hipR, s.chest, s.chestR, s.arch = (14.6, 15.5), 4.5 + b * 0.4, (19.4, 12.4 - b), 3.7, 0.6
        s.head = (21.4, 7.9 - b)
        s.front = [(20.3, GROUND), (22.2, GROUND)]
        s.tailRoot, s.tailBend, s.tailTip = (11.4, 18.6), (5.4, 20.6), (5.2 + wave * 1.5, 14.6 - abs(wave) * 0.4)
    elif move == "groom":
        k = (1 - cos(u * 2 * pi)) / 2
        s.hip, s.hipR, s.chest, s.chestR, s.arch = (14.6, 15.5), 4.5, (19.4, 12.4), 3.7, 0.6
        s.head, s.tilt = (21.2 + k * 0.5, 8.4 + k * 0.9), 0.12 + k * 0.16
        s.front = [(25.6 - k * 0.7, 12.2 - k * 3.6), (20.6, GROUND)]
        s.tailRoot, s.tailBend, s.tailTip = (11.4, 18.6), (5.4, 20.6), (5.2 + wave * 0.6, 14.8)
    elif move == "belly":
        s.bun = True
        s.hip, s.hipR, s.chest, s.chestR, s.arch = (13.6, 14.9), 4.4, (20.6, 15.2), 4.1, -0.3
        s.head, s.tilt = (26.6, 13.9), 0.75 + wave * 0.05
        s.front = [(21.6 + wave * 0.7, 9.2), (24 - wave * 0.6, 10)]
        s.hind = [(12.6 - wave * 0.5, 9.6), (15.4 + wave * 0.5, 10)]
        s.tailRoot, s.tailBend, s.tailTip = (9.8, 16.4), (6, 18), (3.4, 15 + wave)
    elif move == "loaf":
        b = wave * 0.25
        s.bun = True
        s.hip, s.hipR = (13.6, 15.6 - b * 0.4), 4.6 + b * 0.3
        s.chest, s.chestR, s.arch = (21.4, 15.7 - b * 0.4), 4.5 + b * 0.3, 0.4
        s.head = (24.6, 10.8 - b)
        s.tailRoot, s.tailBend, s.tailTip = (10.4, 18.6), (6.4, 20.4), (5.6 + wave * 0.9, 17.0)
    elif move == "sleep":
        b = wave * 0.35
        s.bun = True
        s.hip, s.hipR = (13.4, 15.6 - b * 0.5), 4.6 + b * 0.4
        s.chest, s.chestR, s.arch = (20.4, 15.8 - b * 0.4), 4.4 + b * 0.3, 0.8 + b * 0.4
        s.head, s.tilt = (25.4, 15.7), 0.12
        s.tailRoot, s.tailBend, s.tailTip, s.ears = (9.8, 17.4), (10.5, 19.6), (17.5, 18.6), 0.35
    elif move == "stretch":
        s.hip, s.chest, s.arch = (13.6, 10.4 - wave * 0.3), (21.8, 15.0 + wave * 0.2), -0.5
        s.head, s.tilt = (27.2, 13.6), -0.08
        s.front, s.hind = [(31.6, GROUND), (33.0, GROUND)], [(12.6, GROUND), (14.0, GROUND)]
        s.tailRoot, s.tailBend, s.tailTip, s.ears = (11.0, 9.0), (7.4, 8.2), (7.0 + wave * 0.6, 2.6), 0.3
    return s


# Shapes

def quad(a, b, c):
    def f(t):
        m = 1 - t
        x, y, z = m * m, 2 * m * t, t * t
        return (x * a[0] + y * b[0] + z * c[0], x * a[1] + y * b[1] + z * c[1])
    return f


def cubic(a, b, c, d):
    def f(t):
        m = 1 - t
        x, y, z, w = m * m * m, 3 * m * m * t, 3 * m * t * t, t * t * t
        return (x * a[0] + y * b[0] + z * c[0] + w * d[0], x * a[1] + y * b[1] + z * c[1] + w * d[1])
    return f


def tube(path, f, r0, r1, middle=None, count=26):
    """Overlapping discs along a curve, so joints never crease."""
    for i in range(count + 1):
        t = i / count
        r = r0 + (r1 - r0) * t
        if middle is not None:
            r += (middle - (r0 + r1) / 2) * sin(t * pi)
        x, y = f(t)
        path.ellipse(x - r, y - r, r * 2, r * 2)


def leg_curve(joint, foot, hind):
    f = (foot[0], min(foot[1], GROUND) - 0.95)
    dx, dy = f[0] - joint[0], f[1] - joint[1]
    length = max(0.01, math.hypot(dx, dy))
    # The shorter the reach, the more the leg folds.
    fold = max(0.25, min(2.4, 7.6 - length))
    nx, ny = dy / length, -dx / length

    def along(t, side):
        return (joint[0] + dx * t + nx * side, joint[1] + dy * t + ny * side)
    if hind:
        return f, cubic(joint, along(0.35, fold * 0.9), along(0.72, -fold * 0.8), f)
    return f, cubic(joint, along(0.35, -fold * 0.55), along(0.7, -fold * 0.35), f)


def leg(joint, foot, hind, thickness=1.0):
    path = Path()
    f, curve = leg_curve(joint, foot, hind)
    tube(path, curve, (2.1 if hind else 1.75) * thickness, 1.12 * thickness, count=18)
    path.ellipse(f[0] - 1.25, f[1] - 1.0, 3.0, 1.95)
    return path


def ear(a, tip, b, soft):
    """A triangle with a soft tip."""
    path = Path()
    path.move(a)
    path.arc_tangent(tip, b, soft)
    path.line(b)
    path.close()
    return path


def skull_path(count):
    """Between an ellipse and a box, widest below the middle: chubby cheeks."""
    skull = Path()
    for i in range(count):
        a = i / count * 2 * pi
        c, v = cos(a), sin(a)
        q = (HEAD_RX * (-1 if c < 0 else 1) * abs(c) ** 0.86 * (1 + 0.05 * v), HEAD_RY * (-1 if v < 0 else 1) * abs(v) ** 0.9)
        skull.line(q) if i else skull.move(q)
    skull.close()
    return skull


class Parts:
    __slots__ = ("far", "near", "cuts", "head", "tilt")


def parts(kind, move, step, twitch=False):
    s = skeleton(move, step)
    out = Parts()
    out.far, out.near, out.cuts, out.head, out.tilt = [], [], [], s.head, s.tilt
    shoulder, haunch = (s.chest[0] + 0.4, s.chest[1] + 1.0), (s.hip[0] + 0.2, s.hip[1] + 0.6)
    if s.front[1]:
        out.far.append(leg((shoulder[0] + 0.8, shoulder[1]), s.front[1], False, 0.92))
    if s.hind[1]:
        out.far.append(leg((haunch[0] + 0.8, haunch[1]), s.hind[1], True, 0.92))

    seated = move in ("sit", "groom")
    tail, curve = Path(), quad(s.tailRoot, s.tailBend, s.tailTip)
    if kind == "cat":
        tube(tail, curve, 1.25, 0.95)
    elif kind == "fox":
        lift = 1.5 if (s.front[0] is None and s.front[1] is None) or seated else 0
        tube(tail, lambda t: (curve(t * 0.94)[0], curve(t * 0.94)[1] - lift * sin(min(1, t * 2) * pi / 2)), 1.3, 0.8, 2.4)
    elif kind == "puppy":
        tip = (s.tailRoot[0] + (s.tailTip[0] - s.tailRoot[0]) * 0.55, s.tailRoot[1] + min(-2.4, (s.tailTip[1] - s.tailRoot[1]) * 0.6))
        root = (s.hip[0] - s.hipR + 0.9, s.hip[1] + 1.2) if s.bun or seated else s.tailRoot
        sway = sin(step * 2.1) * 0.9 if seated else 0
        tube(tail, quad(root, (root[0] - 2.4, root[1] + 0.2), (root[0] - 2.6 + sway, root[1] - 3.4) if s.bun or seated else tip), 1.35, 0.95)
    else:
        c = (s.hip[0] - s.hipR - 0.1, s.hip[1] + (1.4 if s.bun or seated else -0.8))
        tail.ellipse(c[0] - 1.9, c[1] - 1.9, 3.8, 3.8)
    out.near.append(tail)

    trunk = Path()
    mid = ((s.hip[0] + s.chest[0]) / 2, (s.hip[1] + s.chest[1]) / 2 - s.arch * 2)
    tube(trunk, quad(s.hip, mid, s.chest), s.hipR, s.chestR, 4.7 if s.bun else 3.35, 34)
    out.near.append(trunk)
    neck = Path()
    tube(neck, lambda t: (s.chest[0] + (s.head[0] - s.chest[0]) * t, s.chest[1] - 0.4 + (s.head[1] + 0.8 - s.chest[1]) * t), 3.0, 2.9, count=12)
    out.near.append(neck)
    if s.hind[0]:
        out.near.append(leg(haunch, s.hind[0], True))
    if s.front[0]:
        out.near.append(leg(shoulder, s.front[0], False))

    # Head: everything below turns with it.
    turn = T(*s.head).rotateRadians(s.tilt)
    skull = skull_path(72)
    if kind == "fox":
        skull.add(ear((1.5, -0.8), (7.2, 2.5), (0.6, 4.4), 1.0))
    if kind == "puppy":
        skull.ellipse(1.0, -0.3, 5.7, 4.5)
    out.near.append(skull.mapped(turn))

    back, flick = s.ears, 0.9 if twitch else 0
    if kind == "cat":
        out.near.append(ear((-5.1, -1.0), (-4.6 - back * 0.9 - flick, -7.3 + back * 0.9 + flick), (-0.9, -4.1), 0.8).mapped(turn))
        out.near.append(ear((1.2, -4.1), (4.5 - back * 0.9, -7.3 + back * 0.9), (5.1, -1.0), 0.8).mapped(turn))
    elif kind == "fox":
        out.near.append(ear((-5.2, -0.4), (-5.0 - back * 1.1 - flick, -7.8 + back + flick), (-0.5, -3.9), 0.75).mapped(turn))
        out.near.append(ear((0.9, -3.9), (4.7 - back * 1.1, -7.8 + back), (5.2, -0.4), 0.75).mapped(turn))
    elif kind == "bunny":
        for x, lean in ((-2.3, -0.12), (1.5, 0.12)):
            lie = 1.25 if move == "sleep" else back * 1.25
            t = T(x, -2.4).rotateRadians(lean - lie - (flick * 0.25 if x < 0 else 0))
            out.near.append(rounded(-1.35, -6.6 + (0 if back > 0 else 0.5), 2.7, 7.4, 1.35).mapped(t).mapped(turn))
    else:
        t = T(-3.6, -2.6).rotateRadians(0.18 + back * 0.75 + flick * 0.2)
        placed = ellipse(-1.9, -0.9, 3.7, 7.0).mapped(t).mapped(turn)
        out.near.append(placed)
        out.cuts.append(placed)
    return out


# Drawing

def accent(provider): return {"claude": 0xFF9C52, "codex": 0x5CBCF7, "antigravity": 0xB99BFF}[provider]


def bar_ink(dark): return 0xFFFFFF if dark else 0x16181D


def critical(dark):
    """Little left. A pure red sinks into a colored taskbar, so it is lighter
    on dark ones and deeper on light ones."""
    return 0xFF766E if dark else 0xD11F2A


def warning(dark): return 0xFFB84D if dark else 0xB85C00


def alarm(left, dark):
    """The color of a limit with this much left; None while there is plenty."""
    return None if left is None or left > 10 else critical(dark) if left <= 5 else warning(dark)


def body_color(mood, dark):
    """What the whole animal is drawn in, and the little ones on its back."""
    main = mood.weekly if mood.unlimited or mood.session is None else mood.session
    return bar_ink(dark) if mood.waiting or mood.sleeping else alarm(main, dark) or bar_ink(dark)


def draw(c, kind, look, provider, dark, mood, move, step, twitch=False, costume="none", tint=None, line=1.3):
    """One animal facing right in a 40 × 22 box. `tint` replaces the color its
    mood would give it."""
    ps = parts(kind, move, step, twitch)
    main = mood.weekly if mood.unlimited else mood.session if mood.session is not None else mood.weekly
    body = tint or body_color(mood, dark)
    # With this little left the color says it. A faint red could not be seen.
    left = 1 if body != bar_ink(dark) else (0 if mood.waiting else main or 0) / 100

    # The remaining part, counted from the head, is solid; the rest is faint.
    def figure(rgb):
        c.begin_layer()
        if look == "silhouette":
            c.fill_color(color(rgb, 0.62))
            for path in ps.far:
                c.add(path)
            c.fill()
            c.blend(COPY)
            c.fill_color(color(rgb))
            for path in ps.near:
                c.add(path)
                c.fill()
            c.blend(DEST_OUT)
            c.stroke_color(color(0))
            for cut in ps.cuts:
                c.add(cut)
                c.width(0.7)
                c.stroke()
            c.blend(NORMAL)
        else:
            c.add(outline(kind, move, step, twitch, ps))
            for cut in ps.cuts:
                c.add(cut)
            c.stroke_color(color(rgb))
            c.width(line)
            c.round_join()
            c.stroke()
        # Without eyes here, a half-faded face would lose its look.
        if look == "silhouette":
            face(c, ps, look, provider, mood, rgb)
        c.end_layer()

    # Measured along the animal itself, whatever pose it is in.
    bounds = QRectF()
    for path in ps.near:
        bounds = bounds.united(path.q.boundingRect())
    # The line is drawn half outside the shape: all or nothing cuts nowhere.
    edge = -2 if left >= 1 else WIDTH + 2 if left <= 0 else bounds.right() - bounds.width() * left
    if left < 1:
        c.save()
        c.clip_rect(-2, -4, edge + 2, HEIGHT + 8)
        c.alpha(c.p.opacity() * (0.55 if mood.sleeping else 0.38))
        figure(body)
        c.restore()
    if left > 0:
        c.save()
        c.clip_rect(edge, -4, WIDTH - edge + 2, HEIGHT + 8)
        figure(body)
        c.restore()
    if look == "line":
        face(c, ps, look, provider, mood, body)
    else:
        cheeks(c, ps, provider, mood)
    hat(c, costume, ps)


def draw_ground(c, provider, mood, dark):
    """The ground is the week. It stays put while the animal hops or turns."""
    if mood.unlimited or mood.weekly is None or mood.session is None or mood.waiting:
        return
    y, h, x, w = 20.7, 1.3, 1.0, WIDTH - 2

    def bar(x, w, tint):
        if w > 0:
            c.fill_color(tint)
            c.add(rounded(x, y, max(w, h), h, h / 2))
            c.fill()
    bar(x, w, color(bar_ink(dark), 0.24))
    weekly = mood.weekly
    n = w * max(0, min(100, weekly)) / 100
    bar(x + w - n, n, color(alarm(weekly, dark) or accent(provider)))


_outlines = {}


def outline(kind, move, step, twitch, ps):
    """Joining the shapes into one line is slow and there are only a few dozen
    poses, so each result is kept."""
    key = (kind, move, step, twitch)
    if key not in _outlines:
        q = None
        for path in ps.near + ps.far:
            # Discs one after the other: joined pairwise Qt stays exact.
            one = path.q.simplified()
            q = one if q is None else q.united(one)
        _outlines[key] = Path(q)
    return _outlines[key]


def hat(c, costume, ps):
    if costume == "none":
        return
    santa = costume == "santa"
    c.save()
    c.translate(*ps.head)
    c.rotate(ps.tilt)
    cap = Path()
    cap.move((-3.6, -3.3))
    cap.quad((-5.0, -6.8 if santa else -5.6), (-3.4, -7.6 if santa else -6.6))
    cap.quad((3.4, -3.3), (1.6, -8.0 if santa else -6.8))
    cap.close()
    c.fill_color(color(0xE23B3F if santa else 0x6675CF))
    c.add(cap)
    c.fill()
    c.fill_color(color(0xFFFFFF if santa else 0xFFF1DC))
    c.add(rounded(-4.3, -4.2, 8.4, 1.8, 0.9))
    c.fill()
    c.fill_ellipse(-6.3, -7.7 if santa else -6.5, 2.3, 2.3)
    c.restore()


def face(c, ps, look, provider, mood, ink):
    c.save()
    c.translate(*ps.head)
    c.rotate(ps.tilt)
    filled = look == "silhouette"
    c.blend(DEST_OUT if filled else NORMAL)
    c.fill_color(color(ink))
    c.stroke_color(color(ink))
    c.width(0.75)
    c.round_cap()
    y = 0.7
    for x in (-1.0, 2.9):
        if mood.sleeping or mood.blinking:
            c.arc((x, y - 0.2), 0.85, 0.25, pi - 0.25)
            c.stroke()
        else:
            c.fill_ellipse(x - 0.68, y - 0.95, 1.36, 1.9)
    c.fill_ellipse(0.5, 1.95, 0.95, 0.7)
    c.restore()
    if not filled:
        cheeks(c, ps, provider, mood)


def cheeks(c, ps, provider, mood):
    """Cheeks carry the service's color."""
    if mood.waiting:
        return
    c.save()
    c.translate(*ps.head)
    c.rotate(ps.tilt)
    c.fill_color(color(accent(provider)))
    for x in (-2.85, 3.65):
        c.fill_ellipse(x - 0.4, 1.75, 1.5, 1.0)
    c.restore()
