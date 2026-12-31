#!/usr/bin/env python3
"""Regenerate Pac-Man Manga launcher icons.

Original artwork drawn entirely in code: a glossy golden wedge-mouth
character eating a trail of manga pages and glowing dots over a deep
navy radial backdrop. Rendered at 4x supersampling with PIL gradients,
blurred shadows/glows and glass highlights so CI reproduces exactly the
same professional icon. Run from the project root; CI runs this because
launcher PNGs are binaries that may not ride a text snapshot push.
"""
import math
import os
import random

from PIL import Image, ImageChops, ImageDraw, ImageFilter

S = 4096  # supersample canvas (4x of the 1024 design space)
K = S / 1024.0


def p(x, y):
    return (x * K, y * K)


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(4))


def vertical_gradient(size, stops):
    """stops: list of (position 0..1, RGBA). Returns RGBA image."""
    w, h = size
    strip = Image.new("RGBA", (1, 512))
    px = strip.load()
    for y in range(512):
        t = y / 511
        for i in range(len(stops) - 1):
            p0, c0 = stops[i]
            p1, c1 = stops[i + 1]
            if p0 <= t <= p1:
                px[0, y] = lerp(c0, c1, (t - p0) / max(p1 - p0, 1e-6))
                break
        else:
            px[0, y] = stops[-1][1]
    return strip.resize((w, h), Image.BILINEAR)


def radial_gradient(size, center, radius, stops):
    """Smooth radial gradient built small, then upscaled + blurred."""
    n = 512
    img = Image.new("RGBA", (n, n), stops[-1][1])
    d = ImageDraw.Draw(img)
    cx, cy = center[0] / 1024 * n, center[1] / 1024 * n
    r = radius / 1024 * n
    steps = 90
    for i in range(steps, -1, -1):
        t = i / steps
        for j in range(len(stops) - 1):
            p0, c0 = stops[j]
            p1, c1 = stops[j + 1]
            if p0 <= t <= p1:
                color = lerp(c0, c1, (t - p0) / max(p1 - p0, 1e-6))
                break
        else:
            color = stops[-1][1]
        rr = r * t
        d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], fill=color)
    img = img.resize(size, Image.BICUBIC).filter(ImageFilter.GaussianBlur(6 * K))
    return img


def blurred_ellipse(size, box, color, blur):
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(layer).ellipse(box, fill=color)
    return layer.filter(ImageFilter.GaussianBlur(blur * K))


# ---------------------------------------------------------------- character
CX, CY, R = 352, 512, 262
MOUTH = 31  # half-angle of the wedge, degrees


def character_mask():
    mask = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(mask)
    d.pieslice(
        [p(CX - R, CY - R), p(CX + R, CY + R)],
        start=MOUTH,
        end=360 - MOUTH,
        fill=255,
    )
    return mask


def draw_character(mono=False):
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    mask = character_mask()

    if mono:
        body = Image.new("RGBA", (S, S), (255, 255, 255, 255))
        body.putalpha(mask)
        layer.alpha_composite(body)
        return layer

    # soft drop shadow under the body
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).pieslice(
        [p(CX - R, CY - R + 26), p(CX + R, CY + R + 26)],
        start=MOUTH,
        end=360 - MOUTH,
        fill=(2, 4, 14, 150),
    )
    layer.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(26 * K)))

    # golden body: bright lemon top -> rich amber bottom
    body = vertical_gradient(
        (S, S),
        [
            (0.0, (255, 226, 92, 255)),
            (0.32, (255, 199, 38, 255)),
            (0.68, (255, 168, 12, 255)),
            (1.0, (240, 128, 4, 255)),
        ],
    )
    # radial light from upper-left for spherical volume
    light = radial_gradient(
        (S, S),
        (CX - 95, CY - 130),
        430,
        [(0.0, (255, 248, 190, 150)), (0.55, (255, 230, 130, 45)), (1.0, (255, 230, 130, 0))],
    )
    body.alpha_composite(light)
    # warm bounce / ambient occlusion at the bottom
    ao = radial_gradient(
        (S, S),
        (CX + 30, CY + R + 60),
        420,
        [(0.0, (146, 64, 0, 130)), (0.6, (146, 64, 0, 40)), (1.0, (146, 64, 0, 0))],
    )
    body.alpha_composite(ao)
    body.putalpha(mask)
    layer.alpha_composite(body)

    d = ImageDraw.Draw(layer, "RGBA")

    # inner rim light along the top-left edge
    rim = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rim)
    inset = 19
    rd.arc(
        [p(CX - R + inset, CY - R + inset), p(CX + R - inset, CY + R - inset)],
        start=118,
        end=262,
        fill=(255, 252, 214, 125),
        width=int(9 * K),
    )
    rim = rim.filter(ImageFilter.GaussianBlur(8 * K))
    rim.putalpha(ImageChops.multiply(rim.split()[3], mask))
    layer.alpha_composite(rim)

    # darker amber crescent along the lower edge (form shadow)
    crescent = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    cd = ImageDraw.Draw(crescent)
    cd.arc(
        [p(CX - R + 20, CY - R + 20), p(CX + R - 20, CY + R - 20)],
        start=18,
        end=140,
        fill=(196, 96, 2, 120),
        width=int(34 * K),
    )
    crescent = crescent.filter(ImageFilter.GaussianBlur(14 * K))
    crescent.putalpha(ImageChops.multiply(crescent.split()[3], mask))
    layer.alpha_composite(crescent)

    # glass gloss: soft tilted highlight upper-left
    gloss = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(gloss)
    gd.ellipse([p(CX - 185, CY - 228), p(CX + 35, CY - 92)], fill=(255, 255, 255, 78))
    gloss = gloss.rotate(18, center=p(CX - 75, CY - 160), resample=Image.BICUBIC)
    gloss = gloss.filter(ImageFilter.GaussianBlur(20 * K))
    gloss.putalpha(ImageChops.multiply(gloss.split()[3], mask))
    layer.alpha_composite(gloss)

    # mouth interior shading: warm shadow inside the wedge walls
    mouth = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    md = ImageDraw.Draw(mouth)
    tip = p(CX + 6, CY)
    for ang in (MOUTH, -MOUTH):
        x = CX + R * math.cos(math.radians(ang))
        y = CY + R * math.sin(math.radians(ang))
        md.line([tip, p(x, y)], fill=(176, 84, 0, 160), width=int(13 * K))
    mouth = mouth.filter(ImageFilter.GaussianBlur(6 * K))
    layer.alpha_composite(mouth)

    # expressive eye with catchlights
    ex, ey, er = CX - 42, CY - 118, 37
    d.ellipse([p(ex - er, ey - er), p(ex + er, ey + er)], fill=(24, 28, 52, 255))
    d.ellipse(
        [p(ex - er + 7, ey - er + 5), p(ex + er - 7, ey + er - 12)],
        fill=(38, 44, 78, 255),
    )
    d.ellipse([p(ex - 17, ey - 24), p(ex + 5, ey - 2)], fill=(255, 255, 255, 255))
    d.ellipse([p(ex + 9, ey + 8), p(ex + 21, ey + 20)], fill=(255, 240, 190, 230))
    return layer


# ------------------------------------------------------------------- pages
def draw_page(w, h, variant=0, mono=False):
    """One manga page on its own canvas (design units, 4x inside)."""
    pad = 90
    cw, ch = int((w + pad * 2) * K), int((h + pad * 2) * K)
    page = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))

    def q(x, y):
        return ((x + pad) * K, (y + pad) * K)

    radius = 20
    # shadow
    sh = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle(
        [q(4, 16), q(w + 4, h + 16)], radius=radius * K, fill=(2, 4, 14, 150)
    )
    page.alpha_composite(sh.filter(ImageFilter.GaussianBlur(16 * K)))

    if mono:
        d = ImageDraw.Draw(page, "RGBA")
        d.rounded_rectangle(
            [q(0, 0), q(w, h)], radius=radius * K,
            fill=(255, 255, 255, 255),
        )
        return page

    # paper with a gentle top-light gradient
    paper = vertical_gradient(
        (cw, ch),
        [(0.0, (255, 255, 252, 255)), (0.6, (246, 247, 250, 255)), (1.0, (226, 231, 240, 255))],
    )
    mask = Image.new("L", (cw, ch), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [q(0, 0), q(w, h)], radius=radius * K, fill=255
    )
    paper.putalpha(mask)
    page.alpha_composite(paper)

    d = ImageDraw.Draw(page, "RGBA")
    ink = (35, 42, 72, 255)
    soft_ink = (90, 100, 130, 255)
    m = 20  # inner margin
    # manga panels: one wide panel on top, two below
    panels = [
        (m, m, w - m, h * 0.46),
        (m, h * 0.52, w * 0.56, h - m),
        (w * 0.62, h * 0.52, w - m, h - m),
    ]
    for idx, (x0, y0, x1, y1) in enumerate(panels):
        d.rounded_rectangle(
            [q(x0, y0), q(x1, y1)], radius=9 * K,
            outline=ink, width=max(2, int(7 * K)),
        )
        if idx == 0:
            # speed lines + a golden burst in the hero panel
            lines = 5 if w >= 140 else 3
            for i in range(lines):
                yy = y0 + 16 + i * ((y1 - y0 - 32) / max(lines - 1, 1))
                d.line(
                    [q(x0 + 14, yy), q(x1 - 52 - (i % 2) * 26, yy)],
                    fill=soft_ink, width=max(2, int(6 * K)),
                )
            bx, by, br = x1 - 34, (y0 + y1) / 2, 21
            pts = []
            for i in range(16):
                ang = i * math.pi / 8
                rr = br if i % 2 == 0 else br * 0.48
                pts.append(q(bx + rr * math.cos(ang), by + rr * math.sin(ang)))
            d.polygon(pts, fill=(255, 176, 20, 255), outline=(214, 120, 0, 255))
        elif idx == 1:
            # halftone dots
            grid = 4 if w >= 140 else 3
            for row in range(grid):
                for col in range(grid):
                    cx = x0 + 18 + col * ((x1 - x0 - 36) / (grid - 1))
                    cy = y0 + 18 + row * ((y1 - y0 - 36) / (grid - 1))
                    r = 4.6 if w >= 140 else 5.6
                    d.ellipse([q(cx - r, cy - r), q(cx + r, cy + r)], fill=soft_ink)
        else:
            # speech bubble lines
            for i in range(3 if w >= 140 else 2):
                yy = y0 + 20 + i * 20
                d.line(
                    [q(x0 + 13, yy), q(x1 - 13 - i * 12, yy)],
                    fill=ink, width=max(2, int(6 * K)),
                )

    # page curl shading on the right edge + folded corner
    curl = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
    cd = ImageDraw.Draw(curl)
    cd.rectangle([q(w - 26, 0), q(w, h)], fill=(120, 132, 165, 70))
    curl = curl.filter(ImageFilter.GaussianBlur(10 * K))
    curl.putalpha(ImageChops.multiply(curl.split()[3], mask))
    page.alpha_composite(curl)
    d = ImageDraw.Draw(page, "RGBA")
    fold = 34
    d.polygon(
        [q(w - fold, h), q(w, h - fold), q(w - fold, h - fold)],
        fill=(205, 213, 228, 255),
    )
    d.line([q(w - fold, h), q(w, h - fold)], fill=(150, 160, 185, 255), width=max(2, int(4 * K)))
    # crisp border
    d.rounded_rectangle(
        [q(2, 2), q(w - 2, h - 2)], radius=radius * K,
        outline=(28, 34, 60, 255), width=max(2, int(7 * K)),
    )
    return page


def paste_rotated(base, layer, center, angle):
    rotated = layer.rotate(angle, resample=Image.BICUBIC, expand=True)
    x = int(center[0] * K - rotated.width / 2)
    y = int(center[1] * K - rotated.height / 2)
    base.alpha_composite(rotated, (x, y))


def draw_trail(mono=False):
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    # pages shrink into the distance along the eating path
    paste_rotated(layer, draw_page(118, 160, 1, mono), (884, 500), 5)
    paste_rotated(layer, draw_page(158, 214, 0, mono), (724, 512), -4)
    # glowing golden dots between mouth and pages
    d = ImageDraw.Draw(layer, "RGBA")
    for x, y, r in [(630, 512, 16), (814, 512, 8)]:
        if not mono:
            glow = blurred_ellipse(
                (S, S), [p(x - r * 2.6, y - r * 2.6), p(x + r * 2.6, y + r * 2.6)],
                (255, 190, 40, 120), 18,
            )
            layer.alpha_composite(glow)
            d = ImageDraw.Draw(layer, "RGBA")
            dot = vertical_gradient(
                (S, S),
                [(0.0, (255, 232, 130, 255)), (1.0, (245, 150, 6, 255))],
            )
            dm = Image.new("L", (S, S), 0)
            ImageDraw.Draw(dm).ellipse([p(x - r, y - r), p(x + r, y + r)], fill=255)
            dot.putalpha(dm)
            layer.alpha_composite(dot)
            d = ImageDraw.Draw(layer, "RGBA")
            d.ellipse(
                [p(x - r * 0.55, y - r * 0.75), p(x - r * 0.05, y - r * 0.25)],
                fill=(255, 255, 255, 200),
            )
        else:
            d.ellipse([p(x - r, y - r), p(x + r, y + r)], fill=(255, 255, 255, 255))
    return layer


# --------------------------------------------------------------- background
def background():
    img = radial_gradient(
        (S, S),
        (400, 470),
        980,
        [
            (0.0, (46, 58, 108, 255)),
            (0.45, (28, 36, 74, 255)),
            (0.78, (17, 22, 46, 255)),
            (1.0, (10, 13, 30, 255)),
        ],
    )
    # warm halo behind the character
    halo = radial_gradient(
        (S, S),
        (CX, CY),
        470,
        [(0.0, (255, 176, 32, 66)), (0.6, (255, 150, 20, 26)), (1.0, (255, 150, 20, 0))],
    )
    img.alpha_composite(halo)
    # stars / particles, deterministic
    stars = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(stars, "RGBA")
    random.seed(11)
    for _ in range(70):
        x, y = random.uniform(20, 1004), random.uniform(20, 1004)
        r = random.uniform(1.6, 4.2)
        a = random.randint(50, 170)
        d.ellipse([p(x - r, y - r), p(x + r, y + r)], fill=(220, 230, 255, a))
    for x, y, r in [(150, 150, 17), (905, 190, 14), (830, 830, 15), (180, 865, 12)]:
        pts = []
        for i in range(8):
            ang = i * math.pi / 4
            rr = r if i % 2 == 0 else r * 0.32
            pts.append(p(x + rr * math.cos(ang), y + rr * math.sin(ang)))
        d.polygon(pts, fill=(255, 236, 180, 210))
    img.alpha_composite(stars.filter(ImageFilter.GaussianBlur(1.2 * K)))
    # vignette
    vig = radial_gradient(
        (S, S),
        (512, 512),
        760,
        [(0.0, (0, 0, 0, 0)), (0.72, (0, 0, 0, 0)), (1.0, (0, 0, 8, 120))],
    )
    img.alpha_composite(vig)
    return img


def foreground_layer(mono=False):
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    layer.alpha_composite(draw_trail(mono))
    layer.alpha_composite(draw_character(mono))
    if mono:
        # punch the eye out of the silhouette
        ex, ey, er = CX - 42, CY - 118, 37
        alpha = layer.split()[3]
        hole = Image.new("L", (S, S), 0)
        ImageDraw.Draw(hole).ellipse(
            [p(ex - er, ey - er), p(ex + er, ey + er)], fill=255
        )
        layer.putalpha(ImageChops.subtract(alpha, hole))
    return layer


def full_icon():
    img = background()
    img.alpha_composite(foreground_layer())
    return img


def scaled(layer, factor=0.72):
    """Shrink into the adaptive-icon safe zone, centered."""
    size = int(S * factor)
    small = layer.resize((size, size), Image.LANCZOS)
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    off = (S - size) // 2
    img.alpha_composite(small, (off, off))
    return img


def main():
    full = full_icon()
    os.makedirs("assets/icon", exist_ok=True)
    full.resize((1024, 1024), Image.LANCZOS).save("assets/icon/icon-1024.png")
    res = "android/app/src/main/res"
    os.makedirs(f"{res}/drawable", exist_ok=True)
    background().resize((1024, 1024), Image.LANCZOS).save(
        f"{res}/drawable/ic_launcher_background.png"
    )
    scaled(foreground_layer()).resize((1024, 1024), Image.LANCZOS).save(
        f"{res}/drawable/ic_launcher_foreground.png"
    )
    scaled(foreground_layer(mono=True)).resize((1024, 1024), Image.LANCZOS).save(
        f"{res}/drawable/ic_launcher_monochrome.png"
    )
    # round legacy icon: circular crop with transparent corners
    round_mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(round_mask).ellipse([0, 0, S, S], fill=255)
    round_icon = full.copy()
    round_icon.putalpha(round_mask)
    for name, size in [
        ("mdpi", 48),
        ("hdpi", 72),
        ("xhdpi", 96),
        ("xxhdpi", 144),
        ("xxxhdpi", 192),
    ]:
        os.makedirs(f"{res}/mipmap-{name}", exist_ok=True)
        full.resize((size, size), Image.LANCZOS).save(
            f"{res}/mipmap-{name}/ic_launcher.png"
        )
        round_icon.resize((size, size), Image.LANCZOS).save(
            f"{res}/mipmap-{name}/ic_launcher_round.png"
        )
    print("icons regenerated")


if __name__ == "__main__":
    main()
