"""Sources/UsageCore/RunnerStage.swift: the animals of the menu bar row."""
import random as _random
from dataclasses import dataclass, replace
from datetime import datetime
from math import cos, floor, pi, sin

from PySide6.QtCore import QRectF, Qt
from PySide6.QtGui import QFont, QFontMetricsF

from . import props, runners
from .cg import CLEAR, NORMAL, color, rounded
from .models import Mood
from .runners import HEIGHT, STEPS, WIDTH

TICK, GAP = 0.1, 2.0
SCENES = {"hop": 1.2, "wake": 1.6, "pet": 2.6, "snack": 2.6, "stretch": 2.6, "boop": 3, "refill": 3, "race": 3.2, "butterfly": 4, "ball": 4, "fireworks": 4.6, "ufo": 4.6}
AMBIENT = ("boop", "ball", "race", "butterfly", "stretch")


def costume_at(d):
    """Santa hats from 24 to 26 December, nightcaps from 1 to 5 in the morning."""
    return "santa" if d.month == 12 and 24 <= d.day <= 26 else "nightcap" if 1 <= d.hour < 5 else "none"


@dataclass(frozen=True)
class Figure:
    provider: str
    kind: str
    mood: Mood
    move: str
    step: int
    twitch: bool = False
    stale: bool = False
    kittens: int = 0


def row_width(count, spread=0): return max(1, count) * (WIDTH + spread) + max(0, count - 1) * GAP


@dataclass(frozen=True)
class Picture:
    """One finished picture of the row. Equal pictures look the same."""
    look: str
    figures: tuple = ()
    scene: str = None
    tick: int = 0
    actor: int = 0
    costume: str = "none"
    float: int = 0
    only: int = None
    spread: float = 0  # room behind every figure, for its numbers

    @property
    def width(self): return row_width(len(self.figures), self.spread)

    def left(self, slot): return slot * (WIDTH + GAP + self.spread)

    def mirrored(self, slot):
        """A pair faces each other; three walk in a row."""
        return len(self.figures) == 2 and slot == 1

    def alone(self, slot):
        """One figure, still in its place: a few dozen pictures cover every pair."""
        one = self.figures[slot]
        return replace(self, only=slot, scene=None, tick=0, actor=0, figures=(one,) * len(self.figures),
                       float=self.float if one.mood.unlimited or one.mood.sleeping else 0)

    def draw(self, c, dark):
        scene, t = self.scene, self.tick
        time = t * TICK
        u = min(1, time / SCENES[scene]) if scene else 0
        near = u / 0.25 if u < 0.25 else (1 - u) / 0.2 if u > 0.8 else 1
        ink = runners.bar_ink(dark)
        for slot, f in enumerate(self.figures):
            if self.only not in (None, slot):
                continue
            mine, sx, sy, turn = slot == self.actor, 0.0, 0.0, 0.0

            def pose(move, every=1): return dict(move=move, step=(t // every) % STEPS[move])

            def eyes(**v): return dict(mood=replace(f.mood, **v))
            if scene == "boop":
                sx = near * 3
                f = replace(f, **pose("walk")) if near < 1 else replace(f, **pose("sit", 4), **eyes(blinking=True))
            elif scene == "ball":
                n = int(u * 4)
                v = u * 4 - n
                f = replace(f, **pose("sit", 4))
                if v < 0.14 if (n % 2 == 0) == (slot == 0) else v > 0.86:
                    sy = -1.3
            elif scene == "race":
                f, sx = replace(f, **pose("run")), sin(u * pi * 2 + slot * 1.4) * 1.4
            elif scene in ("butterfly", "fireworks"):
                f = replace(f, **pose("sit", 4))
            elif mine and scene == "stretch":
                f = replace(f, **pose("stretch" if u < 0.85 else "sit", 4))
            elif mine and scene == "wake":
                f, sy = replace(f, **pose("sit", 4)), -abs(sin(u * pi * 2)) * 2.4
            elif mine and scene == "pet":
                f, turn = replace(f, **pose("sit", 4), **eyes(blinking=True)), sin(time * 5) * 0.03
            elif mine and scene == "snack":
                f = replace(f, **pose("sit", 4), **eyes(blinking=u > 0.45 and (t // 2) % 2 == 0))
            elif mine and scene == "hop":
                f, sy, turn = replace(f, move="run", step=0), -sin(u * pi) * 4.5, -2 * pi * max(0, min(1, (u - 0.1) / 0.8))
            elif mine and scene == "refill":
                f, sy = replace(f, **pose("sit", 4)), -abs(sin(u * pi * 3)) * 1.6
            elif mine and scene == "ufo":
                f, sy = replace(f, **pose("sit", 4)), -2.6 * max(0, min(1, (u - 0.28) / 0.18 if u < 0.6 else (0.9 - u) / 0.18))
                turn = sin(time * 6) * 0.1 if sy < -0.2 else 0

            left, mirrored = self.left(slot), self.mirrored(slot)
            c.save()
            c.translate(left, 0)
            if mirrored:
                c.translate(WIDTH, 0)
                c.scale(-1, 1)
            if f.stale:
                c.alpha(0.6)
            runners.draw_ground(c, f.provider, f.mood, dark)
            c.restore()

            c.save()
            c.translate(left - sx if mirrored else left + sx, sy)
            if mirrored:
                c.translate(WIDTH, 0)
                c.scale(-1, 1)
            if turn:
                c.translate(19, 13)
                c.rotate(turn)
                c.translate(-19, -13)
            if f.stale:
                c.alpha(0.6)
            if f.kittens:
                c.begin_layer()  # the gap around the young must not cut what is below
            runners.draw(c, f.kind, self.look, f.provider, dark, f.mood, f.move, f.step, f.twitch, self.costume)
            if f.kittens:
                self._kittens(c, f, dark, mirrored)
                c.end_layer()
            head = runners.skeleton(f.move, f.step).head
            if f.mood.unlimited and not f.mood.sleeping and not f.kittens:
                props.infinity(c, (9, 4 + (0 if self.float % 2 == 0 else 0.6)))
            if mine and (scene == "pet" or (scene == "snack" and u > 0.6)):
                for i in range(2):
                    v = (u * 2 + i * 0.5) % 1
                    props.heart(c, (head[0] - 9 - i * 4, 9 - v * 8), 1.6, 1 - v)
            if mine and scene == "pet":
                props.hand(c, (head[0] + sin(time * 6) * 1.8, head[1] - 5.2))
            if mine and scene == "snack" and u < 0.45:
                props.snack(c, f.kind, (head[0] + 1.2, -4 + u * 30))
            c.restore()
            # Letters are never mirrored.
            if f.mood.sleeping:
                props.snores(c, (left + (7 if mirrored else 30), 7), self.float, ink)
            if f.mood.waiting:
                props.question(c, (left + (30 if mirrored else 10), 3), ink)
        if scene:
            self._props(c, u, time, near)

    def _kittens(self, c, f, dark, mirrored):
        """Up to three, two on the back and one on top. From four on a number
        takes the top place."""
        s, seated = runners.skeleton(f.move, f.step), f.move == "sit"

        def back(t):
            m, bx, by = 1 - t, (s.hip[0] + s.chest[0]) / 2, (s.hip[1] + s.chest[1]) / 2 - s.arch * 2
            x, y = m * m * s.hip[0] + 2 * m * t * bx + t * t * s.chest[0], m * m * s.hip[1] + 2 * m * t * by + t * t * s.chest[1]
            return x, y - (s.hipR + (s.chestR - s.hipR) * t) * 0.9 + 0.8
        low, nxt = ((9.6, 12.6), (4.6, 20)) if seated else (back(0.62), back(0.02))
        places = [low, (nxt[0] - (0 if seated else 1.6), nxt[1]), ((low[0] + nxt[0]) / 2 - 0.4, min(low[1], nxt[1]) - (0 if seated else 4.8))]
        shown = 2 if f.kittens > 3 else f.kittens
        for i in reversed(range(shown)):
            # One family, one color: asleep as faint as she is, red when she is.
            mood = Mood(0 if f.mood.sleeping else 100, 100, sleeping=f.mood.sleeping, blinking=(f.step + i * 3) % 11 == 0)
            step = (f.step + i * 4) % STEPS["loaf"]
            c.save()
            # The menu bar ends just above; ears must not be cut off.
            c.translate(places[i][0], max(places[i][1], 9.2))
            c.scale(0.45, 0.45)
            c.translate(-17, -20)
            # Cut the mother away under her young.
            c.save()
            c.blend(CLEAR)
            c.fill_color(color(0))
            c.stroke_color(color(0))
            c.width(0.1 if self.look == "line" else 3)
            c.round_join()
            for path in runners.parts(f.kind, "loaf", step).near:
                c.add(path)
                c.fill_stroke()
            c.blend(NORMAL)
            c.restore()
            runners.draw(c, f.kind, self.look, f.provider, dark, mood, "loaf", step,
                         tint=runners.body_color(f.mood, dark), line=1.7)
            c.restore()
        if f.kittens > shown:
            badge(c, f"+{f.kittens - shown}", f.provider, mirrored)

    def _props(self, c, u, time, near):
        scene, middle = self.scene, self.width / 2
        home = self.left(self.actor) + (21 if self.mirrored(self.actor) else 19)
        if scene == "boop" and near >= 1:
            props.heart(c, (middle, 3.4 + sin(time * 5) * 0.5), 2.2, 1)
        elif scene == "ball":
            n = int(u * 4)
            v = u * 4 - n
            x = middle + (24 * v - 12) * (1 if n % 2 == 0 else -1)
            props.dot(c, (x, 12 - sin(pi * v) * 9), 1.9, 0xFF5A5F)
            props.dot(c, (x - 0.6, 11.3 - sin(pi * v) * 9), 0.5, 0xFFFFFF)
        elif scene == "butterfly":
            props.butterfly(c, (middle - 14 * cos(2 * pi * u), 4 + 2 * sin(4 * pi * u)), self.tick % 2 == 0)
        elif scene == "wake":
            for x in (-9, 0, 9):
                props.star(c, (home + x, 8 - 7 * u - abs(x) * 0.1), 1.5)
        elif scene == "refill" and u > 0.15:
            v = (u - 0.15) / 0.85
            for i in range(16):
                c.save()
                c.translate(home - 18 + (i * 7.7) % 36 + sin(v * 6 + i) * 1.5, -4 + v * 28 * (0.6 + (i % 5) * 0.14))
                c.rotate(v * 9 + i)
                c.fill_color(color((0xFF6B6B, 0xFFD34D, 0x62D57C, 0x4DABF7, 0xB197FC)[i % 5]))
                c.fill_rect(-0.9, -0.5, 1.8, 1)
                c.restore()
        elif scene == "fireworks":
            for i, rgb in enumerate((0xFF6B6B, 0xFFD34D, 0x62D57C, 0xB197FC, 0x4DABF7)):
                v = (u * 3 + i * 0.23) % 1
                x, y = self.width * (0.08 + 0.21 * i), (5, 3.5, 6, 3, 5.5)[i]
                if v < 0.3:
                    props.dot(c, (x, 22 - (22 - y) * v / 0.3), 0.7, rgb)
                    continue
                for m in range(12):
                    a, d = m * pi / 6, (v - 0.3) * (13 if m % 2 == 0 else 8)
                    props.dot(c, (x + cos(a) * d, y + sin(a) * d * 0.8 + (v - 0.3) * 3), 0.95, 0xFFFFFF if m % 3 == 0 else rgb, max(0, 1 - (v - 0.3) / 0.75))
        elif scene == "ufo":
            x = home - 70 + 70 * u / 0.25 if u < 0.25 else home + (u - 0.92) / 0.08 * 90 if u > 0.92 else home
            props.ufo(c, (x, 0), 0.25 < u < 0.92, self.tick // 2)


def badge(c, text, provider, mirrored):
    font = QFont("Segoe UI")
    font.setPixelSize(62)  # set large and scaled down: hinting would make it wobble
    font.setWeight(QFont.DemiBold)
    font.setHintingPreference(QFont.PreferNoHinting)
    width = QFontMetricsF(font).horizontalAdvance(text) / 10
    c.fill_color(color({"claude": 0xF07A22, "codex": 0x2F8FD8, "antigravity": 0x7C5AD6}[provider]))
    c.add(rounded(0.4, 0, width + 4.4, 7.6, 3.8))
    c.fill()
    c.save()
    c.translate(0.4 + (width + 2.2 if mirrored else 2.2), 0)
    c.scale(-0.1 if mirrored else 0.1, 0.1)
    c.p.setFont(font)
    c.p.setPen(color(0xFFFFFF))
    c.p.drawText(QRectF(-20, 0, width * 10 + 40, 74), Qt.AlignCenter, text)
    c.restore()


@dataclass(frozen=True)
class Actor:
    provider: str
    kind: str
    mood: Mood
    stale: bool
    kittens: int = 0


class Stage:
    """Decides what the runners do. Time comes in from outside."""

    def __init__(self, now, random=_random.uniform):
        self.look, self.still, self.actors, self.scene = "silhouette", False, [], None
        self.random, self.deck, self.spread = random, [], 0
        self.next_scene = now + random(20, 40)

    @property
    def awake(self): return bool(self.actors) and all(not a.mood.sleeping and not a.mood.waiting and not a.stale for a in self.actors)

    def update(self, actors, now):
        old, self.actors = self.actors, actors
        if self.still or [a.provider for a in old] != [a.provider for a in actors] or not self.awake:
            self.scene = None
            return
        if self.scene:
            return
        for i, a in enumerate(actors):
            b, m = old[i].mood, a.mood
            if not b.unlimited and not b.waiting and not old[i].stale and b.session is not None and m.session is not None and m.session >= 99 and m.session - b.session >= 20:
                return self.play("refill", i, now)
            if b.sleeping:
                return self.play("wake", i, now)
            if b.activity == 2 and m.activity == 0:
                return self.play("stretch", i, now)

    def play(self, kind, actor, now):
        """Plays a scene now, for a click or a hover."""
        if not self.still and actor < len(self.actors) and not self.actors[actor].mood.waiting and not self.actors[actor].mood.sleeping:
            self.scene = (kind, now, actor)

    @property
    def interval(self):
        busy = any(a.mood.activity == 2 and not a.mood.sleeping and not a.mood.waiting for a in self.actors)
        return TICK if self.scene or busy else TICK * 2

    def advance(self, now):
        if self.still:
            self.scene = None
            return
        if self.scene and not 0 <= now - self.scene[1] < SCENES[self.scene[0]]:
            self.scene, self.next_scene = None, now + self.random(30, 60)
        if self.scene or now < self.next_scene:
            return
        self.next_scene = now + self.random(30, 60)
        # With little ones on her back she keeps walking.
        if len(self.actors) != 2 or not self.awake or any(a.kittens for a in self.actors):
            return
        day = datetime.fromtimestamp(now)
        if (day.month, day.day) == (1, 1) and self.random(0, 1) < 0.6:
            return self.play("fireworks", 0, now)
        lead = 0 if self.random(0, 1) < 0.5 else 1
        if self.random(0, 1) < 1 / 200:
            return self.play("ufo", lead, now)
        if not self.deck:
            left = list(AMBIENT)
            while left:
                self.deck.append(left.pop(min(len(left) - 1, int(self.random(0, 1) * len(left)))))
        self.play(self.deck.pop(), lead, now)

    def picture(self, now):
        base, figures = 0 if self.still else floor(now / TICK), []
        for i, a in enumerate(self.actors):
            clock, m = base + i * 5, a.mood

            def step(move, every): return move, (clock // every) % STEPS[move]
            if m.sleeping: move = step("sleep", 8)
            elif m.waiting: move = step("sit", 8)
            elif m.activity == 2: move = step("run", 1)
            elif m.activity == 1 or a.kittens: move = step("walk", 2)
            else:
                # Resting: a little of everything, half a minute each.
                turn = ("sit", "groom", "loaf", "sit", "belly", "loaf")[(clock // 300) % 6]
                move = step(turn, 2 if turn == "groom" else 4)
            blink = not self.still and not m.sleeping and (clock // 2 + i * 11) % 23 == 0
            twitch = not self.still and not m.sleeping and (clock // 2 + 7) % 61 == 0
            figures.append(Figure(a.provider, a.kind, replace(m, blinking=blink, frame=0, activity=0), *move, twitch, a.stale, 0 if m.waiting else a.kittens))
        out = Picture(self.look, tuple(figures), costume=costume_at(datetime.fromtimestamp(now)),
                      float=(base // 8) % 6 if any(a.mood.unlimited or a.mood.sleeping for a in self.actors) else 0, spread=self.spread)
        if self.scene and not self.still:
            out = replace(out, scene=self.scene[0], tick=max(0, floor((now - self.scene[1]) / TICK)), actor=self.scene[2])
        return out
