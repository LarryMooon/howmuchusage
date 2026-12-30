"""Port of Sources/UsageCore/HouseRoom.swift: the furniture, drawn once."""
from math import cos, pi, sin

from .cg import Path, bitmap, color, ellipse, gray, rounded

W, H = 320.0, 190.0


# Warm light for the evening

def warm(alpha, rgb=0xFFC46B): return color(rgb, alpha)


def glow(c, center, radius, alpha, rgb=0xFFB75A, inside=None):
    """Fades out toward the edge."""
    c.save()
    if inside is not None:
        c.add(inside)
        c.clip()
    c.radial([(0, warm(alpha, rgb)), (0.34, warm(alpha * 0.42, rgb)), (0.7, warm(alpha * 0.1, rgb)), (1, warm(0, rgb))], center, radius)
    c.restore()


SWAGS = [(72, 5), (108, 9), (138, 9), (168, 9), (222, 5)]


def dip(a, b): return ((a[0] + b[0]) / 2, max(a[1], b[1]) + 9)


def _bulbs():
    out = []
    for k in range(len(SWAGS) - 1):
        a, b = SWAGS[k], SWAGS[k + 1]
        m, count = dip(a, b), 5 if k == 3 else 4
        for i in range(count):
            t = (i + 0.5) / count
            s = 1 - t
            out.append((s * s * a[0] + 2 * s * t * m[0] + t * t * b[0], s * s * a[1] + 2 * s * t * m[1] + t * t * b[1] + 1.4))
    return out


BULBS = _bulbs()


def on_lamp(p): return 2 <= p[0] < 33 and 10 <= p[1] < 44


def path(f):
    q = Path()
    f(q)
    return q


def poly_path(points):
    q = Path()
    q.lines(points)
    q.close()
    return q


def span(a, b, by, through=False):
    k, i = a, 0
    while k < b - 1e-9 or (through and k <= b + 1e-9):
        yield k
        i += 1
        k = a + i * by


class Room:
    def __init__(self, c, theme, night):
        self.c, self.theme, self.night, self.line = c, theme, night, theme.line

    # Furniture: faint shapes in the silhouette look, faint lines in the line look.
    def put(self, p, t):
        c = self.c
        c.fill_color(self.theme.tone(0 if self.line else t))
        c.add(p)
        c.fill()
        if self.line:
            c.stroke_color(self.theme.tone(0.4))
            c.width(0.9)
            c.round_join()
            c.add(p)
            c.stroke()

    def rr(self, x, y, w, h, r, t): self.put(self.round(x, y, w, h, r), t)
    def round(self, x, y, w, h, r): return rounded(x, y, w, h, min(r, w / 2, h / 2))
    def el(self, x, y, rx, ry, t): self.put(ellipse(x - rx, y - ry, rx * 2, ry * 2), t)
    def poly(self, points, t): self.put(poly_path(points), t)

    def ln(self, points, w, t):
        c = self.c
        c.stroke_color(self.theme.tone(t))
        c.width(w)
        c.round_cap()
        c.round_join()
        c.lines(points)
        c.stroke()

    def bend(self, a, b, d, w, t):
        c = self.c
        c.stroke_color(self.theme.tone(t))
        c.width(w)
        c.round_cap()
        c.move(a)
        c.quad(d, b)
        c.stroke()

    # Fine detail: a change of tone in one look, a hairline in the other.
    def d(self, points, sil, w=0.6, l=0.27): self.ln(points, min(w, 0.6) if self.line else w, l if self.line else sil)
    def dc(self, a, b, e, sil, w=0.6, l=0.27): self.bend(a, b, e, min(w, 0.6) if self.line else w, l if self.line else sil)

    def spot(self, x, y, r, sil, ry=None, l=0.36):
        v = r if ry is None else ry
        self.c.fill_color(self.theme.tone(l if self.line else sil))
        self.c.fill_ellipse(x - r, y - v, r * 2, v * 2)

    def paw(self, x, y, k, sil):
        self.spot(x, y + 0.8 * k, 1.7 * k, sil, ry=1.3 * k)
        for a, b in ((-1.9, -0.7), (-0.7, -1.7), (0.7, -1.7), (1.9, -0.7)):
            self.spot(x + a * k, y + b * k, 0.62 * k, sil)

    def clip(self, p, f):
        self.c.save()
        self.c.add(p)
        self.c.clip()
        f()
        self.c.restore()

    def furniture(self):
        c, theme, line, night = self.c, self.theme, self.line, self.night
        rr, el, d, dc, ln, spot, put, poly, clip = self.rr, self.el, self.d, self.dc, self.ln, self.spot, self.put, self.poly, self.clip
        c.fill_color(theme.tone(0))
        c.fill_rect(0, 0, W, H)
        if not line:
            c.fill_color(theme.tone(0.045))
            c.fill_rect(0, 104, W, H - 104)
        # Wall and floorboards
        ln([(0, 104), (W, 104)], 0.9, 0.4 if line else 0.15)
        d([(0, 99.6), (W, 99.6)], 0.08, 0.7, l=0.18)
        for k, y in enumerate((113, 125, 140, 158, 179)):
            d([(0, y), (W, y)], 0.075, 0.5, l=0.1)
            hh = (12, 15, 18, 21, 11)[k]
            for j in range(5):
                x = j * 74 + (k * 31) % 60 + 6
                d([(x, y), (x + (x - 160) * 0.025, y + hh)], 0.075, 0.5, l=0.1)
        # Light from the window
        if not line and not theme.dark:
            c.fill_color(gray(0, 0.028))
            c.add(poly_path([(108, 104), (168, 104), (212, 190), (116, 190)]))
            c.fill()
        # Rug
        for k in range(44):
            a = k / 44 * 2 * pi
            x, y = 164 + cos(a) * 70, 171.5 + sin(a) * 15.5
            d([(x, y), (x + cos(a) * 3, y + sin(a) * 1.6)], 0.13, 0.7, l=0.2)
        put(ellipse(94, 156, 140, 31), 0.095)
        for k, v in ((0.86, 0.15), (0.6, 0.13)):
            c.stroke_color(theme.tone(0.2 if line else v))
            c.width(0.6 if line else 1)
            if k < 0.7:
                c.set_dash([3, 2.4])
            c.stroke_ellipse(164 - 70 * k, 171.5 - 15.5 * k, 140 * k, 31 * k)
            c.set_dash(None)
        if theme.dark:
            self.drawn_curtains()
        else:
            self.window()
        # Clock face and pictures; the hands are drawn live
        el(204, 21, 9, 9, 0.24)
        el(204, 21, 7.2, 7.2, 0.1)
        for k in range(12):
            a = k / 12 * 2 * pi
            spot(204 + sin(a) * 5.8, 21 - cos(a) * 5.8, 0.62 if k % 3 == 0 else 0.36, 0.42, l=0.4)
        rr(228, 14, 20, 16, 1.6, 0.24)
        rr(230, 16, 16, 12, 0.8, 0.09)

        def fish(q):
            q.ellipse(232.4, 19.4, 8, 4.8)
            q.lines([(239.8, 21.8), (243.4, 19.4), (243.4, 24.2)])
            q.close()
        put(path(fish), 0.34)
        spot(234.6, 21.2, 0.45, 0.1, l=0.4)
        rr(232, 34, 13, 15, 1.4, 0.24)
        rr(233.6, 35.6, 9.8, 11.8, 0.8, 0.09)
        self.paw(238.5, 41.4, 1.25, 0.34)
        # Shelf
        rr(186, 60, 40, 3.2, 1.2, 0.29)
        d([(192, 63.2), (192, 67), (196, 63.4)], 0.22, 0.9, l=0.36)
        d([(220, 63.2), (220, 67), (216, 63.4)], 0.22, 0.9, l=0.36)
        for x, w, h, v in ((189, 3.4, 14, 0.2), (192.8, 2.6, 12, 0.32), (195.8, 3.8, 15.5, 0.25), (200, 2.8, 11.4, 0.36)):
            rr(x, 60 - h, w, h, 0.7, v)
            d([(x + 0.9, 60 - h + 2.4), (x + w - 0.9, 60 - h + 2.4)], 0.1, 0.5)
        c.save()
        c.translate(205.4, 60)
        c.rotate(0.24)
        rr(-1.4, -12.6, 3, 12.4, 0.7, 0.22)
        c.restore()
        rr(212, 53.4, 8.4, 6.6, 1.8, 0.33)
        for dx, n in ((-2.6, 13), (1.4, 19), (4.6, 10)):
            dc((216, 54), (216 + dx * 1.9, 52), (216 + dx * 1.7, 54 + n), 0.27, 0.8, l=0.36)
            for k in span(3, n, 3.2, True):
                spot(216 + dx * 1.7 + (1.1 if int(k * 10) % 2 == 0 else -1.1), 53.4 + k, 1.15, 0.3, ry=0.8, l=0.3)
        # Floor lamp
        rr(16.4, 32, 1.8, 40, 0.9, 0.27)
        poly([(10.4, 14), (24.2, 14), (29.4, 32), (5.2, 32)], 0.36)
        for x in (12.6, 17.3, 22):
            d([(x, 15), (17.3 + (x - 17.3) * 1.72, 31)], 0.28, 0.6)
        ln([(24, 32), (24, 38)], 0.5, 0.4 if line else 0.3)
        spot(24, 38.6, 0.9, 0.36, l=0.4)
        # Sofa
        if not line:
            spot(52, 126.4, 50, 0.02, ry=2.6)
        for x in (13, 86):
            poly([(x, 121), (x + 5, 121), (x + 4, 127.6), (x + 1.2, 127.6)], 0.34)
        rr(9, 63, 86, 56, 12, 0.135)
        rr(12.6, 66.4, 38.6, 36, 8, 0.165)
        rr(52.8, 66.4, 38.6, 36, 8, 0.165)
        for x in (25, 38.6, 65.4, 79):
            spot(x, 78, 0.95, 0.09, l=0.32)
            dc((x - 4.4, 75.4), (x - 1.6, 77.8), (x - 1, 78), 0.11, 0.6, l=0.2)
            dc((x + 4.4, 75.4), (x + 1.6, 77.8), (x + 1, 78), 0.11, 0.6, l=0.2)
        rr(12.6, 97.6, 39, 14.6, 5, 0.215)
        rr(52.4, 97.6, 39, 14.6, 5, 0.215)
        d([(17, 108.6), (47.6, 108.6)], 0.15, 0.6, l=0.2)
        d([(56.6, 108.6), (87, 108.6)], 0.15, 0.6, l=0.2)
        rr(10, 110.6, 84, 13, 5, 0.17)
        c.set_dash([1.6, 1.6])
        d([(20, 120.4), (84, 120.4)], 0.27, 0.5, l=0.24)
        c.set_dash(None)
        for x in (4, 86):
            rr(x, 85, 14.4, 38.6, 7.2, 0.25)
            el(x + 7.2, 92.2, 5.2, 5.2, 0.22)
            dc((x + 7.2, 92.2), (x + 10, 90.4), (x + 7.4, 89.4), 0.32, 0.6)
            d([(x + 3.2, 100), (x + 3.2, 119)], 0.19, 0.6, l=0.2)
            d([(x + 11.2, 100), (x + 11.2, 119)], 0.19, 0.6, l=0.2)

        # Knitted throw and cushions
        def throw_shape(q):
            q.move((84.6, 87))
            q.quad((101.6, 87), (93, 81.4))
            q.line((102.4, 109))
            q.line((85.4, 110))
            q.close()

        def knit():
            for k in range(8):
                for j in range(6):
                    x, y = 84 + j * 3.4, 86 + k * 3.4
                    d([(x, y), (x + 1.7, y + 1.7), (x + 3.4, y)], 0.27, 0.5, l=0.22)
        throw = path(throw_shape)
        put(throw, 0.36)
        clip(throw, knit)
        for k in range(9):
            d([(86 + k * 2, 110 - k * 0.1), (85.7 + k * 2.05, 113.6)], 0.36, 0.7, l=0.36)
        c.save()
        c.translate(27, 89.4)
        c.rotate(-0.18)
        rr(-8.8, -8.8, 17.6, 17.6, 4.6, 0.37)
        for k in (-4.4, 0, 4.4):
            d([(-7.6, k), (7.6, k)], 0.28, 0.9, l=0.2)
        c.restore()
        c.save()
        c.translate(40, 92.4)
        c.rotate(0.2)
        rr(-6.6, -6.6, 13.2, 13.2, 3.8, 0.29)
        self.paw(0, 0.2, 1.15, 0.42)
        c.restore()
        # Cat tower
        if not line:
            spot(270, 137.4, 48, 0.02, ry=2.6)
        rr(225, 130.6, 90, 6, 3, 0.29)
        d([(229, 134.2), (311, 134.2)], 0.22, 0.6, l=0.2)

        def pole(x, a, b):
            q = self.round(x, a, 7.6, b - a, 1.4)
            put(q, 0.2)

            def rope():
                for y in span(a - 1, b + 3, 2.1):
                    d([(x - 0.5, y + 1.2), (x + 8, y - 0.9)], 0.13, 0.6, l=0.24)
            clip(q, rope)
            rr(x - 0.8, a - 0.4, 9.2, 2.6, 1, 0.32)
            rr(x - 0.8, b - 2.2, 9.2, 2.6, 1, 0.32)
        pole(239.8, 87, 131)
        pole(299.2, 34, 131)
        # Ladder
        for x in (228, 236):
            ln([(x, 131), (x + 4, 89.6)], 1.2, 0.4 if line else 0.26)
        for k in range(6):
            y = 125 - k * 6.4
            o = (131 - y) / 41.4 * 4
            ln([(228.4 + o, y), (235.6 + o, y)], 1, 0.34 if line else 0.32)
        rr(265, 89.4, 33, 42, 6, 0.24)
        rr(267.4, 91.8, 28.2, 37.2, 4.4, 0.2)
        for x, y in ((269.4, 94), (293.6, 94), (269.4, 126.8), (293.6, 126.8)):
            spot(x, y, 0.6, 0.34, l=0.34)
        el(281.5, 110, 11.8, 12.4, 0.32)
        el(281.5, 110, 10, 10.8, 0.03)
        if theme.dark:
            glow(c, (281.5, 116), 13, 0.5, inside=ellipse(271.5, 99.2, 20, 21.6))

        def shelf(x, y, w):
            rr(x, y, w, 5, 2.5, 0.31)
            for k in span(x + 1.6, x + w - 1, 1.9):
                d([(k, y + 0.5), (k + (0.5 if int(k) % 2 == 0 else -0.5), y - 1.5)], 0.38, 0.8, l=0.34)
            d([(x + 3, y + 3.2), (x + w - 3, y + 3.2)], 0.22, 0.6, l=0.2)
        shelf(226.6, 84.6, 37)
        shelf(257.6, 60.6, 53)
        rr(271.4, 26.6, 44, 9.4, 4.7, 0.31)
        for k in span(274, 311, 3.6):
            dc((k, 27.6), (k + 1.8, 30.4), (k + 3.6, 27.6), 0.4, 0.8, l=0.3)
        d([(277, 33.4), (310, 33.4)], 0.22, 0.6, l=0.2)
        # Bowls
        rr(110, 111.6, 34, 4.6, 2.3, 0.13)
        for x, food in ((119, True), (135, False)):
            if food:
                for a, b in ((-3.4, 0.2), (-1.4, -1), (0.6, -0.4), (2.6, -1), (4, 0.2), (-0.4, -2)):
                    spot(x + a, 107.4 + b, 1.25, 0.42, l=0.34)
            else:
                el(x, 107.6, 5.4, 1.3, 0.42)
            poly([(x - 6.8, 107.6), (x + 6.8, 107.6), (x + 5.4, 113.6), (x - 5.4, 113.6)], 0.3)
            if food:
                self.paw(x, 110.6, 0.72, 0.16)
            else:
                dc((x - 1.6, 110), (x, 113), (x + 1.6, 110), 0.18, 0.7, l=0.32)
        # Floor cushion
        for k in range(4):
            x, y = 14.6 if k < 2 else 61.4, 145 if k % 2 == 0 else 149
            d([(x, y), (x + (-3 if k < 2 else 3), y + 1.6)], 0.3, 1.1, l=0.34)
        el(38, 147.4, 24, 6.6, 0.17)
        el(38, 145.8, 22.4, 5.4, 0.24)
        el(38, 145.4, 16, 3.4, 0.2)

        # Cardboard scratcher
        def top(q, y):
            q.move((17, y))
            q.curve((46, 176.5), (24, 167), (34, 178))
            q.curve((75, 174), (56, 175), (66, 165))

        def wave_shape(q):
            top(q, 182)
            q.line((77, 182))
            q.close()

        def ribs():
            for x in span(16, 80, 2.2):
                d([(x, 164), (x + 1.1, 173), (x, 183)], 0.17, 0.5, l=0.2)
        wave = path(wave_shape)
        put(wave, 0.24)
        clip(wave, ribs)
        c.stroke_color(theme.tone(0.4 if line else 0.34))
        c.width(1.1)
        top(c, 181.6)
        c.stroke()
        # Feather wand
        ln([(305, 158), (317, 143)], 1.1, 0.4 if line else 0.3)
        dc((317, 143), (311, 139), (309.6, 147), 0.24, 0.5, l=0.34)
        for a, b in ((-2.4, 6), (0, 7), (2.2, 5.6)):
            dc((309.6, 147), (309.6 + a, 149), (309.6 + a, 147 + b), 0.38, 1.1, l=0.36)

    def window(self):
        c, theme, line, night = self.c, self.theme, self.line, self.night
        rr, el, d, dc, ln, spot, put = self.rr, self.el, self.d, self.dc, self.ln, self.spot, self.put
        glass = self.round(108, 16, 60, 54, 1.5)
        rr(105.5, 13.5, 65, 59, 3, 0.2)
        put(glass, 0.07)

        def outside():
            if night:
                for x, y, r in ((116, 24, 0.7), (127, 33, 0.5), (122, 45, 0.6), (146, 22, 0.5), (162, 40, 0.6), (133, 20, 0.5), (157, 49, 0.45)):
                    spot(x, y, r, 0.4, l=0.4)
            else:
                for x, y in ((118, 27), (146, 37)):
                    for a, b, r in ((-4, 0, 2.6), (0, -1.6, 3.4), (4.4, 0, 2.6)):
                        spot(x + a, y + b, r, 0.2, l=0.14)
            for x, h, w in ((106, 13, 14), (119, 19, 11), (129, 11, 13), (141, 16, 10), (150, 22, 9), (158, 12, 13)):
                put(path(lambda q: q.rect(x, 70 - h, w, h + 4)), 0.115)
                for yy in span(72 - h, 68, 4.4):
                    for xx in span(x + 2.4, x + w - 2, 3.6):
                        if (int(xx * 7) + int(yy * 3)) % 3 != 0:
                            c.fill_color(theme.tone(0.3 if night else 0.16))
                            c.fill_rect(xx, yy, 1.3, 1.7)
        self.clip(glass, outside)
        el(154, 28, 6, 6, 0.44)
        if night:
            spot(152.2, 26.6, 1.3, 0.36, l=0.24)
            spot(156, 30, 0.9, 0.36, l=0.24)
            spot(155.4, 25.4, 0.6, 0.36, l=0.24)
        else:
            for k in range(8):
                a = k / 8 * 2 * pi
                ln([(154 + cos(a) * 7.8, 28 + sin(a) * 7.8), (154 + cos(a) * 9.8, 28 + sin(a) * 9.8)], 0.8, 0.34 if line else 0.36)
        rr(136.8, 15, 2.4, 56, 0, 0.2)
        rr(107, 41.4, 62, 2.2, 0, 0.2)
        rr(101, 72, 74, 4, 1.6, 0.27)
        d([(104, 77.2), (172, 77.2)], 0.1, 0.6)
        # Curtains
        self.rail()
        for x, s in ((98, 1), (178, -1)):
            def curtain(q):
                q.move((x, 10))
                q.line((x + 18 * s, 10))
                q.quad((x + 6 * s, 56), (x + 17 * s, 40))
                q.quad((x + 11 * s, 91), (x + 8 * s, 72))
                q.line((x - 3 * s, 91))
                q.close()
            put(path(curtain), 0.165)
            for a, b, e in ((3.6, 1.4, 0.6), (8, 3, 3.6), (12.6, 4.6, 7.4)):
                dc((x + a * s, 11), (x + (a + 0.6) * s, 40), (x + b * s, 56), 0.09, 0.7)
                dc((x + b * s, 58), (x + (b + e) / 2 * s, 74), (x + e * s, 90), 0.09, 0.7)
            rr(min(x - 1.6 * s, x + 7 * s), 54.6, 8.6, 3.4, 1.7, 0.33)
            for k in range(4):
                spot(x + (1.6 + k * 5) * s, 9.4, 1, 0.34, l=0.4)
        # Plants on the sill
        rr(116.4, 63.4, 9, 8.6, 2, 0.3)
        rr(115.4, 62.2, 11, 2.6, 1.2, 0.36)
        for dx, dy in ((-5.6, -7), (-2.6, -12), (1.6, -13), (5.4, -8.4)):
            def leaf(q):
                q.move((120.6, 62))
                q.quad((120.9 + dx, 62 + dy), (119 + dx * 0.9, 57 + dy * 0.35))
                q.quad((121.6, 62), (122.4 + dx * 0.5, 58 + dy * 0.3))
                q.close()
            put(path(leaf), 0.29)
        rr(147, 66, 7, 6, 1.6, 0.3)
        rr(148.4, 58.4, 4.2, 8, 2.1, 0.36)
        for x, y in ((149.4, 60.6), (151.2, 62.6), (149.8, 64.4)):
            spot(x, y, 0.35, 0.2, l=0.4)

    def rail(self):
        self.ln([(91, 8), (185, 8)], 1.7, 0.4 if self.line else 0.3)
        self.spot(90.6, 8, 1.9, 0.34, l=0.4)
        self.spot(185.4, 8, 1.9, 0.34, l=0.4)

    def drawn_curtains(self):
        """Evening: the curtains are closed, down to the sill."""
        for x, s in ((95, 1), (181, -1)):
            def shape(q):
                q.move((x, 10))
                q.line((x + 44.4 * s, 10))
                q.quad((x + 44 * s, 72), (x + 42.4 * s, 42))
                # A soft hem.
                for k in range(5):
                    start = x + (44 - k * 9.2) * s
                    q.quad((start - 9.2 * s, 72), (start - 4.6 * s, 74.8))
                q.close()

            def folds():
                for k in range(9):
                    a, lean, deep = x + (3.4 + k * 4.8) * s, (1.2 if k % 2 == 0 else -1) * s, k % 3 == 0
                    self.dc((a, 11), (a + lean, 42), (a - lean * 0.4, 74), 0.08 if deep else 0.21, 1.4 if deep else 0.8, l=0.24 if deep else 0.14)
            panel = path(shape)
            self.put(panel, 0.15)
            self.clip(panel, folds)
            for k in range(9):
                self.spot(x + (2 + k * 5) * s, 9.4, 1, 0.34, l=0.4)
        self.rail()
        self.rr(99, 72, 78, 4, 1.6, 0.27)
        self.d([(104, 77.2), (172, 77.2)], 0.1, 0.6)
        # A cactus, and a candle in a jar
        self.rr(163.4, 65, 7.4, 7, 1.6, 0.3)
        self.rr(165, 57.4, 4.2, 8, 2.1, 0.36)
        for x, y in ((166, 59.6), (167.8, 61.6), (166.4, 63.4)):
            self.spot(x, y, 0.35, 0.2, l=0.4)
        self.rr(104.4, 63, 8.4, 9, 2, 0.24)
        self.c.fill_color(warm(0.34))
        self.c.add(self.round(105.6, 66.6, 6, 4.4, 1))
        self.c.fill()
        self.d([(105.8, 65), (105.8, 69)], 0.4, 0.6, l=0.3)
        # The wire of the fairy lights
        for a, b in zip(SWAGS, SWAGS[1:]):
            self.bend(a, dip(a, b), b, 0.5, 0.34 if self.line else 0.32)
        # A mushroom lamp beside the basket
        self.rr(207, 128, 6, 9, 2.6, 0.34)
        self.put(ellipse(204.6, 134.6, 10.8, 3.6), 0.26)

    def basket(self):
        body = poly_path([(152, 116), (190, 116), (187.6, 151), (154.4, 151)])
        self.put(body, 0.24)

        def weave():
            for r in range(9):
                for q in range(9):
                    x, y = 151 + q * 4.6 + (0 if r % 2 == 0 else 2.3), 119 + r * 3.7
                    self.dc((x, y + 1), (x + 1.6, y - 1.1), (x + 3.4, y + 1), 0.33, 1, l=0.22)
        self.clip(body, weave)

        def arch(a, r):
            def f(q):
                q.move((a, 151))
                q.line((a, 134))
                q.arc((171, 134), r, pi, 0)
                q.line((171 + r, 151))
                q.close()
            return path(f)
        self.put(arch(160, 11), 0.36)
        self.put(arch(162, 9), 0.03)
        self.put(ellipse(162.4, 146, 17.2, 5.6), 0.3)
        self.rr(148.4, 109, 45.2, 9, 4.5, 0.33)
        for k in range(12):
            self.d([(150.6 + k * 3.6, 116.6), (153.4 + k * 3.6, 110.4)], 0.24, 0.9, l=0.24)
        self.d([(151, 150.6), (191, 150.6)], 0.33, 1.4, l=0.4)

    def box(self):
        poly, d = self.poly, self.d
        poly([(262, 166), (304, 166), (302.6, 187), (263.4, 187)], 0.27)
        poly([(262, 166), (250, 171.4), (252.4, 175), (263, 170.4)], 0.35)
        poly([(304, 166), (316, 171.4), (313.6, 175), (303, 170.4)], 0.35)
        d([(253.4, 172), (262, 168.2)], 0.28, 0.6)
        d([(312.6, 172), (304, 168.2)], 0.28, 0.6)
        poly([(278.6, 166), (287.4, 166), (287.2, 175.6), (285.4, 174.4), (283, 175.8), (280.6, 174.4), (278.8, 175.6)], 0.38)
        for x in (268.4, 273):
            d([(x, 183.4), (x, 178.4)], 0.46, 0.8, l=0.4)
            d([(x - 1.4, 179.8), (x, 178), (x + 1.4, 179.8)], 0.46, 0.8, l=0.4)
        self.rr(290, 177, 10, 7, 0.8, 0.4)
        for y in (179, 180.8, 182.4):
            d([(291.4, y), (291.4 + (4 if y > 182 else 7), y)], 0.24, 0.5, l=0.3)


FRAMES = {"room": (0, 0, W, H), "basket": (146, 106, 50, 48), "box": (248, 163, 71, 26)}
_kept = {}


def forget(): _kept.clear()


def picture(piece, theme, night, scale):
    key = (piece, theme.key, night, scale)
    if key not in _kept:
        if len(_kept) > 12:
            _kept.clear()
        x, y, w, h = FRAMES[piece]
        pw, ph = round(w * scale), round(h * scale)

        def draw(c):
            room = Room(c, theme, night)
            {"room": room.furniture, "basket": room.basket, "box": room.box}[piece]()
        _kept[key] = bitmap(pw, ph, pw / w, ph / h, draw, x, y)
    return _kept[key]
