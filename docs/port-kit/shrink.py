"""꾸러미의 그림을 256색으로 줄인다. 선과 단색이라 눈에 띄는 차이는 없다. shrink.py <폴더>"""
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from PIL import Image


def shrink(path):
    before = path.stat().st_size
    image = Image.open(path).convert("RGBA")
    image.quantize(256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE).save(path, optimize=True)
    return before, path.stat().st_size


if __name__ == "__main__":
    # 빛 번짐은 색이 부드럽게 바뀌어서, 장면은 비교용이라 그대로 둔다
    smooth = ("lamp", "candle", "mushroom", "fairy-lights", "scene", "room")
    files = [p for p in Path(sys.argv[1]).rglob("*.png") if not p.name.startswith(smooth)]
    with ProcessPoolExecutor(max_workers=6) as pool:
        sizes = list(pool.map(shrink, files, chunksize=8))
    print(f"{len(files)}장: {sum(a for a, _ in sizes) / 1e6:.0f}MB → {sum(b for _, b in sizes) / 1e6:.0f}MB")
