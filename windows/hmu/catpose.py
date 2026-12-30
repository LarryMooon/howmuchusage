"""Port of Sources/UsageCore/CatPose.swift: what a cat in the house can do.

Every act is a loop over u (0...1). A pose is a plain list of numbers, so any
two can be blended.
"""
from math import cos, floor, pi, sin, sqrt

from . import runners
from .runners import GROUND, Skeleton

ACTS = ("sit", "loaf", "sleep", "walk", "run", "leap", "stretch", "crouch", "bat", "groom", "knead", "belly", "sploot",
        "reach", "eat", "yawn", "scratchEar", "shake", "tumble", "swat", "hug")

# One loop moves the cat this far, per unit of size, so feet never slide.
WALK_STRIDE = 6.6 / 0.62
RUN_STRIDE = 34.0

PERIOD = {"sit": 3.6, "loaf": 3.6, "sleep": 3.6, "stretch": 2.6, "crouch": 0.48, "bat": 0.62, "groom": 0.78, "knead": 0.8,
          "belly": 1.2, "sploot": 3.2, "reach": 0.5, "eat": 0.55, "yawn": 2.2, "scratchEar": 0.17, "shake": 0.22,
          "tumble": 0.7, "swat": 0.56, "hug": 1.5, "walk": 1.0, "run": 1.0, "leap": 1.0}


def _pose(s, mouth=0.0):
    # Tucked legs stay inside the body, so they can slide out of it.
    front = [f or (s.chest[0] + 1, min(20, s.chest[1] + 3)) for f in s.front]
    hind = [f or (s.hip[0], min(20, s.hip[1] + 3)) for f in s.hind]
    return [*s.hip, s.hipR, *s.chest, s.chestR, s.arch, *s.head, s.tilt, *s.tailRoot, *s.tailBend, *s.tailTip, s.ears,
            4.7 if s.bun else 3.35, *front[0], *front[1], *hind[0], *hind[1], mouth]


class Pose:
    """Names for the numbers."""
    __slots__ = ("hip", "hipR", "chest", "chestR", "arch", "head", "tilt", "tail", "ears", "middle", "front", "hind", "mouth")

    def __init__(self, v):
        self.hip, self.hipR, self.chest, self.chestR, self.arch = (v[0], v[1]), v[2], (v[3], v[4]), v[5], v[6]
        self.head, self.tilt = (v[7], v[8]), v[9]
        self.tail = ((v[10], v[11]), (v[12], v[13]), (v[14], v[15]))
        self.ears, self.middle = v[16], v[17]
        self.front, self.hind = ((v[18], v[19]), (v[20], v[21])), ((v[22], v[23]), (v[24], v[25]))
        self.mouth = v[26]


def mix(a, b, t): return [x + (y - x) * t for x, y in zip(a, b)]


_kept = {move: [_pose(runners.skeleton(move, i)) for i in range(runners.STEPS[move])]
         for move in ("sit", "loaf", "sleep", "run", "stretch")}


def _through(move, u):
    """A smooth closed curve through the drawn poses."""
    keys = _kept[move]
    n = len(keys)
    x = (u - floor(u)) * n
    i = min(n - 1, int(x))
    t = x - i
    a, b, c, d = keys[(i + n - 1) % n], keys[i], keys[(i + 1) % n], keys[(i + 2) % n]
    t2 = t * t
    t3 = t2 * t
    w1, w2, w3, w4 = 2 * t3 - 3 * t2 + 1, (t3 - 2 * t2 + t) / 2, 3 * t2 - 2 * t3, (t3 - t2) / 2
    return [w1 * q + w2 * (r - p) + w3 * r + w4 * (e - q) for p, q, r, e in zip(a, b, c, d)]


def at(act, u):
    if act in _kept:
        return _through(act, u)
    if act == "leap":
        return _through("run", u)
    turn = 2 * pi
    w, k = sin(u * turn), (1 - cos(u * turn)) / 2
    s, mouth, g = Skeleton(), 0.0, GROUND
    if act in ("bat", "groom", "yawn", "scratchEar", "shake"):
        s = runners.skeleton("sit", 0)
    if act == "walk":
        bob = cos(u * 2 * turn)
        s.hip, s.chest, s.arch = (13.8, 12 + bob * 0.35 + w * 0.18), (22.4, 12 - bob * 0.35 - w * 0.18), 0.5 + bob * 0.12
        s.head, s.tilt = (28.6 + w * 0.12, 8.6 - bob * 0.16), bob * 0.02

        def foot(center, phase, lift):
            q, stance, reach = (u + phase) - floor(u + phase), 0.62, 3.3
            if q < stance:
                return (center + reach - 2 * reach * q / stance, g)
            v = (q - stance) / (1 - stance)
            return (center - reach + 2 * reach * v * v * (3 - 2 * v), g - sin(v * pi) * lift)
        s.hind, s.front = [foot(13.2, 0, 1.9), foot(14, 0.5, 1.9)], [foot(23, 0.75, 2.5), foot(23.8, 0.25, 2.5)]
        s.tailRoot, s.tailBend = (11, 10.8), (6.8, 10.4 + sin(u * turn - 0.6) * 0.5)
        s.tailTip = (6 + sin(u * turn - 1.4) * 1.1, 4.6 + cos(u * turn) * 0.4)
    elif act == "crouch":
        # Hindquarters wiggle before the jump.
        s.hip, s.hipR, s.chest, s.chestR, s.arch = (13.2 + w * 0.75, 12.8 - abs(w) * 0.25), 4.2, (21.2, 15.6), 3.6, 0.1
        s.head, s.tilt, s.ears = (26, 13.2), 0.05, 0.3
        s.front = [(26.4, g), (28.2, g)]
        s.hind = [(12.6 + w * 0.5, g - max(0, w) * 0.8), (15.4 + w * 0.5, g - max(0, -w) * 0.8)]
        s.tailRoot, s.tailBend, s.tailTip = (9.8 + w * 0.75, 12.2), (5.6, 14), (3, 11.2 + sin(u * turn - 1) * 2)
    elif act == "bat":
        hit, back = max(0, w) ** 0.6, max(0, -w)
        s.chest = (s.chest[0], s.chest[1] - 0.5)
        s.head, s.tilt = (22 + hit * 0.5, 7.2 + hit * 0.3), -0.06 + hit * 0.1
        s.front = [(24.6 + hit * 4.6 - back * 0.6, 12.6 - hit * 3.4), (21.2, g)]
        s.tailTip = (5.2 + w * 0.9, 14.4)
    elif act == "groom":
        s.head, s.tilt = (21.2 + k * 0.5, 8.4 + k * 0.9), 0.12 + k * 0.16
        s.front, s.tailTip = [(25.6 - k * 0.7, 12.2 - k * 3.6), (20.6, g)], (5.2 + w * 0.4, 14.8)
    elif act == "knead":
        s.hip, s.hipR, s.chest, s.chestR, s.arch = (13.6, 13.2 - abs(w) * 0.15), 4.3, (21.4, 13.6 + w * 0.3), 3.6, 0.9
        s.head, s.tilt, s.ears = (26.4, 10.6 + w * 0.35), 0.1 + w * 0.03, 0.1
        s.front = [(25.4, g - 0.2 - max(0, w) * 2.6), (27, g - 0.2 - max(0, -w) * 2.6)]
        s.hind = [(12.4, g), (15, g)]
        s.tailRoot, s.tailBend, s.tailTip = (10.2, 12), (5.8, 11), (5.4 + w * 0.8, 5.2)
    elif act == "belly":
        s.hip, s.hipR, s.chest, s.chestR, s.arch, s.bun = (13.6, 15.6), 4.5, (20.6, 15.9), 4.2, -0.6, True
        s.head, s.tilt = (26.6, 15.9), 0.75 + w * 0.05
        s.front = [(21.6 + w * 0.7, 9.2 + cos(u * turn) * 0.5), (24 - w * 0.6, 10)]
        s.hind = [(12.6 - w * 0.5, 9.6), (15.4 + w * 0.5, 10 + cos(u * turn) * 0.4)]
        s.tailRoot, s.tailBend, s.tailTip = (9.6, 17.6), (6, 19.6), (3.4, 17 + w * 1.2)
    elif act == "sploot":
        # Flat on the floor, legs straight out behind.
        s.hip, s.hipR, s.chest, s.chestR, s.arch = (13.4, 16.2 - k * 0.3), 3.7, (21.4, 16 - k * 0.3), 3.7, -0.2
        s.head = (27, 13.8 - k * 0.3)
        s.front, s.hind = [(30.6, g), (32, g)], [(6.4, g), (7.6, g)]
        s.tailRoot, s.tailBend, s.tailTip = (10.4, 15), (6, 14.4), (3.4, 11.4 + w * 1.4)
    elif act == "reach":
        # Up on the hind legs, claws working in turn.
        s.hip, s.hipR, s.chest, s.arch = (14.6, 14.2), 4.1, (19.6, 6.4 + w * 0.3), -0.5
        s.head, s.tilt = (20.6, 0.2 + w * 0.3), -0.18
        s.front, s.hind = [(27, 1.6 + w * 2.2), (27.2, 1.6 - w * 2.2)], [(15.6, g), (18.4, g)]
        s.tailRoot, s.tailBend, s.tailTip = (11.4, 16.4), (6.6, 19.6), (4.6 + w * 0.8, 15.2)
    elif act == "eat":
        s.hip, s.hipR, s.chest, s.chestR, s.arch = (13.6, 12.6), 4, (21, 14.6), 3.6, 0.7
        s.head, s.tilt = (27.2, 14.6 + k * 0.9), 0.3 + k * 0.06
        s.front, s.hind = [(22.4, g), (24, g)], [(12.6, g), (15, g)]
        s.tailRoot, s.tailBend, s.tailTip = (10.6, 11.6), (6.4, 12.6), (4.4 + w * 0.5, 9.6)
    elif act == "yawn":
        s.head, s.tilt, s.ears, mouth = (21.2, 7.6 - k * 0.8), -0.28 * k, 0.55 * k, k
    elif act == "scratchEar":
        # A hind paw drums behind the ear.
        s.head, s.tilt, s.ears = (20.4, 9 + w * 0.15), -0.3, 0.4
        s.hind = [(21.8 + w * 0.5, 11.4 - w * 0.9), (15, g)]
    elif act == "shake":
        s.tilt, s.head, s.ears = w * 0.3, (s.head[0] + w * 0.5, s.head[1]), abs(w) * 0.6
    elif act == "swat":
        # One paw drawn back and then down on the ball at 0.25.
        hit, back = max(0, w), max(0, -w)
        s.hip, s.hipR, s.chest, s.chestR, s.arch = (13.4 + hit * 0.4, 12), 4.1, (21 + hit * 0.7, 14.2), 3.6, 0.4
        s.head, s.tilt, s.ears = (26.6 + hit * 0.8 - back * 0.5, 11.8 + hit * 0.6 - back * 0.5), 0.2, 0.12
        s.front = [(27.2 + hit * 5.2 - back * 0.6, 17.6 - back * 4.2 - hit * 0.3), (23, g)]
        s.hind = [(12.2, g), (15, g)]
        s.tailRoot, s.tailBend, s.tailTip = (10, 10.8), (6.2, 9.4), (5.4 + w * 1.1, 3.8)
    elif act == "hug":
        # On its back, front paws around the ball, kicking with the hind legs.
        burst = sqrt(max(0, sin(u / 0.62 * pi))) if u < 0.62 else 0
        kick = sin(u * turn * 5) * burst
        s.hip, s.hipR, s.chest, s.chestR, s.arch, s.bun = (13.4, 15.6), 4.5, (20.6, 15.9), 4.2, -0.6, True
        s.head, s.tilt, s.ears = (26.4, 14.6 - burst * 0.5), 0.5 + burst * 0.06, 0.15 + burst * 0.2
        s.front = [(21.8, 7.6 + kick * 0.2), (23, 9.6)]
        s.hind = [(14 - kick * 1.3, 8.4 + kick * 1.7), (15.2 + kick * 0.6, 9.4 - kick * 1.7)]
        s.tailRoot, s.tailBend, s.tailTip = (9.6, 17.6), (6, 19.6), (3.4, 17 + sin(u * turn * 2) * 1.4)
    elif act == "tumble":
        # On top in a play fight.
        s.hip, s.chest, s.arch = (13.2, 10.8 - abs(w) * 0.8), (21, 12.6 + w * 0.5), 1.6
        s.head, s.tilt, s.ears = (26, 14.2 + w * 0.7), 0.25, 0.5
        s.front, s.hind = [(26.8, 17.4 + w), (24.4, 18 - w)], [(11.4, g), (13.6, g)]
        s.tailRoot, s.tailBend, s.tailTip = (10.4, 9.4), (7.4, 8.4), (6 + w, 3.2)
    return _pose(s, mouth)
