"""Draws the app icon: one black pill on a light squircle. Run from this folder, then see the
iconutil lines at the bottom for the .icns."""
from PIL import Image, ImageDraw, ImageFilter, ImageChops
import math

S = 4
W = 1024 * S


def sc(v):
    return int(v * S)


def squircle(size, n=5.0):
    m = Image.new('L', (W, W), 0)
    r, c = size / 2 * S, W / 2
    pts = []
    for i in range(720):
        t = 2 * math.pi * i / 720
        ct, st = math.cos(t), math.sin(t)
        pts.append((c + r * math.copysign(abs(ct) ** (2 / n), ct), c + r * math.copysign(abs(st) ** (2 / n), st)))
    ImageDraw.Draw(m).polygon(pts, fill=255)
    return m


def pill(x0, y0, x1, y1):
    m = Image.new('L', (W, W), 0)
    ImageDraw.Draw(m).rounded_rectangle([sc(x0), sc(y0), sc(x1), sc(y1)], radius=sc((y1 - y0) / 2), fill=255)
    return m


def paint(base, color, mask, alpha=1.0):
    return Image.composite(Image.new('RGB', (W, W), color), base, mask.point(lambda v: int(v * alpha)))


sq = squircle(824)

# Light face, a touch brighter at the top.
face = Image.linear_gradient('L').resize((W, W)).transpose(Image.FLIP_TOP_BOTTOM)
img = Image.composite(Image.new('RGB', (W, W), (252, 252, 254)), Image.new('RGB', (W, W), (232, 232, 238)), face)

# The pill: a soft shadow below it, then the ink, then a faint sheen along its top edge.
p = pill(262, 424, 762, 600)
shadow = ImageChops.offset(p.filter(ImageFilter.GaussianBlur(sc(14))), 0, sc(12))
img = paint(img, (20, 20, 40), shadow, 0.28)
img = paint(img, (11, 11, 15), p)
sheen = ImageChops.subtract(p, ImageChops.offset(p, 0, sc(5))).filter(ImageFilter.GaussianBlur(sc(1.5)))
img = paint(img, (90, 90, 105), sheen, 0.7)

out = img.convert('RGBA')
out.putalpha(sq)
under = Image.new('RGBA', (W, W), (0, 0, 0, 0))
sm = ImageChops.offset(sq.filter(ImageFilter.GaussianBlur(sc(14))), 0, sc(10)).point(lambda v: int(v * 0.35))
under.paste((0, 0, 0, 255), (0, 0), sm)
Image.alpha_composite(under, out).resize((1024, 1024), Image.LANCZOS).save('AppIcon-1024.png')

# Then:  mkdir AppIcon.iconset, make each size with sips, and
#        iconutil -c icns AppIcon.iconset -o ../../Cutout/AppIcon.icns
