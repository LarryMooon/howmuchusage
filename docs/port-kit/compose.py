"""포팅 꾸러미만으로 고양이 집을 그려 보는 예제. Pillow 만 있으면 어디서나 돈다.

    python compose.py <꾸러미 폴더>            # 장면을 조립해 원본과 비교
    python compose.py <꾸러미 폴더> out.png    # dark-line 의 첫 장면을 그림으로 저장

옮길 때 필요한 계산은 cell(), matrix(), paste() 셋뿐이다.
"""
import json
import sys
from math import cos, sin
from pathlib import Path

from PIL import Image, ImageChops, ImageStat


class Kit:
    def __init__(self, folder, look="dark-line"):
        self.root = Path(folder)
        self.data = json.loads((self.root / "kit.json").read_text("utf-8"))
        self.look = look
        self.k = self.data["room"]["pixelsPerPoint"]
        self.images = {}

    def image(self, name):
        if name not in self.images:
            self.images[name] = Image.open(self.root / self.look / name).convert("RGBA")
        return self.images[name]

    def cell(self, sheet, act, moment):
        """동작 한 순간의 그림. moment 는 0 … count-1."""
        info, act = self.data["sheet"], self.data["aliases"].get(act, act)
        w, h = info["kitten" if sheet.endswith("-kitten.png") else "adult"]["cellPixels"]
        frames = self.data["acts"][act]
        n, columns = frames["first"] + moment % frames["count"], info["columns"]
        x, y = n % columns * w, n // columns * h
        return self.image(sheet).crop((x, y, x + w, y + h))

    def matrix(self, x, y, size, face=1.0, lift=0.0, turn=0.0):
        """고양이 그림을 방에 놓는 행렬 (a, b, c, d, tx, ty).

        (x, y) 는 발이 닿는 곳, face 는 오른쪽 1, 왼쪽 -1 (돌아설 때 그 사이 값, 너비는 0.28 밑으로 안 준다),
        turn 은 라디안. 점은 x' = a*x + c*y + tx, y' = b*x + d*y + ty 로 옮겨진다.
        """
        foot, up = self.data["sheet"]["foot"], self.data["sheet"]["turnsAroundAboveFoot"]
        sx = (-1 if face < 0 else 1) * max(0.28, abs(face)) * size
        c, s = cos(turn), sin(turn)
        # 발을 원점으로 → 발 위 up 만큼을 중심으로 돌리고 → 크기와 방향 → 제자리로
        px, py = -foot[0], -foot[1] + up
        return (sx * c, size * s, -sx * s, size * c,
                sx * (c * px - s * py) + x, size * (s * px + c * py - up) + y - lift)

    def paste(self, canvas, image, frame, matrix, alpha=1.0):
        """image 가 frame (왼쪽, 위, 너비, 높이) 자리에 있다고 보고 matrix 로 옮겨 얹는다."""
        a, b, c, d, tx, ty = matrix
        det = a * d - b * c
        if abs(det) < 1e-9 or alpha <= 0:
            return canvas
        # 화면 픽셀 → 방 → 그림 속 픽셀
        ux, uy = image.width / frame[2], image.height / frame[3]
        ia, ic, ib, id_ = d / det, -c / det, -b / det, a / det
        k = self.k

        def row(p, q, start, unit):
            return p / k * unit, q / k * unit, ((-tx) * p + (-ty) * q - start) * unit
        coefficients = (*row(ia, ic, frame[0], ux), *row(ib, id_, frame[1], uy))
        # 투명한 가장자리에 검은 테가 생기지 않게 미리 곱해서 옮긴다
        moved = image.convert("RGBa").transform(canvas.size, Image.AFFINE, coefficients, Image.BICUBIC).convert("RGBA")
        if alpha < 1:
            moved.putalpha(moved.getchannel("A").point(lambda v: round(v * alpha)))
        return Image.alpha_composite(canvas, moved)

    def compose(self, scene):
        room = self.image("room.png").copy()
        for item in scene["items"]:
            if "cat" in item:
                cat = item["cat"]
                image, frame = self.cell(cat["sheet"], cat["act"], cat["moment"]), self.data["sheet"]["cellUnits"]
            else:
                image, frame = self.image(item["piece"] + ".png"), item["frame"]
            room = self.paste(room, image, frame, item["matrix"], item["alpha"])
        return room


def check(folder):
    worst = 0.0
    for look in json.loads((Path(folder) / "kit.json").read_text("utf-8"))["looks"]:
        kit = Kit(folder, look)
        for n in range(3):
            scene = json.loads((kit.root / look / f"scene-{n}.json").read_text("utf-8"))
            for item in scene["items"]:  # matrix() 가 원본의 행렬과 같은지
                cat = item.get("cat")
                if cat:
                    size = kit.data["sheet"]["kitten" if "-kitten" in cat["sheet"] else "adult"]["size"]
                    face = (1 if item["matrix"][0] * cos(cat["rotation"]) >= 0 else -1) * abs(item["matrix"][0] / cos(cat["rotation"])) / size
                    mine = kit.matrix(cat["x"], cat["y"], size, face, cat["lift"], cat["rotation"])
                    assert all(abs(a - b) < 0.02 for a, b in zip(mine, item["matrix"])), (look, n, cat, mine, item["matrix"])
            mine, original = kit.compose(scene).convert("RGB"), kit.image(f"scene-{n}.png").convert("RGB")
            difference = ImageChops.difference(mine, original)
            mean = sum(ImageStat.Stat(difference).mean) / 3
            worst = max(worst, mean)
            print(f"{look} 장면 {n}: 평균 차이 {mean:.2f} / 255")
    print("좋음: 꾸러미만으로 원본과 같은 그림이 나온다" if worst < 1.5 else "다름: 위 장면을 확인해야 한다")
    return worst < 1.5


if __name__ == "__main__":
    if len(sys.argv) > 2:
        kit = Kit(sys.argv[1])
        kit.compose(json.loads((kit.root / kit.look / "scene-0.json").read_text("utf-8"))).save(sys.argv[2])
    else:
        sys.exit(0 if check(sys.argv[1] if len(sys.argv) > 1 else ".") else 1)
