#!/usr/bin/env python3
"""Regenerate Pac-Man Manga launcher icons.

Original artwork drawn entirely in code: a glossy golden wedge-mouth
character eating three logo marks in a shrinking trail (blue Mihon
disc, red ri disc, magenta cat tile; glyphs drawn from code paths,
no external fonts) and glowing
dots over a deep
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


# ------------------------------------------------------------ Mihon disc
def _stroke(d, pts, width, fill):
    """Thick polyline with round joints/caps (pts in canvas pixels)."""
    d.line(pts, fill=fill, width=int(width), joint="curve")
    r = width / 2
    for x, y in (pts[0], pts[-1]):
        d.ellipse([x - r, y - r, x + r, y + r], fill=fill)


def draw_mi_glyph(size, color):
    """The hiragana mi glyph as filled code paths (no font needed).

    Drawn in a unit box, then scaled: top bar sweeping into a diagonal
    and a bottom-left loop, a curved right stroke, and the crossing
    band -- matching the Mihon mark Ahmed supplied.
    """
    glyph = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(glyph, "RGBA")

    def u(x, y):
        return (x * size, y * size)

    w = 0.105 * size
    # crossing band first (under the right stroke's top, over diagonal)
    # main stroke: top bar -> diagonal down-left into the loop
    _stroke(d, [u(0.315, 0.365), u(0.475, 0.345), u(0.545, 0.350),
                u(0.520, 0.420), u(0.445, 0.515), u(0.405, 0.545)], w, color)
    # bottom-left loop: tilted thick ring
    loop = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ld = ImageDraw.Draw(loop, "RGBA")
    ld.ellipse([u(0.200, 0.460), u(0.510, 0.740)], outline=color,
               width=int(w * 0.88))
    loop = loop.rotate(16, center=u(0.355, 0.600), resample=Image.BICUBIC)
    glyph.alpha_composite(loop)
    d = ImageDraw.Draw(glyph, "RGBA")
    # crossing band
    _stroke(d, [u(0.455, 0.535), u(0.715, 0.620)], w * 0.96, color)
    # right stroke: near-vertical, curving to a point at bottom-left
    _stroke(d, [u(0.645, 0.420), u(0.640, 0.555), u(0.600, 0.665),
                u(0.520, 0.725)], w, color)
    # flat caps like the printed mark (top bar left, right stroke top)
    d.rectangle([u(0.300, 0.310), u(0.360, 0.420)], fill=color)
    d.rectangle([u(0.592, 0.405), u(0.698, 0.470)], fill=color)
    # sharpen the top bar's right tip
    d.polygon([u(0.500, 0.300), u(0.575, 0.345), u(0.505, 0.405)], fill=color)
    return glyph


def draw_logo_disc(radius, mono=False, ring_stops=None, glyph_fn=None,
                   edge_color=(3, 44, 92, 255)):
    """Logo disc on its own canvas: colored ring, pale disc, dark glyph."""
    pad = 90
    size = int((radius * 2 + pad * 2) * K)
    disc = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    c = size / 2
    r = radius * K

    # independent soft shadow
    sh = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(sh).ellipse(
        [c - r, c - r + 20 * K, c + r, c + r + 20 * K], fill=(2, 4, 14, 160)
    )
    disc.alpha_composite(sh.filter(ImageFilter.GaussianBlur(18 * K)))

    if mono:
        body = Image.new("RGBA", (size, size), (255, 255, 255, 255))
        mask = Image.new("L", (size, size), 0)
        ImageDraw.Draw(mask).ellipse([c - r, c - r, c + r, c + r], fill=255)
        body.putalpha(mask)
        # punch the glyph out of the silhouette
        glyph = (glyph_fn or draw_mi_glyph)(int(r * 1.80), (255, 255, 255, 255))
        hole = Image.new("L", (size, size), 0)
        hole.paste(glyph.split()[3],
                   (int(c - glyph.width / 2), int(c - glyph.height / 2)))
        body.putalpha(ImageChops.subtract(body.split()[3], hole))
        disc.alpha_composite(body)
        return disc

    # blue ring: vertical gradient, bright top -> deep bottom
    ring = vertical_gradient(
        (size, size),
        ring_stops or [(0.0, (28, 128, 205, 255)), (0.45, (10, 98, 178, 255)),
                       (1.0, (4, 66, 138, 255))],
    )
    light = radial_gradient(
        (size, size), (512 - radius * 0.45, 512 - radius * 0.55), radius * 1.5,
        [(0.0, (150, 210, 255, 110)), (0.6, (120, 190, 255, 30)),
         (1.0, (120, 190, 255, 0))],
    )
    # radial_gradient works in the 1024 design space; rescale its output
    ring.alpha_composite(light.resize((size, size), Image.BICUBIC))
    ring_mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(ring_mask).ellipse([c - r, c - r, c + r, c + r], fill=255)
    ring.putalpha(ring_mask)
    disc.alpha_composite(ring)

    # pale inner disc with a gentle top-light gradient
    inner_r = r * 0.795
    inner = vertical_gradient(
        (size, size),
        [(0.0, (252, 254, 255, 255)), (0.65, (238, 246, 253, 255)),
         (1.0, (214, 230, 246, 255))],
    )
    inner_mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(inner_mask).ellipse(
        [c - inner_r, c - inner_r, c + inner_r, c + inner_r], fill=255
    )
    inner.putalpha(inner_mask)
    disc.alpha_composite(inner)

    # inner shadow where the ring meets the pale disc
    shade = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(shade).arc(
        [c - inner_r, c - inner_r, c + inner_r, c + inner_r],
        start=95, end=265, fill=(20, 60, 110, 90), width=int(10 * K),
    )
    shade = shade.filter(ImageFilter.GaussianBlur(7 * K))
    shade.putalpha(ImageChops.multiply(shade.split()[3], inner_mask))
    disc.alpha_composite(shade)

    # mi glyph, dark navy, centered in the pale disc
    glyph = (glyph_fn or draw_mi_glyph)(int(inner_r * 2.25), (8, 18, 34, 255))
    disc.alpha_composite(
        glyph, (int(c - glyph.width / 2), int(c - glyph.height / 2))
    )

    # gloss sweep across the top of the blue ring
    gloss = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    gd = ImageDraw.Draw(gloss)
    gd.arc([c - r + 14 * K, c - r + 14 * K, c + r - 14 * K, c + r - 14 * K],
           start=140, end=255, fill=(255, 255, 255, 130), width=int(13 * K))
    gloss = gloss.filter(ImageFilter.GaussianBlur(9 * K))
    ring_band = ImageChops.subtract(ring_mask, inner_mask)
    gloss.putalpha(ImageChops.multiply(gloss.split()[3], ring_band))
    disc.alpha_composite(gloss)

    # crisp outer edge
    d = ImageDraw.Draw(disc, "RGBA")
    d.ellipse([c - r + 2 * K, c - r + 2 * K, c + r - 2 * K, c + r - 2 * K],
              outline=edge_color, width=max(2, int(5 * K)))
    return disc


def draw_ri_glyph(size, color):
    """The kanji ri as filled code paths (no font needed)."""
    glyph = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(glyph, "RGBA")

    def u(x, y):
        return (x * size, y * size)

    d.rectangle([u(0.455, 0.265), u(0.545, 0.365)], fill=color)   # top tick
    d.rectangle([u(0.295, 0.345), u(0.705, 0.430)], fill=color)   # top bar
    d.polygon([u(0.355, 0.475), u(0.450, 0.455), u(0.505, 0.665),
               u(0.410, 0.685)], fill=color)                      # left stroke
    d.polygon([u(0.605, 0.455), u(0.695, 0.475), u(0.600, 0.700),
               u(0.505, 0.685)], fill=color)                      # right stroke
    d.rectangle([u(0.275, 0.680), u(0.725, 0.765)], fill=color)   # bottom bar
    return glyph


def draw_cat_tile(radius, mono=False):
    """Magenta cat mark: dark rounded tile, magenta border and cat."""
    pad = 90
    size = int((radius * 2 + pad * 2) * K)
    tile = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    c = size / 2
    r = radius * K
    corner = r * 0.34

    def cat_path(scale=1.0):
        # cat silhouette in tile units: ears, wide cheeks, flat base
        pts = []
        raw = [(0.16, 1.00), (0.24, 0.66), (0.31, 0.52), (0.34, 0.34),
               (0.385, 0.30), (0.44, 0.42), (0.56, 0.42), (0.615, 0.30),
               (0.66, 0.34), (0.69, 0.52), (0.76, 0.66), (0.84, 1.00)]
        for x, y in raw:
            pts.append((c + (x - 0.5) * 2 * r * scale,
                        c + (y - 0.5) * 2 * r * scale))
        return pts

    # independent soft shadow
    sh = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle(
        [c - r, c - r + 18 * K, c + r, c + r + 18 * K],
        radius=corner, fill=(2, 4, 14, 160))
    tile.alpha_composite(sh.filter(ImageFilter.GaussianBlur(16 * K)))

    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [c - r, c - r, c + r, c + r], radius=corner, fill=255)

    if mono:
        body = Image.new("RGBA", (size, size), (255, 255, 255, 255))
        body.putalpha(mask)
        hole = Image.new("L", (size, size), 0)
        ImageDraw.Draw(hole).polygon(cat_path(0.94), fill=255)
        body.putalpha(ImageChops.subtract(body.split()[3], hole))
        tile.alpha_composite(body)
        return tile

    # dark tile body with top light
    body = vertical_gradient(
        (size, size),
        [(0.0, (52, 52, 60, 255)), (0.55, (34, 34, 40, 255)),
         (1.0, (20, 20, 26, 255))])
    body.putalpha(mask)
    tile.alpha_composite(body)

    d = ImageDraw.Draw(tile, "RGBA")
    magenta = (198, 0, 150, 255)
    # cat silhouette, clipped to the tile
    cat = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    cat_grad = vertical_gradient(
        (size, size),
        [(0.0, (224, 16, 172, 255)), (1.0, (168, 0, 128, 255))])
    cat_mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(cat_mask).polygon(cat_path(), fill=255)
    cat_grad.putalpha(ImageChops.multiply(cat_mask, mask))
    tile.alpha_composite(cat_grad)
    d = ImageDraw.Draw(tile, "RGBA")
    # eyes (dark blobs) and nose
    for ex in (0.405, 0.595):
        cxp, cyp = c + (ex - 0.5) * 2 * r, c + 0.10 * r
        er = r * 0.115
        d.ellipse([cxp - er, cyp - er * 0.92, cxp + er, cyp + er * 0.92],
                  fill=(24, 24, 30, 255))
    nx, ny = c, c + 0.30 * r
    d.polygon([(nx - r * 0.11, ny - r * 0.07), (nx + r * 0.11, ny - r * 0.07),
               (nx, ny + r * 0.10)], fill=(24, 24, 30, 255))
    # magenta frame + gloss on its top edge
    d.rounded_rectangle([c - r + 3 * K, c - r + 3 * K, c + r - 3 * K,
                         c + r - 3 * K], radius=corner,
                        outline=magenta, width=max(2, int(9 * K)))
    gloss = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    ImageDraw.Draw(gloss).line(
        [(c - r + corner, c - r + 8 * K), (c + r - corner, c - r + 8 * K)],
        fill=(255, 170, 230, 140), width=int(7 * K))
    gloss = gloss.filter(ImageFilter.GaussianBlur(6 * K))
    gloss.putalpha(ImageChops.multiply(gloss.split()[3], mask))
    tile.alpha_composite(gloss)
    return tile



def paste_rotated(base, layer, center, angle):
    rotated = layer.rotate(angle, resample=Image.BICUBIC, expand=True)
    x = int(center[0] * K - rotated.width / 2)
    y = int(center[1] * K - rotated.height / 2)
    base.alpha_composite(rotated, (x, y))


def draw_trail(mono=False):
    layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    # Three logos in one eating trail, shrinking with distance.
    # Order: blue Mihon disc nearest/largest (the hero), red ri disc in
    # the middle, magenta cat tile farthest/smallest -- a blue -> red ->
    # magenta color run that stays distinct even at 48px.
    paste_rotated(layer, draw_cat_tile(46, mono), (940, 532), 5)
    paste_rotated(
        layer,
        draw_logo_disc(
            65, mono,
            ring_stops=[(0.0, (238, 64, 64, 255)), (0.45, (214, 28, 38, 255)),
                        (1.0, (164, 14, 28, 255))],
            glyph_fn=draw_ri_glyph,
            edge_color=(120, 8, 20, 255),
        ),
        (848, 472), 4,
    )
    paste_rotated(layer, draw_logo_disc(80, mono), (706, 512), -4)
    # glowing golden dot between mouth and the nearest logo
    d = ImageDraw.Draw(layer, "RGBA")
    for x, y, r in [(618, 512, 10)]:
        if not mono:
            glow = blurred_ellipse(
                (S, S), [p(x - r * 2.6, y - r * 2.6), p(x + r * 2.6, y + r * 2.6)],
                (255, 190, 40, 120), 16,
            )
            layer.alpha_composite(glow)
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
