#!/usr/bin/env python3
"""Regenerate Pac-Man Manga launcher icons.

Original artwork drawn in code: a yellow wedge-mouth character eating a
trail of manga page panels on deep navy. Run from the project root; CI
runs this because launcher PNGs are binaries that may not ride a text
snapshot push.
"""
import math
import os
import random

from PIL import Image, ImageChops, ImageDraw

S = 4096  # supersample canvas
NAVY = (18, 23, 43, 255)
YELLOW = (255, 194, 28, 255)
YELLOW_D = (232, 160, 0, 255)
WHITE = (255, 255, 255, 255)
INK = (29, 36, 64, 255)


def draw_character(d, mono=False):
    k = S / 1024

    def p(x, y):
        return (x * k, y * k)

    body = WHITE if mono else YELLOW
    page = WHITE
    line = WHITE if mono else INK
    if not mono:
        d.ellipse([p(120, 760), p(620, 850)], fill=(0, 0, 0, 70))
    cx, cy, r = 370, 512, 265
    d.pieslice([p(cx - r, cy - r), p(cx + r, cy + r)], start=32, end=328, fill=body)
    if not mono:
        d.arc(
            [p(cx - r + 14, cy - r + 14), p(cx + r - 14, cy + r - 14)],
            start=55,
            end=150,
            fill=YELLOW_D,
            width=int(26 * k),
        )
    ex, ey, er = cx - 40, cy - 120, 34
    d.ellipse(
        [p(ex - er, ey - er), p(ex + er, ey + er)],
        fill=(0, 0, 0, 255) if mono else INK,
    )
    for px, py, w, h in [(700, 512, 150, 205), (838, 512, 118, 162), (940, 512, 88, 122)]:
        rect = [p(px - w / 2, py - h / 2), p(px + w / 2, py + h / 2)]
        d.rounded_rectangle(rect, radius=18 * k, fill=page, outline=line, width=int(13 * k))
        if not mono:
            lx0, lx1 = px - w / 2 + 24, px + w / 2 - 24
            d.line([p(lx0, py - h / 6), p(lx1, py - h / 6)], fill=INK, width=int(11 * k))
            d.line([p(lx0, py + h / 8), p(lx1 - 18, py + h / 8)], fill=INK, width=int(11 * k))
            d.rounded_rectangle(
                [p(lx0, py + h / 4), p(lx0 + 34, py + h / 2 - 24)],
                radius=8 * k,
                outline=YELLOW_D,
                width=int(10 * k),
            )
    d.ellipse([p(640 - 15, 512 - 15), p(640 + 15, 512 + 15)], fill=body)


def full_icon():
    img = Image.new("RGBA", (S, S), NAVY)
    overlay = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay, "RGBA")
    for i, a in enumerate(range(30, 0, -5)):
        rr = 1700 - i * 220
        d.ellipse([-rr, -rr, rr, rr], fill=(52, 66, 124, a))
    random.seed(7)
    for _ in range(34):
        x, y = random.uniform(0, S), random.uniform(0, S)
        r = random.uniform(3, 8) * (S / 1024)
        d.ellipse([x - r, y - r, x + r, y + r], fill=(255, 255, 255, 110))
    img.alpha_composite(overlay)
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw_character(ImageDraw.Draw(layer, "RGBA"))
    img.alpha_composite(layer)
    return img


def scaled(layer):
    small = layer.resize((int(S * 0.74), int(S * 0.74)), Image.LANCZOS)
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    img.alpha_composite(small, (int(S * 0.13), int(S * 0.13)))
    return img


def foreground():
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw_character(ImageDraw.Draw(layer, "RGBA"))
    return scaled(layer)


def monochrome():
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    draw_character(ImageDraw.Draw(layer, "RGBA"), mono=True)
    r, g, b, a = layer.split()
    black = ImageChops.multiply(ImageChops.invert(r), ImageChops.invert(g))
    black = ImageChops.multiply(black, ImageChops.invert(b))
    a = ImageChops.subtract(a, black.point(lambda v: 255 if v > 200 else 0))
    layer.putalpha(a)
    return scaled(layer)


def main():
    full = full_icon()
    os.makedirs("assets/icon", exist_ok=True)
    full.resize((1024, 1024), Image.LANCZOS).save("assets/icon/icon-1024.png")
    res = "android/app/src/main/res"
    os.makedirs(f"{res}/drawable", exist_ok=True)
    foreground().resize((1024, 1024), Image.LANCZOS).save(
        f"{res}/drawable/ic_launcher_foreground.png"
    )
    monochrome().resize((1024, 1024), Image.LANCZOS).save(
        f"{res}/drawable/ic_launcher_monochrome.png"
    )
    for name, size in [
        ("mdpi", 48),
        ("hdpi", 72),
        ("xhdpi", 96),
        ("xxhdpi", 144),
        ("xxxhdpi", 192),
    ]:
        os.makedirs(f"{res}/mipmap-{name}", exist_ok=True)
        img = full.resize((size, size), Image.LANCZOS)
        img.save(f"{res}/mipmap-{name}/ic_launcher.png")
        img.save(f"{res}/mipmap-{name}/ic_launcher_round.png")
    print("icons regenerated")


if __name__ == "__main__":
    main()
