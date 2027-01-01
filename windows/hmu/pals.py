"""Sources/UsageCore/PixelPals.swift: 38 x 20 pixel characters whose bodies
are the gauges, the upper one the 5-hour session, the lower one the week.
A pixel is (x, y, width, height, ink, slot)."""
import random
from dataclasses import replace
from math import atan2, cos, floor, pi, sin, sqrt

KINDS = ("fox", "cat", "whale", "snail")
WIDTH, HEIGHT, GAP = 38, 20, 4
SCENES = {"boop": 2.8, "ball": 3.9, "race": 3.2, "blanket": 3.2, "butterfly": 4, "stretch": 2.4, "wake": 2.4, "crown": 2.4}
BEAT = 0.2

INKS = dict(ink=0x272842, cream=0xFFF4D7, rose=0xF38787, gold=0xFFCB53, goldShade=0xE0A020, dust=0xC9BFAE, white=0xFFFFFF, sleepZ=0x8F9BD0,
            question=0x7D8585, sweatLight=0xBFE6FF, sweatDark=0x7CC7F2, warning=0xF0A020, critical=0xE5484D)
BODY = {"waiting": (0xAAB1B1, 0x8B9292, 0x5F6565, 0x5F6565, 0xD5D9D9), "claude": (0xFF9C52, 0xE0702F, 0x5A3A2E, 0x80594A, 0xFFE0BD),
        "codex": (0x5CBCF7, 0x2F86D0, 0x26374F, 0x46607F, 0xD9F1FF),
        "antigravity": (0xB99BFF, 0x8660D6, 0x3A2E58, 0x63538A, 0xE9DEFF)}


def rgb(ink, provider, waiting, dark):
    if ink == "outline":
        return 0xF4EFE4 if dark else 0x272842
    if ink in INKS:
        return INKS[ink]
    return BODY["waiting" if waiting else provider][("main", "shade", "empty", "notch", "light").index(ink)]


def rnd(v): return floor(v + 0.5)
def beats(level, sleeping): return 8 if sleeping else {2: 1, 1: 2}.get(level, 4)
def interval(level, sleeping): return BEAT * beats(level, sleeping)
def pair_width(count, spread=0): return max(1, count) * (WIDTH + spread) + max(0, count - 1) * GAP  # spread: room for numbers
def moving(m): return m.activity > 0 and not m.sleeping and not m.waiting
def ink_for(n): return "critical" if n <= 5 else "warning" if n <= 10 else "main"


class Canvas:
    def __init__(self, ox=0, oy=0, mirrored=False, slot=0):
        self.pixels, self.ox, self.oy, self.mirrored, self.slot = [], ox, oy, mirrored, slot

    def px(self, x, y, w, h, ink):
        if w > 0 and h > 0:
            self.pixels.append((self.ox + (WIDTH - x - w if self.mirrored else x), self.oy + y, w, h, ink, self.slot))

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
        filled, fill = max(1 if n > 0 else 0, rnd(length * max(0, n) / 100)), ink_for(n)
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

    def infinity(self, x, y, frame):
        """Seven wide, bobbing, with a glint that runs along it."""
        y += 0 if frame % 4 < 2 else 1
        parts = [(1, 0, 2), (4, 0, 2), (0, 1, 1), (3, 1, 1), (6, 1, 1), (1, 2, 2), (4, 2, 2)]
        for dx, dy, w in parts:
            self.px(x + dx - 1, y + dy, w + 2, 1, "ink")
            self.px(x + dx, y + dy - 1, w, 3, "ink")
        for dx, dy, w in parts:
            self.px(x + dx, y + dy, w, 1, "gold")
        lx, ly = [(1, 0), (3, 1), (5, 2), (6, 1), (5, 0), (3, 1), (1, 2), (0, 1)][frame % 8]
        self.px(x + lx, y + ly, 1, 1, "white")

    def eyes(self, m, a, b, y):
        if m.sleeping or m.blinking:
            self.px(a - 1, y + 1, 2, 1, "ink"); self.px(b, y + 1, 2, 1, "ink")
        elif m.waiting:
            self.px(a, y + 1, 1, 1, "ink"); self.px(b, y + 1, 1, 1, "ink")
        else:
            self.px(a, y, 1, 2, "ink"); self.px(b, y, 1, 2, "ink")

    def legs(self, m, xs, y):
        step = m.frame % 4
        for k, x in enumerate(xs):
            lift = moving(m) and ((k % 2 == 0 and step == 0) or (k % 2 == 1 and step == 2))
            dx, dy = int(lift and m.activity == 2), -int(lift)
            self.px(x + dx, y + dy, 2, 1, "shade")
            self.px(x + dx, y + 1 + dy, 2, 1, "outline")

    def marks(self, m, sweat, zzz, question):
        if not m.sleeping and not m.waiting and any(v is not None and v <= 10 for v in (m.session, m.weekly)):
            self.px(*sweat, 1, 1, "sweatLight"); self.px(sweat[0], sweat[1] + 1, 1, 1, "sweatDark")
        if m.sleeping:
            x, y = zzz[0], zzz[1] - m.frame % 3
            self.px(x, y, 3, 1, "sleepZ"); self.px(x + 1, y + 1, 1, 1, "sleepZ"); self.px(x, y + 2, 3, 1, "sleepZ")
        if m.waiting:
            x, y = question
            self.px(x, y, 3, 1, "question"); self.px(x + 2, y + 1, 1, 1, "question")
            self.px(x + 1, y + 2, 1, 1, "question"); self.px(x + 1, y + 4, 1, 1, "question")

    def ears(self, l, r):
        for x, d in ((l, 1), (r, -1)):
            self.px(x, 1, 1, 3, "outline"); self.px(x + d, 2, 1, 2, "outline"); self.px(x + 2 * d, 3, 1, 1, "outline"); self.px(x + d, 3, 1, 1, "shade")

    def draw(self, kind, m):
        self.odd = m.frame % 2 == 1
        self.inhale = int(not moving(m) and not m.waiting and self.odd)
        getattr(self, "_" + kind)(m)

    def _fox(self, m):
        """Two tails are the gauges; they swish harder the busier the fox is."""
        def wave(phase):
            def f(i, length):
                if m.sleeping or m.waiting: return 0
                if m.activity == 0: return -1 if self.odd and i > length - 4 else 0
                return 0 if i < 4 else rnd(sin(m.frame * pi / 2 + i * 0.5 + phase) * (1.4 if m.activity == 2 else 0.8))
            return f
        if m.unlimited:
            self.gauge(20, 6, 17, 6, m.weekly, -1, wave(0.8)); self.infinity(6, 0, m.frame)
        else:
            self.gauge(20, 5, 17, 3, m.session, -1, wave(0)); self.gauge(20, 10, 17, 3, m.weekly, -1, wave(1.6))
        self.box(19, 7 - self.inhale, 9, 8 + self.inhale, "main"); self.px(21, 12, 5, 2, "cream")
        self.legs(m, [20, 23, 28, 31], 15)
        self.box(26, 4, 11, 10, "main")
        self.ears(27, 35)
        self.eyes(m, 29, 33, 7)
        self.px(28, 10, 1, 1, "rose"); self.px(34, 10, 1, 1, "rose"); self.px(30, 10, 3, 3, "cream"); self.px(31, 10, 1, 1, "ink")
        if m.activity == 2 and moving(m) and self.odd:
            self.px(15, 16, 2, 1, "dust")
        self.marks(m, (37, 5), (33, 0), (22, 0))

    def _cat(self, m):
        """The long body carries two stripes as gauges."""
        self.box(9, 6 - self.inhale, 26, 9 + self.inhale, "main")
        if m.unlimited:
            self.gauge(11, 8, 21, 5, m.weekly, 1); self.infinity(17, 1, m.frame)
        else:
            self.gauge(11, 8, 21, 2, m.session, 1); self.gauge(11, 11, 21, 2, m.weekly, 1)
        tip = m.frame % 2 if moving(m) else 0
        self.box(33, 3, 3, 6, "main"); self.box(34 + tip, 1, 3, 4, "main")
        self.legs(m, [11, 15, 27, 31], 15)
        self.box(1, 4, 10, 10, "main")
        self.ears(2, 9)
        for x, y in ((5, 5), (4, 6), (6, 6)):
            self.px(x, y, 1, 1, "shade")
        self.eyes(m, 3, 7, 8)
        self.px(2, 10, 1, 1, "rose"); self.px(8, 10, 1, 1, "rose"); self.px(4, 10, 3, 2, "cream"); self.px(5, 10, 1, 1, "ink")
        if m.activity == 2 and not m.sleeping and self.odd:
            self.px(36, 16, 2, 1, "dust")
        self.marks(m, (0, 4), (4, 0), (16, 1))

    def _whale(self, m):
        """Two arching water streams from the blowhole are the gauges."""
        go = moving(m)
        fy = [0, -1, 0, 1][m.frame % 4] * (2 if m.activity == 2 else 1) if go else -1 if self.odd and not m.sleeping else 0
        self.blob([(y, 9, 10) for y in range(4, 8)], "light")

        def arch(lift):
            def f(i, length):
                u = i / length
                spray = -1 if go and i > length - 3 and (m.frame + i) % 2 == 1 else 0
                return rnd(-lift * 4 * u * (1 - u)) + spray
            return f

        def stream(y, length, n, lift):
            if n is None:
                return
            w, filled = arch(lift), rnd(length * max(0, n) / 100)
            self.gauge(11, y, length, 2, n, 1, w)
            for i in range(max(0, filled - 1)):
                if (i + (0 if m.sleeping else m.frame)) % 4 == 0:
                    self.px(11 + i, y + 1 + w(i, length), 1, 1, "white")
            if filled > 0 and not m.sleeping and not m.waiting:
                k, tx, ty = m.frame % 3, 11 + length, y + w(length, length) + 2
                self.px(tx + int(k > 0), ty + k, 1, 1, "light")
                if k == 2:
                    self.px(tx - 2, ty + 1, 1, 1, "light")
        if m.unlimited:
            self.gauge(11, 3, 20, 4, m.weekly, 1, arch(1.6))
        else:
            stream(2, 21, m.session, 1.6); stream(6, 14, m.weekly, 1)
        self.blob([(10, 27, 30), (11, 27, 31), (12, 27, 31), (13, 26, 30)], "main")
        self.blob([(6 + fy, 30, 31), (6 + fy, 35, 36), (7 + fy, 30, 32), (7 + fy, 34, 36), (8 + fy, 31, 35), (9 + fy, 32, 34)], "main")
        self.blob([(8, 5, 17), (9, 3, 21), (10, 2, 24), (11, 1, 27), (12, 1, 27), (13, 1, 27), (14, 1, 27), (15, 2, 26), (16, 3, 23), (17, 6, 19)], "main")
        self.px(4, 15 - self.inhale, 19, 1 + self.inhale, "cream"); self.px(6, 16, 15, 1, "cream")
        self.eyes(m, 6, 6, 10)
        self.px(7, 13, 1, 1, "rose"); self.px(2, 13, 3, 1, "ink"); self.px(9, 8, 2, 1, "ink")
        if m.unlimited:
            self.infinity(1, 2, m.frame)
        self.marks(m, (1, 7), (4, 3), (17, 3))

    def _snail(self, m):
        """Shell: outer ring = 5 hours, inner pie = week."""
        bob, wig = -1 if moving(m) and self.odd else -self.inhale, m.frame % 2 if moving(m) else 0
        self.box(1, 14, 33, 4, "light")
        if moving(m):
            self.px(4 + (m.frame % 4) * 7, 16, 3, 1, "main")
        self.box(1, 8, 7, 8, "main"); self.px(5, 12, 1, 1, "rose"); self.px(2, 13, 2, 1, "ink")
        self.px(2, 4, 1, 4, "outline"); self.px(6, 4, 1, 4, "outline")
        self.box(-wig, 0, 4, 4, "main"); self.box(5 + wig, 0, 4, 4, "main")
        if m.sleeping or m.blinking:
            self.px(1 - wig, 2, 2, 1, "ink"); self.px(6 + wig, 2, 2, 1, "ink")
        else:
            self.px(1 - wig, 1, 1, 2, "ink"); self.px(6 + wig, 1, 1, 2, "ink")

        def part(n, f, edge):
            if n is None: return "shade"
            if n <= 0 or f >= n / 100: return "notch" if 0.47 < f < 0.5 else "empty"
            return "light" if n > 10 and f > n / 100 - edge else ink_for(n)
        for y in range(18):
            for x in range(11, 30):
                dx, dy = x + 0.5 - 20, y + 0.5 - 8
                d, f = sqrt(dx * dx + dy * dy), (atan2(dx, -dy) % (2 * pi)) / (2 * pi)
                if d > 8.3:
                    continue
                if d > 7.3 or (-0.6 < dx < 0 and dy < 0): ink = "outline"
                elif m.unlimited: ink = part(m.weekly, f, 0.05)
                elif d > 4.6: ink = part(m.session, f, 0.05)
                elif d > 3.7: ink = "outline"
                else: ink = part(m.weekly, f, 0.09)
                self.px(x, y + bob, 1, 1, ink)
        self.px(19, 7 + bob, 2, 2, "outline")
        if moving(m) and m.activity == 2 and self.odd:
            self.px(34, 17, 2, 1, "dust")
        if m.unlimited:
            self.infinity(30, 6, m.frame)
        self.marks(m, (9, 8), (10, 4), (9, 3))


def pixels(pals, scene=None, progress=0.0, actor=0, spread=0):
    """The menu bar row of (kind, mood): one, or two facing each other,
    optionally in a scene."""
    if len(pals) < 2:
        c = Canvas()
        for kind, mood in pals:
            c.draw(kind, mood)
        return c.pixels
    if len(pals) > 2:
        # Three walk in a row and do not play together.
        out = []
        for slot, (kind, mood) in enumerate(pals):
            c = Canvas(slot * (WIDTH + GAP + spread), -1 if moving(mood) and mood.frame % 2 and kind != "snail" else 0, kind != "fox", slot)
            c.draw(kind, mood)
            out += c.pixels
        return out
    u, shift, heart, ball, jump, busy = max(0.0, min(1.0, progress)), 0, False, None, [0, 0], None
    target = 1 if actor == 1 else 0
    center = (31, 48)[target]
    if scene == "boop":
        shift = rnd((u / 0.3 if u < 0.3 else 1 if u < 0.72 else max(0, (1 - u) / 0.28)) * 3)
        heart, busy = 0.32 < u < 0.75, 1 if u < 0.3 or u > 0.72 else 0
    elif scene == "race":
        busy = 2
    elif scene == "ball":
        n = min(2, int(u * 3))
        v, left = u * 3 - n, n % 2 == 0
        ball = rnd(32 + 13 * v if left else 45 - 13 * v), rnd(8 - 7 * sin(pi * v))
        if v > 0.9:
            jump[1 if left else 0] = -1
    elif scene == "wake":
        jump[target] = -rnd(abs(sin(u * pi * 2)) * 2)
    elif scene == "butterfly":
        jump[0 if u < 0.5 else 1] = -rnd(abs(sin(u * pi * 2)))
    out = []
    for slot, (kind, mood) in enumerate(pals[:2]):
        if busy is not None:
            # The scene clock keeps the stride independent of the idle timer.
            mood = replace(mood, activity=busy, frame=int(u * SCENES[scene] / interval(busy, False)))
        if scene == "stretch" and slot == target:
            mood = replace(mood, blinking=0.2 < u < 0.75, activity=0, frame=int(0.15 < u < 0.8))
        bob = -1 if moving(mood) and mood.frame % 2 and kind != "snail" else 0
        c = Canvas(shift if slot == 0 else WIDTH + GAP - shift, bob + jump[slot], (slot == 0) != (kind == "fox"), slot)
        c.draw(kind, mood)
        out += c.pixels

    def prop(x, y, w, h, ink): out.append((x, y, w, h, ink, -1))
    if scene == "butterfly":
        x, y, wing = rnd(40 - 11 * cos(2 * pi * u)), rnd(4 + 2 * sin(4 * pi * u)), int(u * 20) % 2 + 1
        prop(x - wing, y, wing, 2, "rose"); prop(x + 1, y, wing, 2, "rose"); prop(x, y + 1, 1, 2, "goldShade")
    elif scene == "crown":
        y = rnd(2 * abs(cos(u * pi)))
        prop(center - 3, y + 2, 7, 2, "goldShade"); prop(center - 3, y + 2, 7, 1, "gold")
        for dx in (-3, 0, 3):
            prop(center + dx, y, 1, 2, "gold")
    elif scene == "blanket":
        w = max(1, rnd(min(1, u * 3, (1 - u) * 5) * 15))
        x = 37 - w if target == 0 else 43
        prop(x, 14, w, 4, "sleepZ"); prop(x, 14, w, 1, "cream")
        for col in range(1, w, 3):
            prop(x + col, 16, 1, 1, "white")
    elif scene in ("wake", "stretch"):
        y = 7 - rnd(5 * u)
        for dx in (-6, 6):
            prop(center + dx - 1, y, 3, 1, "gold"); prop(center + dx, y - 1, 1, 3, "gold")
    if ball:
        prop(*ball, 2, 2, "gold"); prop(ball[0], ball[1] + 1, 1, 1, "goldShade")
    if heart:
        hx = pair_width(2) // 2 - 2
        for x, y, w in ((1, 0, 1), (3, 0, 1), (0, 1, 5), (1, 2, 3), (2, 3, 1)):
            prop(hx + x, y, w, 1, "rose")
    return out


class Animator:
    """Frame counters, blinks and the occasional scene (PalAnimator)."""

    def __init__(self, now):
        self.pals, self.still = [], False  # (provider, kind, mood, stale)
        self.frames, self.last, self.blink_until, self.next_blink = {}, {}, {}, {}
        self.scene, self.actor, self.sleepers = None, 0, set()
        self.next_scene, self.deck, self.last_scene = now + random.uniform(20, 40), [], None

    def update(self, new, now):
        old, self.pals = self.pals, new
        moods = [p[2] for p in new]
        if self.still or len(new) != 2 or [p[0] for p in old] != [p[0] for p in new]:
            self.scene, self.sleepers = None, {p[0] for p in new if p[2].sleeping}
            return
        self.sleepers |= {p[0] for p in new if p[2].sleeping}
        if any(p[2].waiting or p[3] for p in new):
            self.scene = None
            return
        if any(m.sleeping for m in moods):
            if all(m.sleeping for m in moods) or not self.scene or self.scene[0] != "blanket" or not moods[self.actor].sleeping:
                self.scene = None
            i = next((i for i in (0, 1) if moods[i].sleeping and not old[i][2].sleeping), None)
            if i is not None and not moods[1 - i].sleeping:
                self.actor, self.scene = i, ("blanket", now)
            return
        woke = next((i for i in (0, 1) if new[i][0] in self.sleepers), None)
        rest = next((i for i in (0, 1) if old[i][2].activity > 0 and moods[i].activity == 0), None)
        if woke is not None:
            self.sleepers, self.actor, self.scene = set(), woke, ("wake", now)
        elif all(m.activity == 2 for m in moods) and any(p[2].activity < 2 for p in old):
            self.scene = ("race", now)
        elif rest is not None:
            self.actor, self.scene = rest, ("stretch", now)

    @property
    def interval(self):
        if self.scene or self.blink_until:
            return BEAT
        return min([interval(p[2].activity, p[2].sleeping) for p in self.pals] + [interval(0, False)])

    def tick(self, now):
        if self.still:
            return
        self.blink_until = {p: t for p, t in self.blink_until.items() if now < t}
        for provider, _, mood, _ in self.pals:
            if now - self.last.get(provider, 0) >= interval(mood.activity, mood.sleeping) - BEAT / 2:
                self.frames[provider], self.last[provider] = self.frames.get(provider, 0) + 1, now
            if now >= self.next_blink.get(provider, 0):
                self.blink_until[provider], self.next_blink[provider] = now + BEAT * 0.75, now + random.uniform(3, 7)
        if self.scene and now - self.scene[1] > SCENES[self.scene[0]]:
            self.scene, self.next_scene = None, now + random.uniform(30, 60)
        elif not self.scene and now >= self.next_scene:
            if len(self.pals) == 2 and all(not p[2].sleeping and not p[2].waiting and not p[3] for p in self.pals):
                if not self.deck:
                    self.deck = random.sample(["boop", "ball", "race", "butterfly", "crown"], 5)
                    if self.deck[-1] == self.last_scene:
                        self.deck.reverse()
                self.last_scene = self.deck.pop()
                self.actor, self.scene = random.randint(0, 1), (self.last_scene, now)
            else:
                self.next_scene = now + random.uniform(30, 60)

    def content(self, now, spread=0):
        """(pixels, what each slot is) for the row right now."""
        row = [(kind, replace(mood, frame=0 if self.still else self.frames.get(p, 0), blinking=not self.still and now < self.blink_until.get(p, 0)))
               for p, kind, mood, _ in self.pals]
        scene = None if self.still else self.scene
        progress = (now - scene[1]) / SCENES[scene[0]] if scene else 0
        return tuple(pixels(row, scene and scene[0], progress, self.actor, spread)), tuple((p, m.waiting, stale) for p, _, m, stale in self.pals)


def paint(c, content, dark):
    """One unit for each pixel; draw into a bitmap without smoothing."""
    from .cg import color
    px, who = content
    for x, y, w, h, ink, slot in px:
        provider, waiting, stale = who[slot] if 0 <= slot < len(who) else (who[0][0] if who else "claude", False, False)
        c.fill_color(color(rgb(ink, provider, waiting, dark), 0.55 if stale else 1))
        c.fill_rect(x, y, w, h)
