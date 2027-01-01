"""Sources/UsageCore/CatHouseDrawing.swift: the house as pictures to move.

`room_picture` changes once a minute; `sprites` gives one picture for each
thing that moves, back to front. The pictures repeat and are kept, so a frame
mostly just moves them.
"""
import math
from collections import namedtuple
from datetime import datetime

from . import catpose, props, room
from .cg import Path, T, bitmap, color, ellipse, rounded
from .catart import CatArt
from .house import H, W, fnv
from .runners import GROUND

TINTS = {"claude": 0xFF9440, "codex": 0x4FAEF2, "antigravity": 0xB08CFF}
Sprite = namedtuple("Sprite", "id image frame transform alpha")

MOMENTS = {"walk": 24, "run": 20, "leap": 20, "hug": 30, "shake": 10, "scratchEar": 10, "crouch": 10}
SMALL = (-7, -7, 14, 14)
CAT_FRAME = (-3, -13, 47, 38)

# Two shelves: when the first is full it becomes the second, and what is still
# used moves up again.
_SHELF = 420
_pictures, _older = {}, {}


def forget():
    _pictures.clear()
    _older.clear()
    room.forget()


def _keep(key, image):
    global _pictures, _older
    if len(_pictures) >= _SHELF:
        _pictures, _older = {}, _pictures
    _pictures[key] = image


def _picture(look, theme, frame, scale, draw):
    key = (look, theme.key, scale)
    image = _pictures.get(key)
    if image is not None:
        return image
    image = _older.get(key)
    if image is None:
        x, y, w, h = frame
        pw, ph = math.ceil(w * scale), math.ceil(h * scale)
        image = bitmap(pw, ph, pw / w, ph / h, draw, x, y)
    _keep(key, image)
    return image


def is_night(now): return now.hour < 7 or now.hour >= 19


def draw_room(c, theme, scale, now=None):
    """The part that changes once a minute, in points."""
    now = now or datetime.now()
    c.p.drawImage(_rect((0, 0, W, H)), room.picture("room", theme, is_night(now), scale))
    # The wall clock tells the time.
    turn = 2 * math.pi
    c.stroke_color(theme.tone(0.5 if theme.line else 0.6))
    c.round_cap()
    for angle, length, width in (((now.hour % 12 + now.minute / 60) / 12 * turn, 3.2, 1), (now.minute / 60 * turn, 4.8, 0.7)):
        c.width(width)
        c.move((204, 21))
        c.line((204 + math.sin(angle) * length, 21 - math.cos(angle) * length))
        c.stroke()


def _rect(f):
    from PySide6.QtCore import QRectF
    return QRectF(*f)


def draw_sprites(painter, sprites, lift=None):
    """Lays the sprites down with a plain painter, in points."""
    for s in sprites:
        painter.save()
        painter.setOpacity(s.alpha)
        painter.setTransform(s.transform, True)
        painter.drawImage(_rect(s.frame), s.image)
        painter.restore()


def _poly(points):
    p = Path()
    p.lines(points)
    p.close()
    return p


def sprites(house, theme, scale, now=None):
    now = now or datetime.now()
    night, line, dark = is_night(now), theme.line, theme.dark
    time, sin, cos, pi = house.time, math.sin, math.cos, math.pi
    items = []

    def put(depth, id, look, frame, draw, at=None, alpha=1.0, density=1.0):
        if alpha <= 0.01:
            return
        image = _picture(look, theme, frame, scale * density, draw)
        items.append((depth, Sprite(id, image, frame, at if at is not None else T(), min(1.0, alpha))))

    for piece, depth in (("basket", 150), ("box", 186.5)):
        items.append((depth, Sprite(piece, room.picture(piece, theme, night, scale), room.FRAMES[piece], T(), 1.0)))

    # The lamps shine on the furniture, not over the cats.
    if dark != house.lamp_pulled:
        def lamp(c):
            room.glow(c, (17.3, 30), 62, 0.34 if dark else 0.3)
            # Down onto the sofa.
            room.glow(c, (17.3, 32), 78, 0.2, inside=_poly([(6, 32), (28.6, 32), (66, 112), (-30, 112)]))
            c.fill_color(room.warm(0.62 if dark else 0.75, 0xFFD389))
            c.add(_poly([(10.8, 14.4), (23.8, 14.4), (28.8, 31.6), (5.8, 31.6)]))
            c.fill()
        put(-3, "lamp", "lamp", (-45, -36, 126, 150), lamp)
    if dark:
        # Pictures are kept, so the lights change in small steps.
        def breath(speed, phase): return math.floor((sin(time * speed + phase) + 1) * 10 + 0.5) / 20
        for group in range(3):
            def fairy(c, group=group):
                for i, b in enumerate(room.BULBS):
                    if i % 3 == group:
                        room.glow(c, b, 8, 0.5)
                        c.fill_color(room.warm(1, 0xFFE2A8))
                        c.fill_ellipse(b[0] - 1.15, b[1] - 1.3, 2.3, 2.8)
            put(-2, f"fairy lights {group}", ("fairy", group), (62, -4, 172, 34), fairy, alpha=0.45 + 0.55 * breath(1.1, group * 2.1))
        put(-2, "candle", "candle", (84.6, 38, 48, 48), lambda c: room.glow(c, (108.6, 62), 23, 0.42), alpha=0.78 + 0.22 * breath(7.3, sin(time * 2.7) * 2))
        flicker = 1 + 0.16 * (breath(8.1, 0) - 0.5)

        def flame(c):
            c.move((0, -5.4))
            c.quad((0, 0.4), (3.4, -0.6))
            c.quad((0, -5.4), (-3.4, -0.6))
            c.fill_color(room.warm(1, 0xFFDC8F))
            c.fill()
        put(-1.9, "flame", "flame", (-2.4, -6, 4.8, 7), flame, T(108.6, 66.8).scale(2 - flicker, flicker))

        def mushroom(c):
            room.glow(c, (210, 124), 29, 0.36, 0xFFA873)
            c.move((199.6, 128))
            c.curve((220.4, 128), (200.6, 113), (219.4, 113))
            c.quad((199.6, 128), (210, 131.4))
            c.close()
            c.fill_color(room.warm(1, 0xFFBE8A))
            c.fill()
            for x, y, r in ((205.4, 123.4, 1.5), (211.4, 120, 1.7), (215.6, 125, 1.2)):
                props.dot(c, (x, y), r, 0xFFF0DC)
        put(149, "mushroom", "mushroom", (180, 92, 60, 60), mushroom, alpha=0.8 + 0.2 * breath(0.7, 1))

    # The pompom under the middle shelf.
    swing = round(house.pom.x * 4) / 4

    def pompom(c):
        c.round_cap()
        c.width(0.7)
        c.stroke_color(theme.tone(0.4 if line else 0.34))
        c.move((262, 65.6))
        c.quad((262 + swing, 80), (262 + swing * 0.2, 73))
        c.stroke()
        c.fill_color(theme.tone(0.55 if line else 0.5))
        c.fill_ellipse(259.2 + swing, 79.4, 5.6, 5.6)
    put(-1, "pompom", ("pompom", swing), (240, 64, 44, 23), pompom)

    # In the arms of a cat it lies on top of it.
    held = next((c.depth + 0.01 for c in house.cats if c.act == "hug"), 181)
    yarn, mouse = house.yarn, house.mouse

    def yarn_end(c):
        c.round_cap()
        c.width(0.8)
        c.stroke_color(theme.tone(0.4 if line else 0.36))
        c.move((3, 3.4))
        c.quad((21, 3), (14, 8))
        c.stroke()
    put(held, "yarn end", "yarnEnd", (0, 1, 24, 8), yarn_end, T(yarn.x, 180 - yarn.lift).scale(0.05 if abs(yarn.end) < 0.05 else yarn.end, 1))

    def ball(c):
        c.fill_color(theme.tone(0 if line else 0.42))
        c.fill_ellipse(-4.6, -4.6, 9.2, 9.2)
        c.stroke_color(theme.tone(0.4 if line else 0.2))
        c.round_cap()
        if line:
            c.width(0.9)
            c.stroke_ellipse(-4.6, -4.6, 9.2, 9.2)
        c.width(0.55)
        for d in (-1.8, 0.2, 2.2):
            c.move((-3.4, d))
            c.quad((3.4, d), (0, d * 1.5 - 1.6))
        c.stroke()
    put(held + 0.01, "yarn", "yarn", (-6, -6, 12, 12), ball, T(yarn.x, 180 - yarn.lift).rotateRadians(yarn.angle))

    def mouse_shape(c):
        c.round_cap()
        c.width(0.9)
        c.stroke_color(theme.tone(0.45 if line else 0.4))
        c.move((6, -0.2))
        c.quad((12.6, -2.4), (11, 2.2))
        c.stroke()
        body = Path()
        body.move((-6, 0))
        body.quad((6, 0), (-3.4, -7.4))
        body.close()
        body.ellipse(-4.1, -6.1, 3, 3)
        c.fill_color(theme.tone(0 if line else 0.42))
        c.add(body)
        c.fill()
        if line:
            c.add(body)
            c.stroke()
        c.fill_color(theme.tone(0.6 if line else 0.1))
        c.fill_ellipse(-4.9, -2.5, 0.9, 0.9)
    put(184.5, "mouse", "mouse", (-8, -9, 22, 13), mouse_shape, T(mouse.x, 185.4 - mouse.lift))

    for prop in house.props:
        _prop(prop, theme, put)

    if house.laser:
        # A laser shines on whatever is in the way.
        (x, y), left = house.laser
        pulse = 1 + 0.25 * sin(time * 18)

        def laser(c):
            props.dot(c, (0, 0), 4.6, 0xFF3B4E, 0.22)
            props.dot(c, (0, 0), 2, 0xFF3B4E)
        put(400, "laser", "laser", SMALL, laser, T(x, y).scale(pulse, pulse), left * 2)

    for cat in house.cats:
        _cat(house, cat, theme, put)
    items.sort(key=lambda i: i[0])
    return [i[1] for i in items]


def _cat(house, cat, theme, put):
    time, sin, pi, line = house.time, math.sin, math.pi, theme.line
    tint = TINTS[cat.provider]
    shut = cat.asleep or cat.blink < 0 or (cat.act == "knead" and not cat.is_kitten)
    # Kept pictures need few different looks.
    gaze = round(cat.gaze * 1.5) if cat.act in ("sit", "loaf") else 0

    def paint(pose, c):
        art = CatArt(cat.kind, cat.coat, tint, theme, cat.head_scale)
        art.eyes_shut, art.gaze = shut, gaze / 1.5
        art.draw(pose, c)

    def look(act, moment, nook=0): return ("cat", cat.kind, cat.coat, tint, cat.head_scale, act, moment, shut, gaze, nook)

    if cat.nook:
        # Only the face, rising from below the rim.
        cube = cat.nook == "cube"
        sway, rise = round(sin(time * 0.6) * 6), round(cat.rise * 14)
        frame = (270, 98, 23, 24) if cube else (260, 140, 46, 27)

        def face(c):
            size, x = cat.size * 1.04, 281 if cube else 283
            y, pose = (125 if cube else 174) - 10.5 * rise / 14, catpose.at("sit", 0)
            if cube:
                c.add(ellipse(270.9, 98.8, 21.2, 22.4))
                c.clip()
            c.clip_rect(x - 7.4 * size, y - 12 * size, 14.8 * size, 18 * size)
            c.translate(x + sway / 5, y)
            c.scale(size if cat.right else -size, size)
            c.translate(-pose[7], -pose[8])
            paint(pose, c)
        put(cat.depth, cat.id, look("sit", 0 if cube else 1, ((sway + 8) * 100 + rise * 2 + int(cat.right)) + 1), frame, face)
    else:
        if cat.layer is None:
            r = 12.5 * cat.size * cat.scale * (1 - min(0.5, cat.lift / 60))

            def shadow(c):
                c.fill_color(theme.tone(0.1 if line else 0 if theme.dark else 0.14, 1 if line else 0.5))
                c.fill_ellipse(-14, 0, 28, 3)
            put(cat.depth, cat.id + " shadow", "shadow", (-14, 0, 28, 3), shadow, T(cat.x, cat.y - 1.2).scale(r / 14, 1))
        size = cat.size * max(0.01, cat.scale)
        place = T(cat.x, cat.y - cat.lift).scale((-1 if cat.face < 0 else 1) * max(0.28, abs(cat.face)) * size, size)
        if cat.rotation:
            place.translate(0, -8).rotateRadians(cat.rotation).translate(0, 8)
        place.translate(-19, -GROUND)
        # Loops repeat, so each of their moments is drawn once. A change from
        # one act to the next passes through a few halfway poses, which repeat too.
        if cat.blend < 1 and cat.blend_act:
            old, act, step = cat.blend_act, cat.act, min(2, int(cat.blend * 3))
            t = (step + 0.5) / 3
            put(cat.depth, cat.id, look(act, step, -1 - catpose.ACTS.index(old)), CAT_FRAME,
                lambda c: paint(catpose.mix(catpose.at(old, 0), catpose.at(act, 0), t * t * (3 - 2 * t)), c), place, density=cat.size)
        else:
            count = MOMENTS.get(cat.act, 16)
            moment = math.floor((cat.u - math.floor(cat.u)) * count + 0.5) % count
            put(cat.depth, cat.id, look(cat.act, moment), CAT_FRAME, lambda c: paint(catpose.at(cat.act, moment / count), c), place, density=cat.size)

    # Hearts, stars, snores: above everything, never mirrored.
    tx, ty = cat.x + (9 if cat.right else -9) * cat.size, cat.y - cat.lift - (26 if cat.nook else 20) * cat.size
    if cat.emote:
        emote, age = cat.emote

        def feeling(c):
            if emote == "heart":
                props.heart(c, (0, 0), 2.6, 1)
            elif emote == "star":
                props.star(c, (0, 0), 3)
            else:
                props.exclaim(c, (0, 0), theme.tone(0.95))
        put(300, cat.id + " emote", ("emote", emote), SMALL, feeling, T(tx, ty - age * 8).scale(cat.size, cat.size), 1 if emote == "star" else 1 - age / 1.4)
    if cat.asleep and not cat.is_kitten:
        u = (time / 3.4 + fnv(cat.id) % 100 / 100) % 1
        s = (2 + u * 1.1) / 2.5
        put(300, cat.id + " snore", "snore", (-3, -3, 6, 6), lambda c: props.snore(c, (0, 0), 2.5, theme.tone(1)),
            T(tx + u * 5, ty + 6 - u * 9).scale(s, s), 0.75 * sin(u * pi))
    if cat.state == "waiting" and not cat.is_kitten:
        # Needs an answer from you.
        def asks(c):
            c.fill_color(color(tint))
            c.add(rounded(-5, -6, 10, 11, 5))
            c.fill()
            props.question(c, (-0.2, -3.6), 0xFFFFFF)
        put(301, cat.id + " asks", ("question", cat.provider), SMALL, asks, T(tx, ty - 3 + sin(time * 5) * 0.8))


def _prop(prop, theme, put):
    """What a newcomer arrives with."""
    line, dark, sin, cos, pi = theme.line, theme.dark, math.sin, math.cos, math.pi
    tint, id, s, ride = color(TINTS[prop.provider]), prop.owner + " " + prop.ride, prop.size, prop.ride
    at = T(prop.x, prop.y - prop.lift).rotateRadians(prop.tilt).scale(s * (-1 if prop.way < 0 else 1), s)
    depth, alone = prop.y, prop.alone
    edge = theme.contour if line else theme.tone(0.12 if dark else 0.05)
    body = theme.fur if line else theme.tone(0.62 if dark else 0.4)
    shade = theme.tone(0.44 if dark else 0.2 if line else 0.55)

    def shape(c, path, fill, width=1.3):
        c.round_join()
        c.width(width * (1 if line else 0.6))
        c.stroke_color(edge)
        c.fill_color(fill)
        c.add(path)
        c.fill_stroke()

    def look(part): return ("prop", ride, prop.provider, part)

    if ride == "vacuum":
        def vacuum(c):
            shape(c, rounded(-19, -6.4, 38, 6.8, 3.2), shade)
            shape(c, ellipse(-19, -9, 38, 6.4), body)
            c.fill_color(tint)
            c.fill_ellipse(10, -7, 4, 1.9)
            c.fill_rect(14, -3.6, 3, 1.2)
        put(depth - 0.02, id, look(0), (-22, -10, 44, 13), vacuum, at)
    elif ride == "basket":
        put(depth - 0.02, id + " back", look(0), (-23, -17, 46, 19), lambda c: shape(c, ellipse(-19, -14.4, 38, 7), shade), at)

        def basket(c):
            front = Path()
            front.move((-19.4, -11))
            front.quad((19.4, -11), (0, -5.4))
            front.line((15.6, -0.6))
            front.quad((-15.6, -0.6), (0, 2))
            front.close()
            shape(c, front, body)
            c.save()
            c.add(front)
            c.clip()
            c.stroke_color(theme.tone(0.3 if line else 0.4 if dark else 0.6))
            c.width(0.7)
            for k in range(-5, 6):
                c.move((k * 4.2, -10))
                c.line((k * 4.2 * 0.86, 2))
            for y in (-5.6, -2.4):
                c.move((-19, y - 1.6))
                c.quad((19, y - 1.6), (0, y + 2.4))
            c.stroke()
            c.restore()
            # A cloth over the rim.
            cloth = Path()
            cloth.move((3, -8.6))
            cloth.quad((14.6, -10.2), (9, -8.8))
            cloth.line((12.4, -3.4))
            cloth.line((7.4, -1.6))
            cloth.close()
            shape(c, cloth, tint, 1)
        put(depth + 0.02, id, look(1), (-23, -17, 46, 19), basket, at)
    elif ride == "balloon":
        def balloon(c):
            c.stroke_color(theme.tone(0.7))
            c.width(0.7)
            c.round_cap()
            c.move((5, -34))
            c.quad((0, -55), (-4, -44))
            c.stroke()
            shape(c, ellipse(-9.6, -77, 19.2, 21), tint)
            shape(c, _poly([(0, -56.4), (-2.2, -53.2), (2.2, -53.2)]), tint, 0.9)
            c.stroke_color(color(0xFFFFFF, 0.75))
            c.width(1.5)
            c.arc((0, -66.5), 6.2, pi * 1.05, pi * 1.42)
            c.stroke()
        put(302, id, look(0), (-14, -80, 28, 50), balloon, at, 1 - max(0, (alone or 0) - 3) / 2)
    else:
        opened = alone is not None

        def gift(c):
            if opened:
                shape(c, ellipse(-13, -21.6, 26, 5), shade)
            shape(c, rounded(-14, -19, 28, 19, 2), body)
            c.fill_color(tint)
            c.fill_rect(-2.4, -18.4, 4.8, 17.8)
            if opened:
                return
            shape(c, rounded(-16, -23.6, 32, 6.4, 1.8), body)
            c.fill_color(tint)
            c.fill_rect(-2.4, -23, 4.8, 5.2)
            for side in (-1, 1):
                loop = Path()
                loop.move((0, -23.8))
                loop.curve((0, -23.8), (side * 13, -37), (side * 15, -22))
                shape(c, loop, tint, 1)
        put(depth + 0.02, id, look(int(opened)), (-20, -36, 40, 38), gift, at, 1 - max(0, (alone or 0) - 1.7) / 0.6)
        if opened and alone < 0.9:
            # The lid, on its way.
            u = alone / 0.9

            def lid(c):
                shape(c, rounded(-16, -3.2, 32, 6.4, 1.8), body)
                c.fill_color(tint)
                c.fill_rect(-2.4, -2.6, 4.8, 5.2)
            put(302, id + " lid", look(2), (-20, -8, 40, 12), lid,
                T(prop.x - prop.way * u * 34, prop.y - 21 * s - sin(u * 2.4) * 40).rotateRadians(-prop.way * u * 5).scale(s, s), (1 - u) * 2)
            for k in range(7):
                a, r = k * 0.9 - 0.4, 12 + u * 30

                def confetti(c, k=k):
                    c.fill_color((tint, color(0xFFC83D), color(0xFF6F86))[k % 3])
                    c.fill_rect(-1.5, -0.9, 3, 1.8)
                put(303, f"{id} confetti {k}", ("confetti", k % 3, prop.provider), (-2, -2, 4, 4), confetti,
                    T(prop.x + cos(a * 1.1 - 1.6) * r, prop.y - 20 * s - r * 0.9 * abs(sin(a)) + u * u * 34).rotateRadians(u * 9 + a), (1 - u) * 2)
