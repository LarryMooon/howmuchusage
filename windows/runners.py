"""Sources/UsageCore/Runners.swift 의 라인아트 동물을 옮긴 것 (40x22 칸, 진한 선 = 5시간, 바닥 선 = 주간).

원작: LarryMooon (MIT) https://github.com/LarryMooon/howmuchusage
"""
from functools import lru_cache
from math import cos, hypot, pi, sin

from PIL import Image, ImageChops, ImageDraw, ImageFilter

KINDS = ["cat", "puppy", "bunny", "fox"]
W, H, TOP, GROUND = 40, 22, 3, 20
STEPS = {"run": 8, "walk": 8, "sit": 12, "sleep": 6}
INK, ACCENT, WARN, BAD = "#FFFFFF", "#FF9C52", "#FFA62B", "#FF5358"
SS = 4  # 크게 그린 뒤 줄여서 선을 매끈하게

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


class Skeleton:
    hip_r, chest_r, tilt, ears, bun = 3.7, 3.5, 0.0, 0.0, False
    front = hind = (None, None)

    def __init__(self, move, step):
        u = (step % STEPS[move]) / STEPS[move]
        wave = sin(u * 2 * pi)
        if move == "run":
            k = GALLOP[step % 8]
            short = max(0, k[2] - k[0] - 8) * 0.45
            self.hip, self.chest, self.arch, self.head = (k[0] + short, k[1]), (k[2], k[3]), k[4], (k[5], k[6])
            self.front = ((k[7], k[8]), (k[9], k[10]))
            self.hind = ((k[11] + short * 0.8, k[12]), (k[13] + short * 0.8, k[14]))
            rx, ry = self.hip[0] - 2.8, self.hip[1] - 1.4
            self.tail = ((rx, ry), (rx + k[15] * 0.5, ry + k[16] * 0.35 - 1.2), (rx + k[15], ry + k[16]))
            self.ears, self.tilt = 0.75, (k[6] - k[3] + 2.6) * 0.05
        elif move == "walk":
            bob = cos(u * 4 * pi) * 0.35
            self.hip, self.chest, self.arch = (13.8, 12.0 + bob), (22.4, 12.0 - bob), 0.5
            self.head = (28.6, 8.6 - bob * 0.8)

            def foot(center, phase):
                q, stance, reach = (u + phase) % 1, 0.62, 3.3
                if q < stance:
                    return center + reach - 2 * reach * q / stance, GROUND
                v = (q - stance) / (1 - stance)
                return center - reach + reach * (1 - cos(v * pi)), GROUND - sin(v * pi) * 2.1
            self.hind = (foot(13.2, 0), foot(14.0, 0.5))
            self.front = (foot(23.0, 0.75), foot(23.8, 0.25))
            self.tail = ((11.0, 10.8), (6.8, 10.6 + wave * 0.6), (5.8 + wave * 0.8, 4.8 + wave * 0.5))
        elif move == "sit":
            b = wave * 0.22
            self.hip, self.hip_r = (14.6, 15.5), 4.5 + b * 0.4
            self.chest, self.chest_r, self.arch = (19.4, 12.4 - b), 3.7, 0.6
            self.head = (21.4, 7.9 - b)
            self.front = ((20.3, GROUND), (22.2, GROUND))
            self.tail = ((11.4, 18.6), (5.4, 20.6), (5.2 + wave * 1.5, 14.6 - abs(wave) * 0.4))
        else:
            b = wave * 0.35
            self.bun = True
            self.hip, self.hip_r = (13.4, 15.6 - b * 0.5), 4.6 + b * 0.4
            self.chest, self.chest_r = (20.4, 15.8 - b * 0.4), 4.4 + b * 0.3
            self.arch, self.head, self.tilt, self.ears = 0.8 + b * 0.4, (25.4, 15.7), 0.12, 0.35
            self.tail = ((9.8, 17.4), (10.5, 19.6), (17.5, 18.6))


def bezier(*pts):
    def f(t):
        q = pts
        while len(q) > 1:
            q = [(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t) for a, b in zip(q, q[1:])]
        return q[0]
    return f


class Shape:
    """겹쳐 그린 도형을 한 덩어리로 합치고 그 테두리만 딴다."""

    def __init__(self, scale):
        self.k = scale
        self.image = Image.new("L", (round(W * scale), round((H + TOP) * scale)))
        self.pen = ImageDraw.Draw(self.image)

    def poly(self, pts):
        self.pen.polygon([(x * self.k, (y + TOP) * self.k) for x, y in pts], fill=255)

    def oval(self, x, y, rx, ry=None):
        ry, k = ry or rx, self.k
        y += TOP
        self.pen.ellipse([(x - rx) * k, (y - ry) * k, (x + rx) * k, (y + ry) * k], fill=255)

    def tube(self, curve, r0, r1, middle=None, count=30):
        for i in range(count + 1):
            t = i / count
            r = r0 + (r1 - r0) * t + ((middle - (r0 + r1) / 2) * sin(t * pi) if middle else 0)
            self.oval(*curve(t), r)

    def leg(self, joint, foot, hind, thick=1.0):
        fx, fy = foot[0], min(foot[1], GROUND) - 0.95
        dx, dy = fx - joint[0], fy - joint[1]
        length = max(0.01, hypot(dx, dy))
        fold = max(0.25, min(2.4, 7.6 - length))
        nx, ny = dy / length, -dx / length

        def along(t, side):
            return joint[0] + dx * t + nx * side, joint[1] + dy * t + ny * side
        a, b = (along(0.35, fold * 0.9), along(0.72, -fold * 0.8)) if hind else \
            (along(0.35, -fold * 0.55), along(0.7, -fold * 0.35))
        self.tube(bezier(joint, a, b, (fx, fy)), (2.1 if hind else 1.75) * thick, 1.12 * thick, count=20)
        self.oval(fx + 0.25, fy - 0.025, 1.5, 0.975)

    def outline(self, width=1.3):
        edge = ImageChops.subtract(self.image, self.image.filter(ImageFilter.MinFilter(3)))
        line = Image.new("L", self.image.size)
        pen, r, w = ImageDraw.Draw(line), width / 2 * self.k, self.image.width
        for i, v in enumerate(edge.tobytes()):
            if v > 127:
                x, y = i % w, i // w
                pen.ellipse([x - r, y - r, x + r, y + r], fill=255)
        return line


def soft_ear(a, tip, b, soft=0.2):
    """끝이 둥근 삼각형."""
    def mix(p, q, t):
        return p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t
    curve = bezier(mix(tip, a, soft), tip, mix(tip, b, soft))
    return [a] + [curve(i / 8) for i in range(9)] + [b]


@lru_cache(maxsize=256)
def outline(kind, move, step, scale):
    """(선 그림, 몸 왼쪽 끝, 몸 오른쪽 끝, 머리 위치, 머리 기울기)"""
    s, shape = Skeleton(move, step), Shape(scale)
    shoulder, haunch = (s.chest[0] + 0.4, s.chest[1] + 1), (s.hip[0] + 0.2, s.hip[1] + 0.6)
    low = s.bun or move == "sit"

    # 꼬리
    root, _, tip = s.tail
    curve = bezier(*s.tail)
    if kind == "cat":
        shape.tube(curve, 1.25, 0.95)
    elif kind == "fox":
        lift = 1.5 if low else 0

        def fluffy(t):
            x, y = curve(t * 0.94)
            return x, y - lift * sin(min(1, t * 2) * pi / 2)
        shape.tube(fluffy, 1.3, 0.8, 2.4)
    elif kind == "puppy":
        end = (root[0] + (tip[0] - root[0]) * 0.55, root[1] + min(-2.4, (tip[1] - root[1]) * 0.6))
        if low:
            root = (s.hip[0] - s.hip_r + 0.9, s.hip[1] + 1.2)
            end = (root[0] - 2.6 + (sin(step * 2.1) * 0.9 if move == "sit" else 0), root[1] - 3.4)
        shape.tube(bezier(root, (root[0] - 2.4, root[1] + 0.2), end), 1.35, 0.95)
    else:
        shape.oval(s.hip[0] - s.hip_r - 0.1, s.hip[1] + (1.4 if low else -0.8), 1.9)

    # 몸통, 목, 다리
    mid = ((s.hip[0] + s.chest[0]) / 2, (s.hip[1] + s.chest[1]) / 2 - s.arch * 2)
    shape.tube(bezier(s.hip, mid, s.chest), s.hip_r, s.chest_r, 4.7 if s.bun else 3.35, 40)
    shape.tube(bezier((s.chest[0], s.chest[1] - 0.4), (s.head[0], s.head[1] + 0.4)), 3.0, 2.9, count=14)
    if s.hind[0]:
        shape.leg(haunch, s.hind[0], True)
    if s.front[0]:
        shape.leg(shoulder, s.front[0], False)

    # 머리
    def turn(pts, angle=0.0, at=(0, 0)):
        c, v = cos(angle), sin(angle)
        pts = [(at[0] + x * c - y * v, at[1] + x * v + y * c) for x, y in pts]
        c, v = cos(s.tilt), sin(s.tilt)
        return [(s.head[0] + x * c - y * v, s.head[1] + x * v + y * c) for x, y in pts]

    def ellipse(x, y, rx, ry):
        return [(x + rx * cos(i * pi / 24), y + ry * sin(i * pi / 24)) for i in range(48)]
    skull = []
    for i in range(72):
        c, v = cos(i * pi / 36), sin(i * pi / 36)
        skull.append((5.45 * (-1 if c < 0 else 1) * abs(c) ** 0.86 * (1 + 0.05 * v),
                      4.55 * (-1 if v < 0 else 1) * abs(v) ** 0.9))
    shape.poly(turn(skull))
    back, flap = s.ears, None
    if kind == "cat":
        shape.poly(turn(soft_ear((-5.1, -1.0), (-4.6 - back * 0.9, -7.3 + back * 0.9), (-0.9, -4.1))))
        shape.poly(turn(soft_ear((1.2, -4.1), (4.5 - back * 0.9, -7.3 + back * 0.9), (5.1, -1.0))))
    elif kind == "fox":
        shape.poly(turn(soft_ear((1.5, -0.8), (7.2, 2.5), (0.6, 4.4))))
        shape.poly(turn(soft_ear((-5.2, -0.4), (-5.0 - back * 1.1, -7.8 + back), (-0.5, -3.9))))
        shape.poly(turn(soft_ear((0.9, -3.9), (4.7 - back * 1.1, -7.8 + back), (5.2, -0.4))))
    elif kind == "bunny":
        lie = 1.25 if move == "sleep" else back * 1.25
        for x, lean in ((-2.3, -0.12), (1.5, 0.12)):
            y0 = -6.6 + (0 if back else 0.5) + 1.35
            capsule = [(1.35 * cos(pi + i * pi / 12), y0 + 1.35 * sin(pi + i * pi / 12)) for i in range(13)]
            capsule += [(1.35 * cos(i * pi / 12), y0 + 4.7 + 1.35 * sin(i * pi / 12)) for i in range(13)]
            shape.poly(turn(capsule, lean - lie, (x, -2.4)))
    else:
        shape.poly(turn(ellipse(3.85, 1.95, 2.85, 2.25)))
        flap = turn(ellipse(-0.05, 2.6, 1.85, 3.5), 0.18 + back * 0.75, (-3.6, -2.6))
        shape.poly(flap)
    left, _, right, _ = shape.image.getbbox()
    # 먼 쪽 다리는 게이지 길이에는 넣지 않는다 (원본과 같음)
    if s.front[1]:
        shape.leg((shoulder[0] + 0.8, shoulder[1]), s.front[1], False, 0.92)
    if s.hind[1]:
        shape.leg((haunch[0] + 0.8, haunch[1]), s.hind[1], True, 0.92)
    line = shape.outline()
    if flap:
        ImageDraw.Draw(line).line([(x * scale, (y + TOP) * scale) for x, y in flap + flap[:2]],
                                  fill=255, width=max(1, round(1.3 * scale)), joint="curve")
    return line, left, right, s.head, s.tilt


def pose(tick, activity, sleeping):
    """0.2초 박자 → 동작과 단계."""
    if sleeping:
        return "sleep", tick // 8 % 6
    if activity == 2:
        return "run", tick // 1 % 8
    return ("walk", tick // 2 % 8) if activity else ("sit", tick // 4 % 12)


@lru_cache(maxsize=512)
def draw(kind, move, step, session, weekly, scale, bg, waiting=False, blinking=False, ground=True):
    """동물 한 마리의 PIL 그림. scale 은 한 칸의 화면 픽셀 수."""
    k = scale * SS
    line, x0, x1, head, tilt = outline(kind, move, step, k)
    main = session if session is not None else weekly
    left = 0 if waiting or main is None else max(0, min(100, main)) / 100
    sleeping = move == "sleep"
    body = INK if waiting or sleeping or main is None or main > 10 else BAD if main <= 5 else WARN
    faint = 0.55 if sleeping or body != INK else 0.38

    # 머리 쪽부터 남은 만큼 진하게, 나머지는 흐리게
    mask, edge = line.copy(), round(x1 - (x1 - x0) * left)
    if left < 1:
        part = (0, 0, mask.width if left == 0 else edge, mask.height)
        mask.paste(mask.crop(part).point(lambda v: round(v * faint)), part)
    image = Image.new("RGB", line.size, bg)
    image.paste(body, (0, 0, *line.size), mask)
    pen = ImageDraw.Draw(image)
    c, v = cos(tilt), sin(tilt)

    def spot(x, y, rx, ry, color):
        cx, cy = head[0] + x * c - y * v, head[1] + x * v + y * c + TOP
        pen.ellipse([(cx - rx) * k, (cy - ry) * k, (cx + rx) * k, (cy + ry) * k], fill=color)
    for x in (-1.0, 2.9):
        if sleeping or blinking:
            cx, cy = head[0] + x * c - 0.5 * v, head[1] + x * v + 0.5 * c + TOP
            pen.arc([(cx - 1) * k, (cy - 1) * k, (cx + 1) * k, (cy + 1) * k], 15, 165, fill=body, width=round(0.75 * k))
        else:
            spot(x, 0.7, 0.68, 0.95, body)
    spot(0.975, 2.3, 0.475, 0.35, body)
    if not waiting:
        spot(-2.5, 2.25, 0.75, 0.5, ACCENT)
        spot(4.0, 2.25, 0.75, 0.5, ACCENT)
        if ground and session is not None and weekly is not None:
            y0, y1 = (20.7 + TOP) * k, (22 + TOP) * k
            pen.rounded_rectangle([k, y0, 39 * k, y1], 0.65 * k, fill="#585960")
            n = 38 * max(0, min(100, weekly)) / 100
            if n > 0:
                color = BAD if weekly <= 5 else WARN if weekly <= 10 else ACCENT
                pen.rounded_rectangle([(39 - max(n, 1.3)) * k, y0, 39 * k, y1], 0.65 * k, fill=color)
    return image.resize((round(W * scale), round((H + TOP) * scale)), Image.LANCZOS)
