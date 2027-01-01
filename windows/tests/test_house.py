"""The author's CatHouseTests, for the port. `python -X utf8 test_house.py [name ...]`"""
import os, random, sys
from math import hypot
os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from PySide6.QtGui import QGuiApplication
app = QGuiApplication([])
from hmu import catpose, house as H, housedraw
from hmu.catart import Theme
from hmu.house import CatHouse, Child, Session

KINDS = {"claude": "cat", "codex": "cat"}


def S(id, provider="claude", state="working", kittens=0):
    return Session(id, provider, id, "p", state, [Child(f"k{i}", f"task {i}") for i in range(kittens)])


def run(h, seconds, check=None):
    for _ in range(int(seconds * 20)):
        h.advance(0.05)
        if check: check(h)


def full(): return [S("a", kittens=4), S("b"), S("c", "codex"), S("d", "codex"), S("e", "codex", "waiting")]


def test_in_the_room():
    for seed in range(1, 5):
        h, acts = CatHouse(seed), set()
        h.settle(full() + [S(f"r{i}", "claude", "resting") for i in range(5)], KINDS)
        def check(h):
            for c in h.cats:
                acts.add(c.act)
                assert -30 <= c.x <= 330 and 10 <= c.y <= 192 and 0 <= c.lift <= 60, (c.id, c.x, c.y, c.lift)
                assert all(abs(v) < 60 for v in c.pose)
        run(h, 300, check)
        assert len(h.cats) == 14 and len(acts) > 14, acts


def test_beds():
    h = CatHouse(3)
    h.settle([S(f"r{i}", ("claude", "codex")[i % 2], "resting") for i in range(8)], KINDS)
    assert all(c.asleep for c in h.cats) and len({c.bed for c in h.cats}) == 8


def test_no_stampede():
    h = CatHouse(seed=3)
    h.settle([S("a")], KINDS)
    # Sessions come and go while nothing moves, as with nobody there.
    for i in range(200):
        h.update([S(f"s{i}", kittens=2)], KINDS)
    assert sum(c.leaving for c in h.cats) <= H.MAX_LEAVING
    assert sum(not c.leaving and not c.is_kitten for c in h.cats) == 2
    run(h, 60)
    assert {c.id for c in h.cats if not c.is_kitten} == {"s199", "home-codex"}


def test_both_services():
    h = CatHouse(3)
    h.settle([S("a")], KINDS)
    assert {c.provider for c in h.cats} == {"claude", "codex"}
    h.update([S("a"), S("x", "codex")], KINDS); run(h, 30)
    assert {c.id for c in h.cats} == {"a", "x"}


def test_entrances():
    for n, e in enumerate(H.ENTRANCES):
        for seed in range(1, 5):
            h = CatHouse(seed * 31 + n)
            h.settle([S("a")], KINDS); h.deck = [e]
            h.update([S("a"), S("new", "codex", "resting")], KINDS)
            done = False
            for _ in range(200):
                h.advance(0.05); c = h.by_id("new")
                done = done or (not c.arriving and c.lift == 0 and c.scale == 1 and c.place != "box")
            assert done, e
            assert 0 <= c.x <= 320 and 100 <= c.y <= 190 or c.layer is not None, (e, c.x, c.y)
            run(h, 10); assert not h.props, e


def test_nothing_gets_stuck():
    bad = []
    for seed in range(1, 4):
        d, h, all_, clock, since = random.Random(seed + 100), CatHouse(seed), [], 0.0, {}
        h.settle([], KINDS, greeting=True)
        for tick in range(8000):
            if tick % 20 == 0:
                n, states = d.randrange(10), ("working", "waiting", "resting")
                if n < 2: all_.append(S(f"s{tick}", d.choice(("claude", "codex")), d.choice(states)))
                elif n == 2:
                    if all_: all_.pop(d.randrange(len(all_)))
                elif n < 5:
                    if all_: all_[d.randrange(len(all_))].state = d.choice(states)
                elif n < 7:
                    if all_: all_[d.randrange(len(all_))].children = [Child(f"k{i}", "t") for i in range(d.randint(0, 9))]
                elif n == 7:
                    if tick % 3000 == 0: all_ = []
                else: h.tap((d.uniform(-10, 330), d.uniform(-10, 200)))
                h.update(all_, KINDS)
            h.advance(0.05); clock += 0.05
            assert len({c.id for c in h.cats}) == len(h.cats)
            for c in h.cats:
                def lasts(what, name, limit):
                    key = c.id + name
                    if not what: since.pop(key, None); return
                    if clock - since.setdefault(key, clock) > limit:
                        bad.append((seed, int(clock), name, c.act, c.is_kitten)); since[key] = clock
                lasts((c.lift > 0.5 or c.rotation != 0) and not c.airborne and not c.riding, "in the air", 0.6)
                lasts(c.layer is None and c.y < 105 and not c.airborne and not c.riding, "on the wall", 0.3)
                lasts(c.scale < 1 and not c.leaving and not c.arriving, "too small", 0.6)
                lasts(c.arriving and not c.leaving, "arriving", 25)
                lasts(c.leaving, "leaving", 45)
        assert len(housedraw.sprites(h, Theme(True, "line"), 1)) < 200
    assert not bad, bad


def test_no_dithering():
    for seed in range(1, 5):
        h, changes, last, dith = CatHouse(seed), {}, {}, {}
        # A mother asleep on the sofa too, her kittens waiting below.
        h.settle([S("a", kittens=3)] + full()[1:] + [S("m", "codex", "resting", kittens=5)], KINDS)
        for tick in range(6000):
            h.advance(0.05)
            for c in h.cats:
                if last.get(c.id) != c.act:
                    last[c.id] = c.act; changes.setdefault(c.id, []).append(tick)
                if sum(tick - t < 20 for t in changes[c.id][-8:]) > 5: dith[c.id] = dith.get(c.id, 0) + 1
        assert all(v < 20 for v in dith.values()), (seed, dith)


def test_ball_ends():
    for seed in range(1, 7):
        for start in (30, 120, 225):
            h = CatHouse(seed); h.settle([S("a")], {"claude": "cat"}); c = h.by_id("a")
            c.x, c.y, c.layer, c.place, c.lift, c.rotation = 150.0, 170.0, None, None, 0.0, 0.0
            c.script, c.elapsed = [("yarn", 4, "near")], 0.0
            h.yarn = H.Thing(x=float(start), v=0.0, angle=0.0, lift=0.0, end=1.0)
            hugged = ended = False
            for _ in range(1200):
                h.advance(0.05); assert 10 <= h.yarn.x <= 250
                hugged = hugged or c.act == "hug"
                if not (c.script and c.script[0][0] == "yarn"): ended = True; break
            assert ended and hugged, (seed, start)
            run(h, 2); assert h.yarn.lift == 0


def test_kitten_comes_back():
    for wait in (2, 20, 40, 60, 75, 90):
        h = CatHouse(5); h.settle([S("a", kittens=2)], KINDS)
        h.update([S("a", kittens=1)], KINDS); run(h, wait / 20)
        h.update([S("a", kittens=2)], KINDS); run(h, 15)
        k = [c for c in h.cats if c.is_kitten]
        assert len(k) == 2 and all(not c.leaving and c.scale == 1 for c in k), wait


def test_interrupted_entrance():
    for ride in H.RIDES:
        h = CatHouse(9); h.settle([S("a")], KINDS); h.deck = [ride]
        h.update([S("a"), S("new", "codex", "resting")], KINDS); run(h, 0.6)
        h.tap((160, 170)); h.update([S("a"), S("new", "codex")], KINDS); run(h, 8)
        c = h.by_id("new"); assert not c.arriving and c.scale == 1 and c.lift < 30, ride
        h.deck = [ride]; h.update([S("a"), S("brief", "codex")], KINDS); run(h, 0.6)
        h.update([S("a")], KINDS); run(h, 35)
        assert h.by_id("brief") is None and not h.props, ride


def test_greeting():
    h = CatHouse(3)
    h.settle([S("a", kittens=2), S("b"), S("r", "codex", "resting")], KINDS, greeting=True)
    assert {c.id for c in h.cats if c.arriving or c.place == "box" and c.state == "working"} == {"a", "b", "a/k0", "a/k1"}
    assert h.by_id("r").asleep; run(h, 20)
    assert all(not c.arriving and c.scale == 1 for c in h.cats)


def test_lamp():
    h = CatHouse(3); h.settle([S("a")], KINDS); dark, day = Theme(True, "line"), Theme(False, "line")
    lit = lambda t: any(s.id == "lamp" for s in housedraw.sprites(h, t, 2))
    assert lit(dark) and not lit(day); h.tap((17, 24)); assert not lit(dark) and lit(day) and not h.laser
    s = housedraw.sprites(h, dark, 2); assert len({x.id for x in s}) == len(s)


def test_kittens_come_and_go():
    h = CatHouse(5); h.settle([S("a")], KINDS); h.update([S("a", kittens=3)], KINDS)
    k = [c for c in h.cats if c.is_kitten]; assert len(k) == 3
    run(h, 6); assert all(c.scale == 1 for c in h.cats)
    h.update([S("a", kittens=1)], KINDS); run(h, 14); assert [c.id for c in h.cats if c.is_kitten] == ["a/k0"]
    h.update([], KINDS); run(h, 40); assert sorted(c.id for c in h.cats) == ["home-claude", "home-codex"], [c.id for c in h.cats]


def test_single_file():
    h = CatHouse(9); h.settle([S("a", kittens=3)], KINDS)
    for c in h.cats: c.script, c.riding, c.layer, c.lift, c.free = [], False, None, 0.0, False
    m = h.by_id("a"); m.x, m.y, m.place = 40.0, 170.0, None
    for c in h.cats:
        if c.is_kitten: c.x, c.y = 30.0, 172.0
    m.script = [("go", (240.0, 170.0), 24.0)]; run(h, 6)
    xs = [c.x for c in sorted((c for c in h.cats if c.is_kitten), key=lambda c: c.order)]
    assert m.x > 120 and xs == sorted(xs, reverse=True) and xs[0] < m.x and m.x - xs[2] < 110


def test_feet():
    slid = n = 0
    for i in range(200):
        u, v = i / 200, (i + 1) / 200
        a, b = catpose.at("walk", u)[22:24], catpose.at("walk", v)[22:24]
        if a[1] >= 20 and b[1] >= 20 and b[0] < a[0]:
            n += 1; slid = max(slid, abs((b[0] - a[0]) * 1.24 + (v - u) * catpose.WALK_STRIDE * 1.24))
    assert n > 110 and slid < 0.001


def test_nobody_settles_inside_another():
    # A full house for a few minutes: nobody sits inside anybody else.
    for seed in range(1, 4):
        h = CatHouse(seed)
        some = [S(f"w{i}", ("claude", "codex")[i % 2]) for i in range(6)] + [S(f"r{i}", ("claude", "codex")[i % 2], "resting") for i in range(5)] + [S("q", state="waiting")]
        h.settle(some, KINDS)
        together, worst = {}, (0.0, "")
        for tick in range(4800):
            if tick % 400 == 399:
                s = some[tick // 400 % 11]; s.state = "working" if s.state == "resting" else "resting"
                h.update(some, KINDS)
            h.advance(0.05)
            still, now = [c for c in h.cats if not c.airborne and not c.arriving and c.speed == 0 and c.scale == 1], {}
            for n, a in enumerate(still):
                for b in still[n + 1:]:
                    if hypot(a.x - b.x, (a.y - b.y) * 2) < 13:
                        now[a.id, b.id] = t = together.get((a.id, b.id), 0.0) + 0.05
                        worst = max(worst, (t, f"{a.id} {a.act} + {b.id} {b.act} at {a.x:.0f},{a.y:.0f} after {tick // 20} s"))
            together = now
        assert worst[0] < 1.5, (seed, worst)


def test_far_paws():
    # The rim of the far front paw of a sitting cat, in every look.
    from hmu.catart import CatArt
    from hmu.cg import bitmap
    pose = catpose.at("sit", 0)
    def rim(theme):
        image = bitmap(400, 300, 10, 10, lambda c: CatArt("cat", "socks", 0xFF9C52, theme).draw(pose, c), 0, -6)
        return image.pixelColor(round((pose[20] + 2.3) * 10), round((pose[21] - 0.95 + 6) * 10))
    night, day = Theme(True, "line"), Theme(False, "line")
    assert rim(night).name() == night.contour.name(), rim(night).name()
    assert rim(day).name() == day.tone(0.72).name(), rim(day).name()


def test_raised_paws():
    # Flat on the floor, along the leg when raised, and never a sudden spin.
    from math import degrees
    from hmu.catart import leg, paw_turn
    from hmu.runners import leg_curve
    def turn(joint, foot, hind=False):
        up, angle = paw_turn(leg_curve(joint, foot, hind)[1], foot)
        return up, degrees(angle)
    def paws(act, u):
        p = catpose.Pose(catpose.at(act, u)); s, h = (p.chest[0] + 0.4, p.chest[1] + 1), (p.hip[0] + 0.2, p.hip[1] + 0.6)
        return [turn(s, f) for f in p.front] + [turn(h, f, True) for f in p.hind]
    for act in ("sit", "walk", "stretch", "sploot", "crouch"):
        for i in range(20): assert all(q == (0, 0) for q in paws(act, i / 20)), (act, i, paws(act, i / 20))
    for act in ("belly", "hug"):
        for i in range(20): assert all(up > 0.9 and -125 < a < -65 for up, a in paws(act, i / 20)), (act, i, paws(act, i / 20))
    assert all(up == 1 and -70 < a < -30 for up, a in paws("reach", 0.25)[:2]), paws("reach", 0.25)
    for act in catpose.ACTS:
        steps = [paws(act, i / 240) for i in range(241)]
        assert all(abs(x[1] - y[1]) < 8 for p, q in zip(steps, steps[1:]) for x, y in zip(p, q)), act
    # A paw held straight up is as wide to the left of the leg as to the right.
    box = leg((20, 16), (20, 8), False).q.boundingRect()
    assert abs((box.left() + box.right()) / 2 - 20) < 0.35, box


def test_petting_and_laser():
    h = CatHouse(2); h.settle([S("a"), S("b", "codex")], KINDS); c = next(c for c in h.cats if c.layer is None)
    at = (c.x, c.y - c.lift - 9 * c.size); assert h.label(at) and not h.label((100, 5))
    h.tap(at); assert any(c.emote for c in h.cats) and not h.laser
    for c in h.cats: c.layer = c.place = None; c.script = [("act", "sit", 9.0, None)]; c.act = "sit"; c.y = 172.0
    x = next(x for x in range(30, 291, 10) if not h.label((x, 172))); h.tap((x, 172)); assert h.laser
    run(h, 3.2); assert any(abs(c.x - x) < 45 for c in h.cats); run(h, 7); assert not h.laser


def test_too_many():
    h = CatHouse(1)
    h.settle([S(f"s{i}", ("claude", "codex")[i % 2], "working" if i < 3 else "resting", 9 if i == 0 else 0) for i in range(15)], KINDS)
    assert sum(not c.is_kitten for c in h.cats) == 12 and h.hidden_adults == 3 and sum(c.is_kitten for c in h.cats) == 6


def test_family_color():
    # One family, one color: ink while there is plenty, then orange, then red.
    from hmu import runners
    from hmu.models import Mood
    for dark in (True, False):
        body = lambda left, **k: runners.body_color(Mood(left, 60, **k), dark)
        assert body(60) == body(11) == body(0, sleeping=True) == body(0, waiting=True) == runners.bar_ink(dark)
        assert body(10) == runners.warning(dark) and body(5) == runners.critical(dark)
        assert runners.body_color(Mood(100, 4, unlimited=True), dark) == runners.critical(dark)


def test_numbers_match_the_animals():
    from PySide6.QtGui import QColor
    from hmu import figures, runners, ui
    for dark in (True, False):
        colors = ui.Colors(dark)
        for level, animal in (("warning", runners.warning), ("critical", runners.critical)):
            assert figures.Figures._color(None, colors, level) == QColor(animal(dark)), (level, dark)


if __name__ == "__main__":
    want, failed = sys.argv[1:], 0
    for name, f in list(globals().items()):
        if name.startswith("test_") and (not want or name[5:] in want):
            try: f(); print("ok  ", name)
            except Exception as e:
                failed += 1; import traceback; print("FAIL", name, repr(e)[:600]); traceback.print_exc(limit=-3)
    sys.exit(failed > 0)
