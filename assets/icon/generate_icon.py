"""noun Manga icon: original faceless white silhouette head in profile
on black (inspired by Ahmed's reference, redrawn simplified/geometric).
Generates launcher mipmaps, adaptive foreground/background/monochrome,
and the 1024 preview. Run: python3 assets/icon/generate_icon.py
"""
import math
import os

from PIL import Image, ImageDraw

S = 1024


def silhouette(draw, scale=1.0, ox=0, oy=0, color=(255, 255, 255, 255)):
    def P(x, y):
        return (ox + x * S / 100 * scale, oy + y * S / 100 * scale)

    pts = [P(38, 88), P(40, 66), P(30, 62), P(31, 50), P(34, 40)]
    for a in range(180, 421, 4):  # hood dome arc over the top
        rad = math.radians(a)
        pts.append(P(62 + 27 * math.cos(rad), 42 + 30 * math.sin(rad)))
    pts += [P(80, 88)]
    draw.polygon(pts, fill=color)
    draw.polygon([P(52, 88), P(62, 62), P(70, 88)],
                 fill=(217, 217, 217, 255))
    for i in range(4):  # jaw hatching
        draw.line([P(44 + i * 4, 64 + i * 2), P(56 + i * 4, 58 + i * 2)],
                  fill=(154, 154, 154, 255), width=max(2, int(S * 0.006)))


def icon(size, round_=False):
    img = Image.new("RGBA", (S, S), (0, 0, 0, 255))
    d = ImageDraw.Draw(img)
    for x, y, r in [(18, 16, 1.6), (84, 12, 1.2), (90, 34, 1.0),
                    (12, 78, 1.1)]:
        d.ellipse([x * S / 100 - r * S / 100, y * S / 100 - r * S / 100,
                   x * S / 100 + r * S / 100, y * S / 100 + r * S / 100],
                  fill=(255, 255, 255, 190))
    silhouette(d)
    if round_:
        mask = Image.new("L", (S, S), 0)
        ImageDraw.Draw(mask).ellipse([0, 0, S, S], fill=255)
        out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        out.paste(img, (0, 0), mask)
        img = out
    return img.resize((size, size), Image.LANCZOS)


def main():
    root = os.path.join(os.path.dirname(__file__), "..", "..")
    os.makedirs(os.path.join(root, "assets/icon"), exist_ok=True)
    icon(1024).save(os.path.join(root, "assets/icon/icon-1024.png"))
    sizes = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144,
             "xxxhdpi": 192}
    for density, size in sizes.items():
        folder = os.path.join(
            root, f"android/app/src/main/res/mipmap-{density}")
        os.makedirs(folder, exist_ok=True)
        icon(size).save(os.path.join(folder, "ic_launcher.png"))
        icon(size, round_=True).save(
            os.path.join(folder, "ic_launcher_round.png"))
    drawable = os.path.join(root, "android/app/src/main/res/drawable")
    os.makedirs(drawable, exist_ok=True)
    Image.new("RGBA", (S, S), (0, 0, 0, 255)).save(
        os.path.join(drawable, "ic_launcher_background.png"))
    fg = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    silhouette(ImageDraw.Draw(fg), scale=0.72, ox=S * 0.14, oy=S * 0.14)
    fg.save(os.path.join(drawable, "ic_launcher_foreground.png"))
    mono = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    silhouette(ImageDraw.Draw(mono), scale=0.72, ox=S * 0.14, oy=S * 0.14)
    mono.save(os.path.join(drawable, "ic_launcher_monochrome.png"))
    print("noun icon generated")


if __name__ == "__main__":
    main()
