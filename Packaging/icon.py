#!/usr/bin/env python3
"""Pomemo と同じ56pxの黒猫から、WhatGrew のアイコンと画面用のコマを作る。

使い方: python3 Packaging/icon.py  （Pillow が必要。生成物はコミット済み）
"""
from pathlib import Path

from PIL import Image, ImageDraw

SIDE = 56
INK, WHITE = (24, 24, 24, 255), (248, 248, 248, 255)
GRAY, SHADE, PALE = (127, 127, 127, 255), (199, 199, 199, 255), (238, 238, 238, 255)
BLUE, TILE = (5, 61, 240, 255), (38, 38, 38, 255)

MENU = """
....#.....#.......
....##...##.......
....#######...##..
....#######...#...
....#.###.#...#...
....#.###.#...#...
....#######..##...
.################.
.################.
..#............#..
..#........##..#..
..#........##..#..
..#.....##.##..#..
..#..##.##.##..#..
..#............#..
..##############..
""".split()


def canvas():
    image = Image.new("RGBA", (SIDE, SIDE))
    return image, ImageDraw.Draw(image)


def disk():
    image, _ = canvas()
    for y in range(SIDE):
        for x in range(SIDE):
            distance = ((x - 27.5) ** 2 + (y - 27) ** 2) ** 0.5
            if distance < 26.2:
                image.putpixel((x, y), WHITE if distance < 24.2 else GRAY)
    return image


def cat(eyes, shift, drop):
    image, draw = canvas()
    top = 14 + drop
    for x in (22, 34):
        draw.rectangle([x, top, x + 2, top], fill=INK)
        draw.rectangle([x, top + 1, x + 3, top + 3], fill=INK)
    draw.rectangle([22, top + 3, 37, top + 5], fill=INK)
    draw.rectangle([20, top + 6, 38, top + 14], fill=INK)
    draw.rectangle([21, top + 15, 37, 33], fill=INK)
    for x in (25, 32):
        if eyes == "open":
            draw.rectangle([x + 1 + shift, top + 7, x + 2 + shift, top + 10], fill=WHITE)
        elif eyes == "closed":
            draw.rectangle([x, top + 10, x + 3, top + 10], fill=WHITE)
        else:
            draw.point([(x, top + 10), (x + 3, top + 10)], fill=WHITE)
            draw.rectangle([x + 1, top + 9, x + 2, top + 9], fill=WHITE)
    draw.rectangle([42, 19, 44, 31], fill=INK)
    draw.rectangle([40, 29, 43, 31], fill=INK)
    draw.rectangle([43, 17, 46, 20], fill=INK)
    return image


def box(feet):
    image, draw = canvas()
    draw.rectangle([9, 31, 46, 53], fill=GRAY)
    draw.rectangle([11, 37, 44, 51], fill=WHITE)
    draw.rectangle([11, 50, 44, 51], fill=SHADE)
    draw.rectangle([7, 31, 48, 36], fill=GRAY)
    draw.rectangle([9, 33, 46, 34], fill=WHITE)
    draw.rectangle([11, 37, 44, 37], fill=PALE)
    for index, height in enumerate((3, 6, 10)):
        x = 18 + index * 7
        draw.rectangle([x, 49 - height, x + 4, 48], fill=BLUE)
    for x in (19, 33) if feet else ():
        draw.rectangle([x, 29, x + 5, 33], fill=INK)
        draw.rectangle([x + 1, 34, x + 4, 34], fill=INK)
    return image


def scene(eyes="open", shift=0, drop=0):
    image = disk()
    image.alpha_composite(cat(eyes, shift, drop))
    image.alpha_composite(box(eyes != "closed"))
    return image


def icon():
    # 台座の位置・角丸・色も Pomemo の標準アイコンに合わせる。
    large = Image.new("RGBA", (4096, 4096))
    ImageDraw.Draw(large).rounded_rectangle([368, 368, 3727, 3727], 760, fill=TILE)
    image = large.resize((1024, 1024), Image.Resampling.LANCZOS)
    image.alpha_composite(scene().resize((728, 728), Image.Resampling.NEAREST), (148, 148))
    return image


def menu(filled):
    image = Image.new("RGBA", (18, 18))
    for y, row in enumerate(MENU):
        for x, mark in enumerate(row):
            inside = filled and 8 < y < 15 and 2 < x < 15
            if (mark == "#") != inside:
                image.putpixel((x, y + 1), (0, 0, 0, 255))
    return image


def strip(frames):
    side = frames[0].width
    image = Image.new("RGBA", (side * len(frames), side))
    for index, frame in enumerate(frames):
        image.paste(frame, (index * side, 0))
    return image


if __name__ == "__main__":
    root = Path(__file__).resolve().parent.parent
    sprites = root / "Sources/WhatGrew/sprites"
    sprites.mkdir(exist_ok=True)
    icon().save(root / "Packaging/AppIcon.png")
    # 並びは BoxCat.Pose と対応: 待機・左を見る・右を見る・眠る・満足
    poses = [scene(), scene(shift=-2), scene(shift=2), scene("closed", drop=3), scene("happy", drop=-2)]
    strip(poses).save(sprites / "BoxCat.png")
    strip([menu(False), menu(True)]).save(sprites / "MenuCat.png")
