"""Sources/UsageCore/CatHouse.swift: every session is a cat, every subagent a kitten.

Nothing is prerecorded. Each cat carries a short script of steps and picks a
new one when it runs out. Points are (x, y), y grows downward; the room is
320 x 190. A step is a tuple whose first item names it:
  ("go", point, top) ("hop", stop, height) ("act", act, seconds, right)
  ("arrive", place) ("spin", seconds) ("meet", id) ("yarn", rounds, play)
  ("mount",) ("dismount",) ("ride", ride, point) ("vanish",)
A stop is (point, layer).
"""
import math
import random as _random
from collections import namedtuple
from dataclasses import dataclass, field

from . import catpose
from .catart import COATS
from .room import on_lamp

W, H = 320.0, 190.0
MAX_ADULTS, MAX_KITTENS, MAX_LITTER = 12, 6, 20
MAX_LEAVING = 8  # more on their way out at once is a stampede
FLOOR_TOP = 112.0
# Closer than this (for cats of size 1) they would sit inside one another.
# Depth counts double: a cat in front hides the one behind.
ROOM = 22.0
BOX_AT = (283.0, 181.0)
STROLL, TROT, DASH = 24.0, 40.0, 128.0
YARN_ROOM = (22.0, 234.0)
NAMES = {"claude": "Claude", "codex": "Codex"}


@dataclass
class Child:
    id: str
    title: str


@dataclass
class Session:
    id: str
    provider: str
    name: str
    project: str
    state: str  # working, waiting, resting
    children: list = field(default_factory=list)


# stand: where to stand on the floor before the first jump; stops: the jumps up
Spot = namedtuple("Spot", "stand stops right")
_LOW, _HIGH = ((245.0, 84.4), 90.0), ((281.0, 60.4), 89.0)
SPOTS = {
    "sofa": Spot((64.0, 134.0), [((65.0, 101.6), 60.0)], True),
    "sofaEnd": Spot((34.0, 134.0), [((31.0, 101.6), 61.0)], False),
    "tray": Spot((208.0, 154.0), [_LOW, _HIGH, ((293.0, 28.8), 88.0)], False),
    "perch": Spot((208.0, 154.0), [_LOW], True),
    "shelf": Spot((208.0, 154.0), [_LOW, _HIGH], False),
    "cube": Spot((268.0, 146.0), [((281.0, 122.0), 40.0)], False),
    "box": Spot((238.0, 184.0), [((283.0, 181.0), 186.0)], False),
    "sill": Spot((137.0, 124.0), [((135.0, 72.2), 30.0)], True),
    "cushion": Spot((38.0, 147.4), [], True),
    "rugLeft": Spot((126.0, 170.0), [], True),
    "rugRight": Spot((204.0, 171.0), [], False),
    "corner": Spot((92.0, 140.0), [], False),
}
# Where resting cats sleep, best first.
BEDS = ["sofa", "tray", "cushion", "cube", "sofaEnd", "box", "rugLeft", "sill", "rugRight", "corner", "perch", "shelf"]
RIDES = ("vacuum", "basket", "balloon", "gift")
ENTRANCES = ("stroll", "dash", "leap", "box") + RIDES


def is_nook(place): return place in ("cube", "box")
def clamp(v, a, b): return min(b, max(a, v))


def fnv(text):
    h = 14_695_981_039_346_656_037
    for b in text.encode("utf-8"):
        h = ((h ^ b) * 1_099_511_628_211) & 0xFFFFFFFFFFFFFFFF
    return h >> 33


class Cat:
    __slots__ = ("id", "provider", "mother", "order", "name", "detail", "state", "kind", "coat", "size", "head_scale",
                 "x", "y", "lift", "layer", "place", "bed", "speed", "right", "face", "rotation", "scale",
                 "act", "u", "pose", "blend_from", "blend_act", "blend", "script", "elapsed", "origin", "origin_lift",
                 "origin_layer", "spun", "hits", "riding", "free", "still", "seat", "leaving", "trail", "emote", "blink", "gaze", "rise")

    def __init__(s, id, provider, name, detail, state, kind, coat, size, head_scale, mother=None):
        s.id, s.provider, s.mother, s.name, s.detail = id, provider, mother, name, detail
        s.state, s.kind, s.coat, s.size, s.head_scale = state, kind, coat, size, head_scale
        s.order = 0
        s.x, s.y, s.lift = 0.0, 160.0, 0.0
        s.layer = s.place = s.bed = None  # layer is set on furniture; on the floor cats are layered by y
        s.speed, s.right, s.face, s.rotation, s.scale = 0.0, True, 1.0, 0.0, 1.0
        s.act, s.u, s.pose = "sit", 0.0, catpose.at("sit", 0)
        s.blend_from = s.blend_act = None
        s.blend = 1.0
        s.script, s.elapsed = [], 0.0
        s.origin, s.origin_lift, s.origin_layer = (0.0, 0.0), 0.0, None
        s.spun, s.hits = 0.0, 0
        s.riding = s.free = s.leaving = False
        s.still, s.trail, s.emote = 0.0, [], None
        s.seat = None  # where a kitten waits while its mother stays put
        s.blink, s.gaze, s.rise = 2.0, 0.0, 1.0

    @property
    def is_kitten(s): return s.mother is not None

    @property
    def airborne(s):
        """Its present step moves it through the air."""
        if not s.script:
            return False
        step = s.script[0]
        return step[0] in ("hop", "ride", "mount", "dismount") or (step[0] == "yarn" and step[2] == "pounce")

    @property
    def outside(s): return s.x < -4 or s.x > W + 4

    @property
    def entrance(s):
        """What is left of the way in."""
        for i in range(len(s.script) - 1, -1, -1):
            if s.script[i][0] == "ride":
                return s.script[:i + 1]
        if not s.outside:
            return []
        for i, step in enumerate(s.script):
            if step[0] in ("go", "hop"):
                return s.script[:i + 1]
        return list(s.script)

    @property
    def arriving(s): return s.outside or bool(s.entrance)

    @property
    def asleep(s): return s.act == "sleep"

    @property
    def depth(s): return s.y if s.layer is None else s.layer

    @property
    def nook(s):
        """Inside the cube or the box, where only the face shows."""
        if s.act == "leap":
            return None
        return "cube" if s.layer == 40 else "box" if s.layer == 186 else None


class Prop:
    """Something a cat came with. It leaves by itself afterwards."""
    __slots__ = ("ride", "owner", "provider", "size", "x", "y", "lift", "way", "tilt", "age", "alone")

    def __init__(s, ride, owner, provider, size, x, y, way):
        s.ride, s.owner, s.provider, s.size, s.x, s.y, s.way = ride, owner, provider, size, x, y, way
        s.lift = s.tilt = s.age = 0.0
        s.alone = None  # seconds since the cat got off


class Thing:
    def __init__(s, **v): s.__dict__.update(v)


@dataclass
class Label:
    provider: str
    is_kitten: bool
    kind: str
    name: str
    detail: str
    state: str
    kittens: int
    anchor: tuple


class CatHouse:
    def __init__(self, seed=None):
        self.rng = _random.Random(seed)
        self.cats, self.props, self.residents, self.deck = [], [], [], []
        self.time = 0.0
        self.yarn = Thing(x=86.0, v=0.0, angle=0.0, lift=0.0, end=1.0)
        self.pom = Thing(x=0.0, v=0.0)
        self.mouse = Thing(x=246.0, v=0.0, lift=0.0, rise=0.0)
        self.laser = None  # (point, seconds left)
        self.lamp_pulled = False
        self.hidden_adults = 0

    def random(self, a, b): return self.rng.uniform(a, max(a, b))
    def dice(self, top): return int(self.random(0, top))

    def by_id(self, id):
        return next((c for c in self.cats if c.id == id), None)

    # Residents

    def settle(self, sessions, kinds, greeting=False):
        """Puts everyone where they would be by now. For opening the house."""
        self.cats, self.props = [], []
        self.update(sessions, kinds, arriving=False)
        for _ in range(120):
            self.advance(0.05)
        if not greeting:
            return
        # A few of the busy ones come in while you watch, one after another.
        adults = [c for c in self.cats if not c.is_kitten]
        busy = [c.id for c in adults if c.state != "resting"]
        late = set((busy or [c.id for c in adults])[:3])
        self.cats = [c for c in self.cats if c.id not in late and c.mother not in late]
        for n, session in enumerate(s for s in self.residents if s.id in late):
            kind = kinds.get(session.provider, "cat")
            self._add(session, kind, True, 0.3 + n * 1.3)
            self._update_kittens(session, kind, False)

    def update(self, sessions, kinds, arriving=True):
        """Follows the sessions: newcomers walk in, kittens come out of the
        basket, whoever is gone leaves."""
        wanted = list(sessions)
        # Both services live here even while nothing of theirs is running.
        for provider in sorted(kinds):
            if not any(s.provider == provider for s in sessions):
                wanted.append(Session("home-" + provider, provider, NAMES[provider], "", "resting"))
        wanted.sort(key=lambda s: (s.state == "resting", s.id))
        self.hidden_adults = max(0, len(wanted) - MAX_ADULTS)
        wanted = wanted[:MAX_ADULTS]
        self.residents = wanted

        for session in wanted:
            kind = kinds.get(session.provider, "cat")
            cat = self.by_id(session.id)
            if cat:
                before = cat.state
                cat.name, cat.detail, cat.kind, cat.state = session.name, session.project, kind, session.state
                if cat.leaving:
                    cat.leaving = False
                    cat.script = cat.entrance
                if cat.arriving:
                    self._update_kittens(session, kind, arriving)
                    continue
                if before == "resting" and session.state != "resting":
                    self._wake(cat)
                if before != "resting" and session.state == "resting":
                    cat.script = self.way_down(cat.place) + [("act", "yawn", 2.2, None)]
            else:
                self._add(session, kind, arriving)
            self._update_kittens(session, kind, arriving)
        ids = {s.id for s in wanted}
        for cat in self.cats:
            if not cat.is_kitten and cat.id not in ids and not cat.leaving:
                cat.leaving = True
                cat.script = (cat.entrance if cat.arriving else self.way_down(cat.place)) + [("go", (-26.0, 166.0), 30.0), ("vanish",)]
        for cat in self.cats:
            if cat.mother is not None and cat.mother not in ids:
                self._send_home(cat)
        # Who left first is gone already.
        late = [c for c in self.cats if c.leaving]
        gone = {id(c) for c in late[:max(0, len(late) - MAX_LEAVING)]}
        if gone:
            self.cats = [c for c in self.cats if id(c) not in gone]

    def _add(self, session, kind, arriving, delay=0.0):
        used = {c.coat for c in self.cats if not c.is_kitten and c.provider == session.provider}
        first = fnv(session.id) % len(COATS)
        order = [COATS[(first + k) % len(COATS)] for k in range(len(COATS))]
        coat = next((c for c in order if c not in used), order[0])
        cat = Cat(session.id, session.provider, session.name, session.project, session.state, kind, coat, 1.24, 1.0)
        cat.u, cat.blink = self.random(0, 1), self.random(0.5, 4)
        if arriving:
            self._enter(cat, "stroll" if session.children else self._next_entrance(), delay)
        elif session.state == "resting":
            bed = self._free_bed(cat)
            cat.bed = cat.place = bed
            spot = SPOTS[bed]
            at, layer = spot.stops[-1] if spot.stops else (spot.stand, None)
            cat.x, cat.y = at
            cat.layer, cat.right, cat.face = layer, spot.right, 1.0 if spot.right else -1.0
            cat.script = [("act", "sleep", self.random(12, 60), None)]
        else:
            cat.x, cat.y = self.random(70, 250), self.random(156, 178)
            cat.right = self.random(0, 1) < 0.5
            cat.face = 1.0 if cat.right else -1.0
        self.cats.append(cat)
        if not arriving and session.state != "resting":
            cat.x, cat.y = self._free_spot(cat, (cat.x, cat.y), 999.0)

    def _next_entrance(self):
        if not self.deck:
            self.deck = list(ENTRANCES)
            self.rng.shuffle(self.deck)
        taken = self._is_taken("box", "")
        # Nobody jumps out of a box somebody sleeps in.
        for i, e in enumerate(self.deck):
            if not (taken and e == "box"):
                return self.deck.pop(i)
        self.deck = []
        return "stroll"

    def _enter(self, cat, entrance, delay):
        left = self.random(0, 1) < 0.6
        out = -30.0 if left else W + 30
        target = (self.random(70, 190) if left else self.random(130, 250), self.random(160, 178))
        # Waiting out of sight.
        cat.x, cat.y, cat.right, cat.face = out, target[1], left, 1.0 if left else -1.0
        wait = [("act", "sit", delay, None)] if delay > 0 else []
        if entrance == "stroll":
            cat.script = wait + [("go", target, 34.0), ("act", "sit", 1.2, None)]
        elif entrance == "dash":
            cat.script = wait + [("go", target, DASH), ("act", "crouch", 0.35, None), ("spin", 0.8), ("act", "shake", 0.5, None)]
        elif entrance == "leap":
            x = self.random(48, 90) if left else self.random(230, 270)
            cat.script = wait + [("hop", ((x, target[1]), None), 52.0), ("act", "crouch", 0.3, None), ("act", "stretch", 1.4, None)]
        elif entrance == "box":
            # The face first, then all of it.
            cat.x, cat.y, cat.layer, cat.place, cat.rise, cat.right, cat.face = 283.0, 181.0, 186.0, "box", 0.0, False, -1.0
            cat.script = [("act", "sit", delay + 1.5, False), ("arrive", None),
                          ("hop", ((self.random(200, 232), 178.0), None), 22.0), ("act", "shake", 0.6, None)]
        else:
            if entrance in ("balloon", "gift"):
                cat.x = target[0]
            if entrance == "gift" or delay > 0:
                cat.scale = 0.01
            off = (target[0] + (24 if left else -24) * cat.size / 1.24, min(182.0, target[1] + 4))
            then = {"vacuum": "stretch", "basket": "shake", "balloon": "sit", "gift": "shake"}[entrance]
            cat.script = wait + [("ride", entrance, target), ("hop", (off, None), 0.5 if entrance == "balloon" else 12.0),
                                 ("act", then, 1.0, None)]

    def _free_bed(self, cat):
        free = [b for b in BEDS if not self._is_taken(b, cat.id)]
        return free[min(len(free) - 1, self.dice(2.99))] if free else "corner"

    def _update_kittens(self, session, kind, arriving):
        # A big swarm would be a carpet of kittens; the menu bar has the number.
        others = sum(c.is_kitten and c.mother != session.id for c in self.cats)
        children = session.children[:max(0, min(MAX_KITTENS, MAX_LITTER - others))]
        ids = {session.id + "/" + c.id for c in children}
        for c in self.cats:
            if c.mother == session.id and c.id not in ids:
                self._send_home(c)
        mother = self.by_id(session.id)
        if not mother:
            return
        for child in children:
            id = session.id + "/" + child.id
            cat = self.by_id(id)
            if cat:
                cat.detail, cat.kind = child.title, kind
                # Missed by one look at the files, and here again.
                if cat.leaving:
                    cat.leaving = cat.free = False
                    cat.script, cat.elapsed = [], 0.0
                    if cat.layer == 150.5:
                        cat.layer, cat.y = None, 156.0
                continue
            h = fnv(child.id)
            coat = COATS[h // 3 % len(COATS)] if h % 3 == 0 else mother.coat
            k = Cat(id, session.provider, session.name, child.title, "working", kind, coat, 0.72, 1.2, mother=session.id)
            k.blink = self.random(0.5, 4)
            if arriving and not mother.arriving and self.dice(2.99) == 0:
                # Down on a balloon of its own.
                k.free, k.x = True, clamp(mother.x + self.random(-50, 50), 30.0, 290.0)
                k.y = 172.0
                k.script = [("ride", "balloon", (k.x, clamp(mother.y + self.random(-4, 8), 156.0, 182.0)))]
            elif arriving and not mother.arriving:
                # Out of the basket house, star first.
                k.x, k.y, k.layer, k.scale, k.emote, k.free = 171.0, 151.0, 150.5, 0.05, ("star", 0.0), True
                k.script = [("hop", ((171.0, 160.0), None), 9.0), ("act", "shake", 0.45, None)]
            else:
                # Behind a mother who is still outside.
                line = (sum(c.mother == session.id for c in self.cats) + 1) * 16.0
                k.x = mother.x + (-line if mother.right else line) if mother.arriving else clamp(mother.x + self.random(-34, 34), 20.0, 300.0)
                k.y = min(182.0, mother.y + self.random(0, 5))
            self.cats.append(k)
        for order, c in enumerate(c for c in self.cats if c.mother == session.id and not c.leaving):
            c.order = order
        # A mother high up would lose her kittens.
        if children and mother.place and SPOTS[mother.place].stops and mother.state != "resting":
            mother.script = self.way_down(mother.place)

    def _send_home(self, cat):
        if cat.leaving:
            return
        cat.leaving = cat.free = True
        cat.emote = ("heart", 0.0)
        cat.script = ([("dismount",)] if cat.riding else []) + [("go", (171.0, 156.0), 58.0), ("hop", ((171.0, 151.0), 150.5), 6.0), ("vanish",)]

    # Room for everyone

    def _is_taken(self, place, id):
        """Somebody else is on a piece of furniture, sleeps there or is on the way."""
        return any(c.id != id and (c.bed == place or c.place == place or ("arrive", place) in c.script) for c in self.cats)

    @staticmethod
    def _pause(script, first):
        """Seconds a script keeps its cat on the spot, from step `first` on."""
        total = 0.0
        for step in script[first:]:
            name = step[0]
            if name == "act":
                total += step[2]
            elif name == "spin":
                total += step[1]
            elif name in ("meet", "yarn"):
                return total + 9
            elif name != "arrive":
                return total
        return total

    @staticmethod
    def _stop(c):
        """Where on the floor a cat is, or will next be, for more than a
        moment, and how far it still has to go. None if not on the floor."""
        if c.leaving or c.riding:
            return None
        at, layer, way, still = (c.x, c.y), c.layer, 0.0, -c.elapsed
        if c.is_kitten and not c.script:
            if layer is not None:
                return None
            return (at, 0.0) if c.speed == 0 else (c.seat, math.hypot(c.seat[0] - c.x, c.seat[1] - c.y)) if c.seat else None
        for step in c.script:
            name = step[0]
            if name in ("go", "hop", "ride"):
                to, new = step[1] if name == "hop" else (step[2] if name == "ride" else step[1], None)
                way += math.hypot(to[0] - at[0], to[1] - at[1])
                at, layer, still = to, new, 0.0
            elif name == "act":
                still += step[2]
            elif name == "spin":
                still += step[1]
            elif name in ("meet", "yarn"):
                still = 9.0
            elif name != "arrive":  # mount, dismount, vanish
                return None
            if still > 0.8:
                break
        return (at, way) if layer is None else None

    def _free_spot(self, me, target, way, ignoring=None):
        """The point itself if nobody is or will sooner be there, or else the
        nearest one beside them."""
        # The box stands on the floor, whoever is in it.
        others = [(BOX_AT[0], BOX_AT[1], ROOM * (me.size + 1.24) / 2)]
        for c in self.cats:
            if c is me or c is ignoring or c.mother == me.id:
                continue
            need, stop = ROOM * (me.size + c.size) / 2, self._stop(c)
            if stop and stop[1] <= way:
                others.append((stop[0][0], stop[0][1], need))
            # A bed on the floor stays its owner's.
            if c.bed and c.place != c.bed and not SPOTS[c.bed].stops:
                others.append((*SPOTS[c.bed].stand, need))

        def space(x, y): return min(9.0, min(math.hypot(x - a, (y - b) * 2) / need for a, b, need in others))
        best, most = target, space(*target)
        if most >= 1:
            return target
        side = -1.0 if me.x < target[0] else 1.0
        unit = ROOM * me.size * 0.55
        for ring in range(1, 10):
            for dx, dy in ((1, 0), (-1, 0), (0.8, 0.3), (0.8, -0.3), (-0.8, 0.3), (-0.8, -0.3)):
                x, y = target[0] + side * dx * unit * ring, clamp(target[1] + dy * unit * min(ring, 3), 150.0, 184.0)
                if not 20 <= x <= 300:
                    continue
                free = space(x, y)
                if free >= 1:
                    return (x, y)
                if free > most:
                    best, most = (x, y), free
        return best

    def _step_aside(self, c, target):
        """Somebody is where this step would end: end it beside them."""
        # Only passing, or two who mean to meet.
        if self._pause(c.script, 1) <= 0.8 or c.script[1][0] == "meet":
            return target
        free = self._free_spot(c, target, math.hypot(target[0] - c.x, target[1] - c.y))
        if free == target:
            return target
        dx, dy = free[0] - target[0], free[1] - target[1]
        for k, step in enumerate(c.script):
            name = step[0]
            if k == 0 and name in ("go", "ride"):
                c.script[0] = ("go", free, step[2]) if name == "go" else ("ride", step[1], free)
            elif name == "hop" and step[1][1] is None:
                (x, y), _ = step[1]
                c.script[k] = ("hop", (free if k == 0 else (clamp(x + dx, 20.0, 300.0), clamp(y + dy, 150.0, 185.0)), None), step[2])
            elif name == "act" and step[1] in ("eat", "reach"):
                # Not at the bowl or the window after all.
                c.script[k] = ("act", "sit", step[2], None)
            elif name in ("go", "hop", "vanish"):
                break
        return free

    def _make_room(self):
        """Whoever is inside somebody else all the same gets up and moves over."""
        def rank(c):
            if not c.script:
                return 1 if c.is_kitten else 4
            if c.script[0][0] in ("act", "spin"):
                return 3 if c.asleep else 1 if c.is_kitten else 2
            return 4
        here = []
        for c in self.cats:
            stop = None if c.arriving else self._stop(c)
            here.append(stop[0] if stop and stop[1] == 0 else None)
        for i, c in enumerate(self.cats):
            at, mine = here[i], rank(c)
            if at is None or mine == 4:
                continue

            def inside(x, y, size): return math.hypot(at[0] - x, (at[1] - y) * 2) < ROOM * 0.7 * (c.size + size) / 2
            if not (inside(*BOX_AT, 1.24) or any(j != i and here[j] and (mine, i) < (rank(o), j) and inside(*here[j], o.size) for j, o in enumerate(self.cats))):
                continue
            free = self._free_spot(c, at, 0.0)
            if math.hypot(free[0] - at[0], free[1] - at[1]) <= 4:
                continue
            if not c.script:
                c.seat = free
            else:
                c.script.insert(0, ("go", free, 40.0 if c.is_kitten else STROLL))
                c.elapsed = 0.0

    # Scripts

    @staticmethod
    def _jumps(stops):
        return [s for stop in stops for s in (("act", "crouch", 0.55, None), ("hop", stop, 14.0), ("act", "crouch", 0.14, None))]

    def way_to(self, place):
        """Walk to a place and climb up."""
        spot = SPOTS[place]
        return [("go", spot.stand, STROLL)] + self._jumps(spot.stops) + [("arrive", place)]

    def way_down(self, place):
        """Back to the floor by the same jumps."""
        if place is None:
            return []
        spot = SPOTS[place]
        if not spot.stops:
            return [("arrive", None)]
        return [("arrive", None)] + self._jumps(spot.stops[:-1][::-1] + [(spot.stand, None)])

    def _wake(self, cat):
        cat.bed, cat.emote = None, ("exclaim", 0.0)
        cat.script = [("act", "stretch", 1.6, None)] + self.way_down(cat.place)

    def _plan(self, cat):
        if cat.leaving:
            return [("vanish",)]
        if cat.is_kitten:
            return []
        if cat.state == "resting":
            return self._resting_plan(cat)
        if cat.state == "waiting":
            return self.way_down(cat.place) + [("go", (clamp(cat.x, 50.0, 270.0), 178.0), STROLL), ("act", "sit", 6.0, None)]
        return self._working_plan(cat)

    def _resting_plan(self, cat):
        r = self.random
        def act(name, seconds, right=None): return ("act", name, seconds, right)
        nap = act("sleep", r(16, 48))
        if not cat.bed:
            bed = cat.bed = self._free_bed(cat)
            return self.way_down(cat.place) + self.way_to(bed) + [act("knead", 2.4), nap]
        bed = cat.bed
        if cat.place != bed:
            return self.way_down(cat.place) + self.way_to(bed) + [nap]
        if is_nook(bed):
            return [act("sit", r(5, 9)), nap]
        n = self.dice(7.99)
        if n == 0: return [act("stretch", 2.2), act("groom", r(2, 4)), nap]
        if n == 1: return [act("belly", r(4, 9)), nap]
        if n == 2: return [act("yawn", 2.2), act("loaf", 5.0), nap]
        if n == 3: return [act("scratchEar", 1.5), act("shake", 0.5), nap]
        if n == 4: return [act("stretch", 2.0)] + self.way_down(bed) + self._drink() + self.way_to(bed) + [act("knead", 2.0), nap]
        if n == 5: return [act("loaf", 8.0), act("yawn", 2.2), nap]
        return [act("groom", 2.6), nap]

    def _drink(self):
        return [("go", (101.0, 121.0), STROLL), ("act", "eat", self.random(3, 5), True), ("act", "groom", 1.8, None)]

    def _open(self, cat, x0, x1, y0, y1):
        """A free stretch of floor: the roomiest of a few tries."""
        others = [stop[0] for stop in (self._stop(c) for c in self.cats if c is not cat and not c.is_kitten) if stop]
        best, room = (float(x0), float(y0)), -1.0
        for _ in range(6):
            x, y = self.random(x0, x1), self.random(y0, y1)
            nearest = min((math.hypot(o[0] - x, (o[1] - y) * 2) for o in others), default=999.0)
            nearest = min(nearest, 999.0)
            if nearest > room:
                room, best = nearest, (x, y)
        return best

    def _working_plan(self, cat):
        r = self.random
        def act(name, seconds, right=None): return ("act", name, seconds, right)
        kittens = any(c.mother == cat.id and not c.leaving for c in self.cats)
        down = self.way_down(cat.place)
        if kittens:
            # On the floor, with long rests so the kittens can play.
            walk = down + [("go", self._open(cat, *((180, 240) if cat.x < 160 else (66, 140)), 158, 180), STROLL)]
            n = self.dice(6.99)
            if n <= 1: return walk + [act("loaf", r(6, 10))]
            if n == 2: return walk + [act("sit", 1.6), act("groom", r(3, 5))]
            if n == 3: return down + [("go", self._open(cat, 110, 215, 164, 178), STROLL), act("belly", r(5, 8)), act("shake", 0.5)]
            if n == 4: return walk + [act("sploot", r(5, 8)), act("stretch", 2.0)]
            if n == 5: return down + [("go", (46.0, 176.6), STROLL), act("knead", r(4, 7), True)]
            return down + self._drink()
        partner = self._partner(cat)
        play = self._play_together(cat, partner) if partner else None
        if play:
            return play

        def floor(): return down + [("go", self._open(cat, 80, 230, 160, 178), STROLL), act("loaf", r(3, 6))]
        def up(place, then): return floor() if self._is_taken(place, cat.id) else down + self.way_to(place) + then
        n = self.dice(15.99)
        if n == 0: return down + [("go", (46.0, 176.6), TROT), act("knead", r(3, 6), True), act("stretch", 1.8)]
        if n == 1: return down + [("go", (138.0, 151.0), STROLL), act("reach", r(2, 3.6), True), act("sit", 0.8)]
        if n in (2, 3):
            # Up the tower for the pompom.
            return up("shelf", [act("bat", r(3, 5.5), False), act("sit", 1.4, False)])
        if n == 4: return up("sill", [act("sit", r(4, 7)), act("yawn", 2.2)])
        if n in (5, 6):
            # Zoomies, end to end and back.
            lane, first = r(158, 164), 296.0 if cat.x < 160 else 24.0
            return down + [act("crouch", 0.8, first > 160), ("go", (first, lane), DASH), ("go", (320 - first, lane + 3), DASH),
                           ("go", self._open(cat, 80, 230, 160, 178), DASH), act("sploot", r(2.4, 4))]
        # One ball, one player.
        if n in (7, 8) and any(s[0] == "yarn" for c in self.cats for s in c.script): return floor()
        if n in (7, 8): return down + [("yarn", self.rng.randint(2, 4), "near"), act("shake", 0.5)]
        if n == 9:
            m = self.mouse.x
            start = m - 44 if m > 160 else m + 44
            right = m > start
            return down + [("go", (start, 183.0), TROT), act("crouch", 1.1, right),
                           ("hop", ((m - (13 if right else -13), 184.0), None), 11.0), act("bat", 1.8, right)]
        if n == 10: return down + [("go", (294.0, 160.0), STROLL), act("reach", r(2, 3.4), True)]
        if n == 11: return up("box", [act("sit", r(4, 8))])
        if n == 12: return down + [("spin", r(1.6, 2.8)), act("sit", 0.7), act("shake", 0.5)]
        if n == 13: return down + [("go", self._open(cat, 80, 235, 160, 180), STROLL), act("belly", r(2.6, 4.4)), act("groom", 2.0)]
        if n == 14: return down + self._drink()
        return up("sofa", [act("knead", 2.6), act("loaf", 3.6)])

    def _partner(self, cat):
        if self.random(0, 1) >= 0.3:
            return None
        ready = [c for c in self.cats if c is not cat and not c.is_kitten and c.state == "working" and not c.leaving
                 and (c.place is None or not SPOTS[c.place].stops) and not any(k.mother == c.id for k in self.cats)
                 and not any(s[0] == "meet" for s in c.script)]
        # Claude and Codex cats like each other's company best.
        return next((c for c in ready if c.provider != cat.provider), ready[0] if ready else None)

    def _play_together(self, i, j):
        r = self.random
        def act(name, seconds, right=None): return ("act", name, seconds, right)
        middle, y = r(100, 215), r(162, 178)
        left, right = (i, j) if i.x <= j.x else (j, i)
        a, b = (middle - 17, y), (middle + 17, y)
        if self._free_spot(left, a, 999.0, right) != a or self._free_spot(right, b, 999.0, left) != b:
            return None
        away = 26.0 if middle > 160 else 294.0
        if r(0, 1) < 0.5:
            # A play fight, then the roles change.
            a = [act("crouch", 0.8, True), act("bat", 1.3, True), act("belly", 2.2, True), act("tumble", 1.8, True), act("shake", 0.5), act("groom", 1.8)]
            b = [act("bat", 1.2, False), act("crouch", 0.8, False), act("tumble", 2.2, False), act("belly", 2.0, False), act("sit", 1.2, False)]
        else:
            # Tag: one runs, the other follows, then the other way round.
            a = [act("bat", 0.9, True), act("sit", 0.35), ("go", (away + (-34 if away > 160 else 34), y - 3), DASH), ("go", (320 - away, y - 6), DASH), act("crouch", 0.8), act("sploot", 2.4)]
            b = [act("crouch", 0.9, False), ("go", (away, y), DASH), ("go", (320 - away + (30 if away > 160 else -30), y), DASH), act("bat", 1.2), act("sit", 1.6)]
        right.script = self.way_down(right.place) + [("go", (middle + 17, y), TROT), ("meet", left.id)] + b
        left.script = self.way_down(left.place) + [("go", (middle - 17, y), TROT), ("meet", right.id)] + a
        right.elapsed = left.elapsed = 0.0
        return i.script

    def _kitten_play(self, cat, mother):
        r = self.random
        def act(name, seconds, right=None): return ("act", name, seconds, right)
        back = -1.0 if mother.right else 1.0
        def at(dx, dy): return (clamp(mother.x + dx, 14.0, 306.0), clamp(mother.y + dy, 150.0, 185.0))
        # One at a time on her back.
        climbable = mother.act in ("loaf", "sploot", "sleep") and not any(c.mother == mother.id and (c.riding or ("mount",) in c.script) for c in self.cats)
        if climbable and r(0, 1) < 0.35:
            return [("go", at(back * 25, 1), 46.0), act("crouch", 0.7, back < 0), ("mount",), act("knead", 1.6), act("loaf", r(3, 6)), ("dismount",)]
        n = self.dice(9.99)
        if n in (0, 3): return [("go", at(back * 27, 1.5), 42.0), act("crouch", 0.5, back < 0), act("bat", r(1.4, 3), back < 0)]
        if n in (1, 4): return [("go", at(r(-46, 46), r(2, 6)), 38.0), act("belly", r(1.6, 3.4)), act("shake", 0.45)]
        if n in (2, 5): return [("spin", r(1.2, 2.2)), act("sit", 0.6)]
        if n == 6:
            # A lap around the mother.
            return [("go", at(50, -3), 88.0), ("go", at(-50, 5), 88.0), ("go", at(30, 5), 70.0), act("crouch", 0.4), ("hop", (at(14, 5), None), 8.0), act("bat", 0.9)]
        if n == 7:
            s = next((c for c in self.cats if c is not cat and c.mother == mother.id and not c.riding and not c.leaving), None)
            if s:
                side = -1.0 if cat.x < s.x else 1.0
                return [("go", (s.x + side * 24, s.y), 46.0), act("crouch", 0.7, side < 0), ("hop", ((s.x + side * 10, s.y + 0.6), None), 8.0), act("tumble", 1.6, side < 0)]
            return [act("scratchEar", 1.2)]
        if n == 8: return [act("groom", 2.0), act("yawn", 2.0), act("sleep", r(2, 5))]
        return [act("scratchEar", 1.1), act("shake", 0.4), act("sit", 0.8)]

    # Touch

    def cat_at(self, point):
        """The cat under a point, in room coordinates."""
        best, nearest = None, 1.0
        for cat in self.cats:
            if cat.scale <= 0.5:
                continue
            y = cat.y - 11 if cat.nook else cat.y - cat.lift - 9 * cat.size
            d = math.hypot(point[0] - cat.x, point[1] - y) / (cat.size * 14)
            # Kittens win over the mother they sit on.
            score = d - 0.25 if cat.is_kitten else d
            if score < nearest:
                nearest, best = score, cat
        return best

    def label(self, point):
        cat = self.cat_at(point)
        if not cat:
            return None
        up = 24 if cat.nook else 40 if cat.act == "reach" else 27
        return Label(cat.provider, cat.is_kitten, cat.kind, cat.name, cat.detail, cat.state,
                     sum(c.mother == cat.id and not c.leaving for c in self.cats), (cat.x, cat.y - cat.lift - up * cat.size))

    def tap(self, point):
        """A click: a cat gets petted, the floor gets a laser dot to chase."""
        cat = self.cat_at(point)
        if cat:
            cat.emote = ("heart", 0.0)
            if cat.arriving or cat.asleep or is_nook(cat.place) or cat.riding or cat.leaving:
                return
            cat.free, cat.elapsed = cat.is_kitten, 0.0
            if cat.place is None or not SPOTS[cat.place].stops:
                cat.script = [("act", self.rng.choice(("belly", "knead", "sploot")), 2.2, None)]
            else:
                cat.script = [("act", "sit", 1.6, None)] + cat.script
            return
        if on_lamp(point):
            self.lamp_pulled = not self.lamp_pulled
            return
        if point[1] <= 112:
            return
        tx, ty = clamp(point[0], 20.0, 300.0), clamp(point[1], 156.0, 184.0)
        self.laser = ((tx, ty), 6.0)
        awake = sorted((c for c in self.cats if not c.leaving and not c.arriving and c.layer is None and not c.asleep and not c.riding
                        and (c.is_kitten or c.state != "resting")), key=lambda c: abs(c.x - tx))
        for n, c in enumerate(awake[:8]):
            side, gap = -1.0 if c.x < tx else 1.0, 10.0 if c.is_kitten else 16.0
            near = (tx + side * (gap + 14 + (n // 2) * 11), min(185.0, ty + (n % 3) * 2.4 - 1))
            c.free, c.elapsed, c.speed = True, 0.0, 0.0
            c.script = [("act", "crouch", 0.25 + n * 0.1, side < 0), ("go", near, 96.0 if c.is_kitten else 120.0), ("act", "crouch", 0.6, side < 0),
                        ("hop", ((near[0] - side * 13, near[1]), None), 8.0), ("act", "bat", self.random(1.4, 2.4), side < 0), ("act", "sit", 0.7, None)]

    # Time

    def advance(self, seconds):
        dt = min(0.1, max(0.0, seconds))
        if dt <= 0:
            return
        self.time += dt
        if self.laser:
            self.laser = (self.laser[0], self.laser[1] - dt) if self.laser[1] > dt else None
        self._move_toys(dt)
        self._move_props(dt)
        self._match_pairs()
        for c in self.cats:
            self._bring_down(c)
        if int(self.time * 4) != int((self.time - dt) * 4):
            self._make_room()
        # Mothers first, so kittens follow where she is now.
        for c in self.cats:
            if not c.is_kitten:
                self._step(c, dt)
        for c in self.cats:
            if c.is_kitten:
                self._kitten_step(c, dt)
        for i, c in enumerate(self.cats):
            self._finish(i, c, dt)
        if any(c.scale <= 0 for c in self.cats):
            self.cats = [c for c in self.cats if c.scale > 0]

    def _move_toys(self, dt):
        y, m, p = self.yarn, self.mouse, self.pom
        y.x += y.v * dt
        y.angle += y.v * dt / 4.6
        # Wool rolls out and stops; it does not creep on.
        y.v *= math.exp(-dt * 1.7)
        y.v = 0.0 if abs(y.v) < dt * 22 else y.v - (dt if y.v > 0 else -dt) * 22
        if not YARN_ROOM[0] <= y.x <= YARN_ROOM[1]:
            y.x = clamp(y.x, *YARN_ROOM)
            y.v *= -0.6
        if abs(y.v) > 8:
            y.end += clamp((-1 if y.v > 0 else 1) - y.end, -dt * 7, dt * 7)
        if y.lift > 0 and not any(c.act == "hug" for c in self.cats):
            y.lift = max(0.0, y.lift - dt * 70)
        # A runner sends it rolling.
        for c in self.cats:
            if c.speed > 60 and c.layer is None and y.lift == 0 and abs(c.y - 178) < 14 and abs(c.x - y.x) < 9 and abs(y.v) < 40:
                y.v = 90.0 if c.right else -90.0
        m.x += m.v * dt
        m.v *= math.exp(-dt * 3)
        m.x = clamp(m.x, 20.0, 300.0)
        # Knocked into the air it comes down once and hops a little.
        m.rise -= dt * 150
        m.lift += m.rise * dt
        if m.lift <= 0:
            m.lift, m.rise = 0.0, -m.rise * 0.4 if m.rise < -16 else 0.0
        p.v += (-p.x * 46 - p.v * 1.6) * dt
        p.x += p.v * dt
        for c in self.cats:
            if c.act != "bat" or math.sin(c.u * 2 * math.pi) <= 0.96:
                continue
            way = 1.0 if c.right else -1.0
            if c.layer == 89:
                p.v = way * 52
            if c.layer is None and abs(c.x + way * 13 - m.x) < 10 and c.y > 176 and m.lift == 0:
                m.v, m.rise = way * 90, 34.0

    def _match_pairs(self):
        """Two cats waiting for each other start together."""
        for a in self.cats:
            if a.script and a.script[0][0] == "meet":
                b = self.by_id(a.script[0][1])
                if b and b.script and b.script[0] == ("meet", a.id):
                    for c in (a, b):
                        c.script.pop(0)
                        c.elapsed = 0.0

    @staticmethod
    def _set(c, act):
        if c.act == act:
            return
        c.blend_from, c.blend_act, c.blend = c.pose, c.act, 0.0
        c.act = act
        if act not in ("walk", "run"):
            c.u = 0.0

    @staticmethod
    def _next(c):
        if c.script:
            c.script.pop(0)
        c.elapsed = 0.0

    def _travel(self, c, target, top, dt):
        """Walks or runs one tick; true on arrival."""
        dx, dy = target[0] - c.x, target[1] - c.y
        distance = math.hypot(dx, dy)
        if distance < 0.8:
            c.speed = 0.0
            return True
        push = top * 2.6
        # Side by side on the same way: the one behind lets the other go
        # ahead. Slower, but in the same gait.
        gallop, limit = 52 if c.is_kitten else 64, top
        if self._is_behind(c, dx, dy):
            limit = max(min(top, max(gallop * 1.25, top * 0.6)) if top > gallop else top * 0.45, c.speed - push * dt)
        c.speed = min(limit, c.speed + push * dt, math.sqrt(2 * push * distance) + 3)
        move = min(distance, c.speed * dt)
        c.x += dx / distance * move
        c.y += dy / distance * move
        if abs(dx) > 1.5:
            c.right = dx > 0
        runs = c.speed > (gallop * 0.85 if c.act == "run" else gallop)
        self._set(c, "run" if runs else "walk")
        c.u += move / ((catpose.RUN_STRIDE if runs else catpose.WALK_STRIDE) * c.size)
        return distance <= move + 0.01

    def _is_behind(self, c, dx, dy):
        first = True  # nobody listed before this cat yet
        for o in self.cats:
            if o is c:
                first = False
                continue
            if o.speed <= 2 or o.layer is not None or o.mother == c.id or o.id == c.mother or o.right != (dx > 0):
                continue
            ahead = (o.x - c.x) * dx + (o.y - c.y) * dy
            if (ahead > 0 or (ahead == 0 and first)) and math.hypot(o.x - c.x, (o.y - c.y) * 2) < ROOM * 0.8 * (c.size + o.size) / 2:
                return True
        return False

    def _step(self, c, dt):
        if not c.script:
            c.script = self._plan(c)
            c.elapsed, c.free = 0.0, False
        if not c.script:
            return
        step = c.script[0]
        c.elapsed += dt
        t, name = c.elapsed, step[0]
        if name == "go":
            c.layer, target = None, step[1]
            if t <= dt or math.hypot(target[0] - c.x, target[1] - c.y) < 40:
                target = self._step_aside(c, target)
            if self._travel(c, target, step[2], dt):
                self._next(c)
        elif name == "hop":
            (b, layer), height = step[1], step[2]
            if t <= dt:
                if layer is None:
                    b = self._step_aside(c, b)
                elif self._skip_stop(c, step[1]):
                    return
                c.origin, c.origin_layer, c.speed = (c.x, c.y), c.layer, 0.0
            a = c.origin
            dx, dy = b[0] - a[0], b[1] - a[1]
            k = min(1.0, t / (0.3 + math.hypot(dx, dy) / 420))
            c.x, c.y, c.lift = a[0] + dx * k, a[1] + dy * k, 4 * height * k * (1 - k)
            c.layer = c.origin_layer if k < 0.5 else layer
            if abs(dx) > 2:
                c.right = dx > 0
            self._set(c, "leap")
            c.u = 0.88 + k * 0.6
            c.rotation = math.atan2(dy - 4 * height * (1 - 2 * k), abs(dx) + 26) * 0.85
            if k >= 1:
                c.lift = c.rotation = 0.0
                c.layer = layer
                self._next(c)
        elif name == "act":
            c.speed = 0.0
            self._set(c, step[1])
            if step[3] is not None:
                c.right = step[3]
            c.u += dt / catpose.PERIOD[step[1]]
            if t >= step[2]:
                self._next(c)
        elif name == "arrive":
            c.place = step[1]
            if step[1]:
                c.right, c.rise = SPOTS[step[1]].right, 0.0
            self._next(c)
        elif name == "spin":
            # After its own tail: the body turns, the feet keep walking.
            self._set(c, "walk")
            c.u += dt * 3
            if t - c.spun > 0.24:
                c.right, c.spun = not c.right, t
            if t >= step[1]:
                c.spun = 0.0
                self._next(c)
        elif name == "meet":
            c.speed = 0.0
            self._set(c, "sit")
            c.u += dt / catpose.PERIOD["sit"]
            if t > 7:
                c.script = []
        elif name == "yarn":
            self._play(c, step[1], step[2], dt)
        elif name == "ride":
            target = step[2]
            if t <= dt:
                target = self._step_aside(c, target)
                # These two come from above.
                if step[1] in ("balloon", "gift"):
                    c.x += target[0] - step[2][0]
            self._ride(c, step[1], target, dt)
        elif name == "vanish":
            c.scale -= dt * 4
            if c.x < -20:
                c.scale = 0.0
        else:  # mount, dismount
            self._next(c)

    def _skip_stop(self, c, stop):
        """Somebody sleeps halfway up the tower: over them in one jump."""
        (x, _), layer = stop
        if not any(o is not c and o.layer == layer and abs(o.x - x) < 14 and not o.airborne and self._pause(o.script, 0) - o.elapsed > 0.8 for o in self.cats):
            return False
        for k in range(1, len(c.script)):
            if c.script[k][0] == "hop":
                del c.script[:k]
                c.elapsed = 0.0
                return True
            if c.script[k][:2] != ("act", "crouch"):
                return False
        return False

    def _bring_down(self, c):
        """Called away in the middle of a climb, a cat would stand on the
        wall: down to the floor first, then whatever is next."""
        if c.layer is not None or c.y >= FLOOR_TOP or c.airborne or c.riding or c.arriving:
            return
        c.script.insert(0, ("hop", ((clamp(c.x, 20.0, 300.0), 150.0), None), 10.0))
        c.elapsed, c.free = 0.0, c.is_kitten

    # The ball

    def _play(self, c, rounds, now, dt):
        """Creep up, wiggle, pounce, hit it, run after it; in the end hug it
        and kick. Every part lasts a while, so slow rolling cannot make it dither."""
        y = self.yarn
        way, gap, t, size = 1.0 if y.x >= c.x else -1.0, abs(y.x - c.x), c.elapsed, c.size / 1.24

        def change(n, play):
            c.script[0], c.elapsed = ("yarn", n, play), 0.0
        # Paws and ball on the same line of the floor.
        floor, arm = 184.0, 20 * size
        if now == "near":
            rolling = abs(y.v) > 45
            if not rolling and gap < arm + 24 and abs(c.y - floor) < 1.5:
                c.speed, here = 0.0, (c.x, c.y)
                # It came to rest at somebody's feet: enough played.
                return change(rounds, "wiggle") if self._free_spot(c, here, 0.0) == here else self._next(c)
            # Close enough already: only onto the same line of the floor.
            x = c.x if not rolling and gap < arm + 24 else clamp(y.x - way * (arm + 16), 20.0, 300.0)
            self._travel(c, (x, floor), 92.0 if rolling or gap > 80 else 40.0, dt)
        elif now == "wiggle":
            c.speed, c.right = 0.0, way > 0
            self._set(c, "crouch")
            c.u += dt / catpose.PERIOD["crouch"]
            if gap > arm + 44:
                change(rounds, "near")
            elif t > 0.55 and abs(y.v) < 12:
                change(rounds, "pounce")
        elif now == "pounce":
            if t <= dt:
                c.origin, y.v = (c.x, c.y), 0.0
            k, end = min(1.0, t / 0.26), y.x - (1 if c.right else -1) * arm
            c.x, c.lift = c.origin[0] + (end - c.origin[0]) * k, 26 * k * (1 - k)
            self._set(c, "leap")
            c.u = 0.9 + k * 0.55
            if k >= 1:
                c.lift = 0.0
                change(rounds, "swat" if rounds > 1 else "hug")
        elif now == "swat":
            self._set(c, "swat")
            if t <= dt:
                c.hits, c.u = 0, 0.62
            c.u += dt / catpose.PERIOD["swat"]
            # The paw is down at 0.25.
            if c.hits == 0 and c.u >= 1.24:
                c.hits = 1
                forward = 1.0 if c.right else -1.0
                room = YARN_ROOM[1] - y.x if forward > 0 else y.x - YARN_ROOM[0]
                # At the wall it is hooked and sent back past the cat.
                y.v = (-forward if room < 46 else forward) * self.random(105, 160)
            if c.u >= 1.62:
                change(rounds - 1, "near")
        else:  # hug
            turn, side = c.u * 2 * math.pi, 1.0 if c.right else -1.0
            if t <= dt:
                c.origin = (c.x, c.y)
            # Rolls over onto its back, right where the ball is.
            k = min(1.0, t / 0.24)
            c.x = c.origin[0] + side * arm * k
            self._set(c, "hug")
            c.u += dt / catpose.PERIOD["hug"]
            u = c.u - math.floor(c.u)
            burst = math.sin(u / 0.62 * math.pi) if u < 0.62 else 0.0
            y.v = 0.0
            y.lift += (10.6 * size * k - y.lift) * min(1.0, dt * 14)
            if k >= 1:
                y.x += (c.x - side * 0.8 * size + math.sin(turn * 5) * burst * 0.7 - y.x) * min(1.0, dt * 14)
            y.angle += math.sin(turn * 5) * burst * dt * 9
            if t > 4.4:
                y.v = side * 46
                self._next(c)

    # Entrances

    def _ride(self, c, ride, target, dt):
        """The cat and what it came with move together until it gets off."""
        t, size, way = c.elapsed, c.size / 1.24, 1.0 if c.x < target[0] else -1.0
        if t <= dt:
            c.origin, c.layer, c.speed, c.y = (c.x, target[1]), None, 0.0, target[1]
            c.scale = 0.01 if ride == "gift" else 1.0
            if ride in ("vacuum", "basket"):
                c.right, c.face = way > 0, way
            self.props = [p for p in self.props if p.owner != c.id]
            self.props.append(Prop(ride, c.id, c.provider, size, c.x, target[1], way))
        p = next((p for p in self.props if p.owner == c.id and p.alone is None), None)
        if not p:
            c.lift = c.rotation = 0.0
            c.scale = 1.0
            return self._next(c)
        done = False
        if ride == "vacuum":
            # At its own unhurried pace.
            c.x += p.way * min(dt * 46, abs(target[0] - c.x))
            c.lift = 6 * size
            self._set(c, "sit")
            c.u += dt / catpose.PERIOD["sit"]
            done = abs(target[0] - c.x) < 0.5
        elif ride == "basket":
            k = min(1.0, t / 1.7)
            c.x, c.lift = c.origin[0] + (target[0] - c.origin[0]) * (1 - (1 - k) ** 3), 3 * size
            c.rotation, p.tilt = -0.1 * p.way * (1 - k) * (1 if p.way > 0 else -1), 0.0
            self._set(c, "sit")
            c.u += dt / catpose.PERIOD["sit"]
            done = t > 2
        elif ride == "balloon":
            k = min(1.0, t / 3.4)
            left = 1 - k
            c.lift, c.x = 178 * left * (0.35 + 0.65 * left), target[0] + math.sin(t * 1.9) * 10 * left
            c.rotation = math.sin(t * 1.9 + 0.8) * 0.12 * min(1.0, left * 3)
            self._set(c, "reach")
            c.u += dt / catpose.PERIOD["reach"]
            p.tilt = math.sin(t * 1.9) * 0.14
            done = k >= 1
        else:
            # Falls, bounces, rattles, and then the lid flies off.
            fall, bounce = min(1.0, t / 0.42), (t - 0.42) / 0.3
            p.lift = 190 * (1 - fall * fall) if fall < 1 else math.sin(bounce * math.pi) * 9 if bounce < 1 else 0.0
            p.tilt = math.sin(t * 38) * 0.1 if 1 < t < 1.7 else 0.0
            if t >= 1.8:
                c.scale, c.emote, done = 1.0, ("star", 0.0), True
        if ride != "gift":
            p.x, p.y, p.lift = c.x, c.y, c.lift if ride == "balloon" else 0.0
        if done:
            p.alone, p.tilt = 0.0, 0.0
            c.lift = c.rotation = 0.0
            self._next(c)

    def _move_props(self, dt):
        """Left alone, they go: driving on, sliding back, floating off, fading."""
        if not self.props:
            return
        for p in self.props:
            p.age += dt
            alone = p.alone
            if alone is None:
                continue
            p.alone = alone + dt
            if p.ride == "vacuum":
                p.x += p.way * dt * 46
            elif p.ride == "basket" and alone > 0.5:
                p.x -= p.way * dt * min(170.0, (alone - 0.5) * 240)
            elif p.ride == "balloon":
                p.lift += dt * min(60.0, alone * 60)
                p.x += math.sin(alone * 2) * dt * 8
                p.tilt = math.sin(alone * 2) * 0.12
        # Whoever left in between takes it along.
        here = {c.id for c in self.cats}
        self.props = [p for p in self.props if not ((p.alone or 0) > (2.4 if p.ride == "gift" else 9) or (p.alone is None and p.owner not in here)
                                                    or p.x < -60 or p.x > W + 60 or p.lift > 260)]

    def _kitten_step(self, c, dt):
        mother = self.by_id(c.mother)
        if not mother:
            if not c.leaving:
                self._send_home(c)
            return self._step(c, dt)
        if not c.leaving and c.scale < 1:
            c.scale = min(1.0, c.scale + dt * 3)
        moving = mother.speed > 2 or mother.layer is not None
        seat, c.seat = c.seat, None
        c.still = 0.0 if moving else c.still + dt

        # On her back, or on the way up or down.
        if c.script and c.script[0][0] in ("mount", "dismount"):
            up = c.script[0][0] == "mount"
            if c.elapsed == 0:
                c.origin, c.origin_lift = (c.x, c.y), c.lift
            c.elapsed += dt
            k, side = min(1.0, c.elapsed / 0.4), -1.0 if mother.right else 1.0
            end = (mother.x + side * 2, mother.y) if up else (mother.x + side * 27, max(150.0, mother.y + 2))
            height = 15.4 if up else 0.0
            c.x, c.y = c.origin[0] + (end[0] - c.origin[0]) * k, c.origin[1] + (end[1] - c.origin[1]) * k
            c.lift = c.origin_lift + (height - c.origin_lift) * k + math.sin(k * math.pi) * 6
            c.layer = mother.depth + 0.4 if up or k < 0.6 else None
            c.right = end[0] > c.origin[0] if up else side > 0
            self._set(c, "leap")
            c.u = 0.9 + k * 0.5
            if k >= 1:
                c.riding = up
                if not up:
                    c.lift = 0.0
                self._next(c)
            return
        if c.riding:
            c.x, c.y, c.layer = mother.x + (-2 if mother.right else 2), mother.y, mother.depth + 0.4
            # She gets up: hold on for a moment, then off.
            if mother.act not in ("loaf", "sploot", "sleep", "sit", "groom") or not c.script:
                c.script, c.elapsed = [("dismount",)], 0.0
                return
            self._step(c, dt)
            c.layer = mother.depth + 0.4
            return
        if c.free or c.leaving:
            if c.script:
                return self._step(c, dt)
            c.free = False
        if not moving and c.still > 0.8 + c.order * 0.35:
            if not c.script:
                c.script, c.elapsed = self._kitten_play(c, mother), 0.0
            return self._step(c, dt)
        # Single file behind her, like ducklings.
        c.script, c.elapsed = [], 0.0
        target = self._behind(mother, (c.order + 1) * 17.0 + 6)
        if mother.speed <= 2:
            # Chosen once and kept: no shuffling about.
            target = c.seat = seat or self._free_spot(c, target, math.hypot(target[0] - c.x, target[1] - c.y))
        gap = math.hypot(target[0] - c.x, target[1] - c.y)
        if gap > (2 if c.speed > 0 else 8):
            self._travel(c, target, clamp(gap * 2.6, 16.0, 92.0), dt)
        else:
            c.speed = 0.0
            self._set(c, "sit")
            c.u += dt / catpose.PERIOD["sit"]

    @staticmethod
    def _behind(mother, distance):
        """The point a given way back along her path."""
        left, last = distance, (mother.x, mother.y)
        for point in reversed(mother.trail):
            dx, dy = point[0] - last[0], point[1] - last[1]
            length = math.hypot(dx, dy)
            if length >= left and length > 0:
                return (last[0] + dx * left / length, last[1] + dy * left / length + 1.5)
            left -= length
            last = point
        return (clamp(last[0] + (-left if mother.right else left), 14.0, 306.0), last[1] + 1.5)

    def _finish(self, i, c, dt):
        # Back before it was gone, or never quite unpacked.
        if c.scale < 1 and not c.leaving and not c.arriving:
            c.scale = min(1.0, c.scale + dt * 4)
        # Something else came up during a jump: land all the same.
        if (c.lift != 0 or c.rotation != 0) and not c.riding and not c.airborne:
            c.lift = max(0.0, c.lift - dt * 160)
            c.rotation = 0.0 if abs(c.rotation) < dt * 6 else c.rotation - (dt if c.rotation > 0 else -dt) * 6
        if not c.is_kitten and c.layer is None:
            here = (c.x, c.y)
            if not c.trail or math.hypot(here[0] - c.trail[-1][0], here[1] - c.trail[-1][1]) > 3:
                c.trail.append(here)
            if len(c.trail) > 60:
                del c.trail[:20]
        # Too small to see on a kitten, and they change their minds all the time.
        c.blend = 1.0 if c.is_kitten else min(1.0, c.blend + dt / 0.2)
        goal = catpose.at(c.act, c.u)
        if c.blend_from is not None and c.blend < 1:
            c.pose = catpose.mix(c.blend_from, goal, c.blend * c.blend * (3 - 2 * c.blend))
        else:
            c.pose, c.blend_from, c.blend_act = goal, None, None
        c.face += clamp((1 if c.right else -1) - c.face, -dt * 9, dt * 9)
        c.blink -= dt
        if c.blink < -0.13:
            c.blink = self.random(1.6, 5.5)
        c.rise += clamp((0.5 if c.asleep else 0.8 + 0.2 * math.sin(self.time * 0.9 + i)) - c.rise, -dt * 1.6, dt * 1.6)
        c.gaze = math.sin(self.time * 0.7 + i * 2.1) * (1 if c.act == "sit" else 0.2)
        if c.emote:
            c.emote = (c.emote[0], c.emote[1] + dt) if c.emote[1] + dt < 1.4 else None

    @property
    def quiet(self):
        """Everybody sleeps and nothing rolls: half the frames will do."""
        return (not self.laser and not self.props and self.yarn.lift == 0 and abs(self.yarn.v) < 0.5 and abs(self.pom.v) < 0.5 and self.mouse.lift == 0
                and all(c.asleep and c.blend >= 1 and not c.emote and not c.nook for c in self.cats))
