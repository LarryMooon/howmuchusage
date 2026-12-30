"""Port of Props in Sources/UsageCore/RunnerStage.swift: small things around
the animals."""
from math import cos, pi, sin

from .cg import Path, color, rounded


def dot(c, p, r, rgb, alpha=1.0):
    c.fill_color(color(rgb, alpha))
    c.fill_ellipse(p[0] - r, p[1] - r, r * 2, r * 2)


def heart(c, p, s, alpha):
    x, y = p
    path = Path()
    path.move((x, y + s * 0.95))
    path.curve((x, y - s * 0.35), (x - s * 1.7, y - s * 0.1), (x - s * 0.8, y - s * 1.3))
    path.curve((x, y + s * 0.95), (x + s * 0.8, y - s * 1.3), (x + s * 1.7, y - s * 0.1))
    c.fill_color(color(0xFF6F86, alpha))
    c.add(path)
    c.fill()


def star(c, p, r):
    path = Path()
    for i in range(8):
        a, d = i * pi / 4, r if i % 2 == 0 else r * 0.38
        q = (p[0] + cos(a) * d, p[1] + sin(a) * d)
        path.line(q) if i else path.move(q)
    c.fill_color(color(0xFFC83D))
    c.add(path)
    c.fill()


def infinity(c, p):
    x, y = p
    path = Path()
    path.move(p)
    for s in (1.0, -1.0):
        path.curve((x + 4.2 * s, y), (x + 1.5 * s, y - 2.4), (x + 4.2 * s, y - 2.1))
        path.curve(p, (x + 4.2 * s, y + 2.1), (x + 1.5 * s, y + 2.4))
    c.round_cap()
    for w, rgb in ((2.3, 0x4A3000), (1.2, 0xFFD34D)):
        c.stroke_color(color(rgb))
        c.width(w)
        c.add(path)
        c.stroke()


def _z(c, x, y, size):
    h = size / 2
    c.lines([(x - h, y - h), (x + h, y - h), (x - h, y + h), (x + h, y + h)])
    c.stroke()


def snores(c, p, tick, ink):
    c.width(0.8)
    c.round_cap()
    c.round_join()
    for i in range(2):
        rise = (tick + i) % 3
        c.stroke_color(color(ink, 0.9 - i * 0.3))
        _z(c, p[0] + i * 3.2, p[1] - i * 3 - rise * 0.6, 1.7 + i * 0.7)


def snore(c, p, size, tone):
    c.stroke_color(tone)
    c.width(0.95)
    c.round_cap()
    c.round_join()
    _z(c, p[0], p[1], size)


def exclaim(c, p, tone):
    c.stroke_color(tone)
    c.width(1.8)
    c.round_cap()
    c.move((p[0], p[1] - 4))
    c.line(p)
    c.stroke()
    c.fill_color(tone)
    c.fill_ellipse(p[0] - 1, p[1] + 2, 2, 2)


def question(c, p, ink):
    x, y = p
    c.stroke_color(color(ink, 0.8))
    c.width(1.1)
    c.round_cap()
    c.move((x - 1.6, y + 0.6))
    c.curve((x, y + 4), (x - 1.2, y - 2), (x + 4, y + 0.6))
    c.stroke()
    dot(c, (x, y + 6), 0.7, ink, 0.8)


def hand(c, p):
    x, y = p
    c.fill_color(color(0xFFE2C4))
    c.add(rounded(x - 3, y - 0.9, 6, 2.6, 1.3))
    c.fill()
    c.stroke_color(color(0xC98F62))
    c.width(0.35)
    for k in (-1.2, 0.3, 1.8):
        c.move((x + k, y + 0.6))
        c.line((x + k, y + 1.6))
    c.stroke()


def snack(c, kind, p):
    def at(x, y): return (p[0] + x, p[1] + y)

    def triangle(a, b, d, rgb):
        c.fill_color(color(rgb))
        c.lines([a, b, d])
        c.close()
        c.fill()
    if kind == "cat":
        c.fill_color(color(0x8CCBE8))
        c.fill_ellipse(p[0] - 2.4, p[1] - 1.5, 5.4, 3)
        triangle(at(-1.8, 0), at(-4.2, -1.7), at(-4.2, 1.7), 0x8CCBE8)
        dot(c, at(1.7, -0.3), 0.4, 0x22384A)
    elif kind == "puppy":
        c.stroke_color(color(0xF3E6CF))
        c.width(1.5)
        c.move(at(-2, 0.8))
        c.line(at(2, -0.8))
        c.stroke()
        for x, y in ((-2.5, 0.2), (-1.8, 1.7), (2.5, -0.2), (1.8, -1.7)):
            dot(c, at(x, y), 1, 0xF3E6CF)
    elif kind == "bunny":
        triangle(at(-1.5, -1.4), at(1.5, -1.4), at(0, 3.4), 0xFF9040)
        triangle(at(-1.4, -3.6), at(1.4, -3.6), at(0, -1.2), 0x5CB85C)
    else:
        for x, y in ((-1.2, 0.4), (1.2, 0.4), (0, -1.2)):
            dot(c, at(x, y), 1.3, 0x7A5AC8)


def butterfly(c, p, open_):
    x, y = p
    w = 2.4 if open_ else 1.1
    c.fill_color(color(0xFF9EC4))
    for side in (-1, 1):
        c.fill_ellipse(x - w if side < 0 else x, y - 1.9, w, 2.2)
        c.fill_ellipse(x - w * 0.8 if side < 0 else x, y, w * 0.8, 1.5)
    c.stroke_color(color(0x7A4A66))
    c.width(0.6)
    c.move((x, y - 1.6))
    c.line((x, y + 1.4))
    c.stroke()


def ufo(c, p, beam, lit):
    x, y = p
    if beam:
        c.fill_color(color(0xFFF48A, 0.35))
        c.lines([(x - 3, y + 2), (x + 3, y + 2), (x + 10, 21), (x - 10, 21)])
        c.close()
        c.fill()
    c.fill_color(color(0xBFE6FF))
    c.fill_ellipse(x - 3.2, y - 2.6, 6.4, 4.6)
    c.fill_color(color(0x98A2B3))
    c.fill_ellipse(x - 7.5, y - 0.4, 15, 3.2)
    for i in (-1, 0, 1):
        dot(c, (x + i * 4, y + 1.3), 0.65, 0xFFD34D if (lit + i) % 2 == 0 else 0xFF5A5F)
