"""Sources/UsageCore/PixelPals.swift 의 픽셀 캐릭터를 옮긴 것 (38x20 칸, 몸이 곧 게이지).

원작: LarryMooon (MIT) https://github.com/LarryMooon/howmuchusage
"""
from math import atan2, floor, pi, sin, sqrt

W, H = 38, 20
KINDS = ["snail", "cat", "fox", "whale"]
FACES_RIGHT = {"fox"}

BASE = dict(outline="#F4EFE4", ink="#272842", cream="#FFF4D7", rose="#F38787", dust="#C9BFAE",
            white="#FFFFFF", sleepZ="#8F9BD0", question="#7D8585", sweatLight="#BFE6FF",
            sweatDark="#7CC7F2", warning="#F0A020", critical="#E5484D")
CLAUDE = dict(BASE, main="#FF9C52", shade="#E0702F", empty="#5A3A2E", notch="#80594A", light="#FFE0BD")
WAITING = dict(BASE, main="#AAB1B1", shade="#8B9292", empty="#5F6565", notch="#5F6565", light="#D5D9D9")


def rnd(v):
    return floor(v + 0.5)


def ink_for(n):
    return "critical" if n <= 5 else "warning" if n <= 10 else "main"


class Pal:
    def __init__(self, session, weekly, sleeping=False, waiting=False, activity=0, frame=0, blinking=False):
        self.s, self.w = session, weekly
        self.sleeping, self.waiting, self.blinking = sleeping, waiting, blinking
        self.activity, self.frame = activity, frame
        self.odd = frame % 2 == 1
        self.moving = activity > 0 and not sleeping and not waiting
        self.inhale = 1 if (not self.moving and not waiting and self.odd) else 0
        self.low = not sleeping and not waiting and any(v is not None and v <= 10 for v in (session, weekly))
        self.out = []

    def draw(self, kind):
        """(x, y, 너비, 높이, 색) 목록. 모두 오른쪽을 보게 뒤집는다."""
        getattr(self, kind)()
        pal = WAITING if self.waiting else CLAUDE
        bob = -1 if self.moving and self.odd and kind != "snail" else 0
        flip = kind not in FACES_RIGHT
        return [((W - x - w) if flip else x, y + bob, w, h, pal[i]) for x, y, w, h, i in self.out]

    # 공통 부품
    def px(self, x, y, w, h, ink):
        if w > 0 and h > 0:
            self.out.append((x, y, w, h, ink))

    def box(self, x, y, w, h, fill):
        self.px(x + 1, y, w - 2, h, "outline")
        self.px(x, y + 1, w, h - 2, "outline")
        self.px(x + 1, y + 1, w - 2, h - 2, fill)

    def blob(self, rows, fill):
        for y, a, b in rows:
            self.px(a - 1, y - 1, b - a + 3, 3, "outline")
        for y, a, b in rows:
            self.px(a, y, b - a + 1, 1, fill)

    def gauge(self, x, y, length, h, n, direction, wave=None):
        if n is None:
            return
        filled = max(1 if n > 0 else 0, rnd(length * max(0, n) / 100))
        fill = ink_for(n)
        for i in range(length + 1):
            cx, cy = x + direction * i, y + (wave(i, length) if wave else 0)
            if i == length:
                self.px(cx, cy, 1, h, "outline")
                continue
            self.px(cx, cy - 1, 1, h + 2, "outline")
            if i >= filled:
                self.px(cx, cy, 1, h, "notch" if i == length // 2 else "empty")
                continue
            cap = i == filled - 1 and filled < length and fill == "main"
            self.px(cx, cy, 1, h, "light" if cap else fill)
            if not cap:
                self.px(cx, cy, 1, 1, "light")

    def eyes(self, a, b, y):
        if self.sleeping or self.blinking:
            self.px(a - 1, y + 1, 2, 1, "ink"); self.px(b, y + 1, 2, 1, "ink")
        elif self.waiting:
            self.px(a, y + 1, 1, 1, "ink"); self.px(b, y + 1, 1, 1, "ink")
        else:
            self.px(a, y, 1, 2, "ink"); self.px(b, y, 1, 2, "ink")

    def legs(self, xs, y):
        step = self.frame % 4
        for k, x in enumerate(xs):
            lift = self.moving and ((k % 2 == 0 and step == 0) or (k % 2 == 1 and step == 2))
            dx, dy = int(lift and self.activity == 2), -int(lift)
            self.px(x + dx, y + dy, 2, 1, "shade")
            self.px(x + dx, y + 1 + dy, 2, 1, "outline")

    def marks(self, sweat, zzz, question):
        if self.low:
            x, y = sweat
            self.px(x, y, 1, 1, "sweatLight"); self.px(x, y + 1, 1, 1, "sweatDark")
        if self.sleeping:
            x, y = zzz[0], zzz[1] - self.frame % 3
            self.px(x, y, 3, 1, "sleepZ"); self.px(x + 1, y + 1, 1, 1, "sleepZ"); self.px(x, y + 2, 3, 1, "sleepZ")
        if self.waiting:
            x, y = question
            self.px(x, y, 3, 1, "question"); self.px(x + 2, y + 1, 1, 1, "question")
            self.px(x + 1, y + 2, 1, 1, "question"); self.px(x + 1, y + 4, 1, 1, "question")

    def ears(self, l, r):
        for x, d in ((l, 1), (r, -1)):
            self.px(x, 1, 1, 3, "outline"); self.px(x + d, 2, 1, 2, "outline")
            self.px(x + 2 * d, 3, 1, 1, "outline"); self.px(x + d, 3, 1, 1, "shade")

    # 캐릭터
    def fox(self):
        def wave(phase):
            def f(i, length):
                if self.sleeping or self.waiting:
                    return 0
                if self.activity == 0:
                    return -1 if self.odd and i > length - 4 else 0
                if i < 4:
                    return 0
                return rnd(sin(self.frame * pi / 2 + i * 0.5 + phase) * (1.4 if self.activity == 2 else 0.8))
            return f
        self.gauge(20, 5, 17, 3, self.s, -1, wave(0))
        self.gauge(20, 10, 17, 3, self.w, -1, wave(1.6))
        self.box(19, 7 - self.inhale, 9, 8 + self.inhale, "main"); self.px(21, 12, 5, 2, "cream")
        self.legs([20, 23, 28, 31], 15)
        self.box(26, 4, 11, 10, "main")
        self.ears(27, 35)
        self.eyes(29, 33, 7)
        self.px(28, 10, 1, 1, "rose"); self.px(34, 10, 1, 1, "rose")
        self.px(30, 10, 3, 3, "cream"); self.px(31, 10, 1, 1, "ink")
        if self.activity == 2 and self.moving and self.odd:
            self.px(15, 16, 2, 1, "dust")
        self.marks((37, 5), (33, 0), (22, 0))

    def cat(self):
        self.box(9, 6 - self.inhale, 26, 9 + self.inhale, "main")
        self.gauge(11, 8, 21, 2, self.s, 1)
        self.gauge(11, 11, 21, 2, self.w, 1)
        tip = self.frame % 2 if self.moving else 0
        self.box(33, 3, 3, 6, "main"); self.box(34 + tip, 1, 3, 4, "main")
        self.legs([11, 15, 27, 31], 15)
        self.box(1, 4, 10, 10, "main")
        self.ears(2, 9)
        for x, y in ((5, 5), (4, 6), (6, 6)):
            self.px(x, y, 1, 1, "shade")
        self.eyes(3, 7, 8)
        self.px(2, 10, 1, 1, "rose"); self.px(8, 10, 1, 1, "rose")
        self.px(4, 10, 3, 2, "cream"); self.px(5, 10, 1, 1, "ink")
        if self.activity == 2 and self.moving and self.odd:
            self.px(36, 16, 2, 1, "dust")
        self.marks((0, 4), (4, 0), (16, 1))

    def whale(self):
        if self.moving:
            fy = [0, -1, 0, 1][self.frame % 4] * (2 if self.activity == 2 else 1)
        else:
            fy = -1 if self.odd and not self.sleeping else 0
        self.blob([(y, 9, 10) for y in range(4, 8)], "light")

        def stream(y, length, n, lift):
            if n is None:
                return

            def w(i, total):
                u = i / total
                spray = -1 if self.moving and i > total - 3 and (self.frame + i) % 2 == 1 else 0
                return rnd(-lift * 4 * u * (1 - u)) + spray
            filled = rnd(length * max(0, n) / 100)
            self.gauge(11, y, length, 2, n, 1, w)
            for i in range(max(0, filled - 1)):
                if (i + (0 if self.sleeping else self.frame)) % 4 == 0:
                    self.px(11 + i, y + 1 + w(i, length), 1, 1, "white")
            if filled > 0 and not self.sleeping and not self.waiting:
                k, tx, ty = self.frame % 3, 11 + length, y + w(length, length) + 2
                self.px(tx + int(k > 0), ty + k, 1, 1, "light")
        stream(2, 21, self.s, 1.6)
        stream(6, 14, self.w, 1)
        self.blob([(10, 27, 30), (11, 27, 31), (12, 27, 31), (13, 26, 30)], "main")
        self.blob([(6 + fy, 30, 31), (6 + fy, 35, 36), (7 + fy, 30, 32), (7 + fy, 34, 36),
                   (8 + fy, 31, 35), (9 + fy, 32, 34)], "main")
        self.blob([(8, 5, 17), (9, 3, 21), (10, 2, 24), (11, 1, 27), (12, 1, 27), (13, 1, 27), (14, 1, 27),
                   (15, 2, 26), (16, 3, 23), (17, 6, 19)], "main")
        self.px(4, 15 - self.inhale, 19, 1 + self.inhale, "cream"); self.px(6, 16, 15, 1, "cream")
        self.eyes(6, 6, 10)
        self.px(7, 13, 1, 1, "rose"); self.px(2, 13, 3, 1, "ink"); self.px(9, 8, 2, 1, "ink")
        self.marks((1, 7), (4, 3), (17, 3))

    def snail(self):
        bob = -1 if self.moving and self.odd else -self.inhale
        wig = self.frame % 2 if self.moving else 0
        self.box(1, 14, 33, 4, "light")
        if self.moving:
            self.px(4 + (self.frame % 4) * 7, 16, 3, 1, "main")
        self.box(1, 8, 7, 8, "main"); self.px(5, 12, 1, 1, "rose"); self.px(2, 13, 2, 1, "ink")
        self.px(2, 4, 1, 4, "outline"); self.px(6, 4, 1, 4, "outline")
        self.box(-wig, 0, 4, 4, "main"); self.box(5 + wig, 0, 4, 4, "main")
        if self.sleeping or self.blinking:
            self.px(1 - wig, 2, 2, 1, "ink"); self.px(6 + wig, 2, 2, 1, "ink")
        else:
            self.px(1 - wig, 1, 1, 2, "ink"); self.px(6 + wig, 1, 1, 2, "ink")

        def part(n, f, edge):
            if n is None:
                return "shade"
            share = n / 100
            if n <= 0 or f >= share:
                return "notch" if 0.47 < f < 0.5 else "empty"
            return "light" if n > 10 and f > share - edge else ink_for(n)
        for y in range(18):
            for x in range(11, 30):
                dx, dy = x + 0.5 - 20, y + 0.5 - 8
                d = sqrt(dx * dx + dy * dy)
                f = (atan2(dx, -dy) % (2 * pi)) / (2 * pi)
                if d > 8.3:
                    continue
                if d > 7.3 or 3.7 < d <= 4.6 or (-0.6 < dx < 0 and dy < 0):
                    ink = "outline"
                elif d > 4.6:
                    ink = part(self.s, f, 0.05)
                else:
                    ink = part(self.w, f, 0.09)
                self.px(x, y + bob, 1, 1, ink)
        self.px(19, 7 + bob, 2, 2, "outline")
        if self.moving and self.activity == 2 and self.odd:
            self.px(34, 17, 2, 1, "dust")
        self.marks((9, 8), (10, 4), (9, 3))
