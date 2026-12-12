#!/usr/bin/env python3
"""Builds foliage card textures (RGBA) from the CC0 ambientCG Leaf001 photo:
leaf_cluster.png (broadleaf twig with leaves) and pine_branch.png (needle branch).
Needs Pillow: pip install pillow"""
import math, os, random
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', 'assets', 'src', 'ambientcg', 'Leaf001_1K-JPG')
OUT = os.path.join(HERE, '..', 'assets', 'textures')
rnd = random.Random(7)


def leaves():
    col = Image.open(os.path.join(SRC, 'Leaf001_1K-JPG_Color.jpg')).convert('RGB')
    op = Image.open(os.path.join(SRC, 'Leaf001_1K-JPG_Opacity.jpg')).convert('L')
    out = []
    for box in [(40, 90, 480, 900), (550, 90, 990, 900)]:
        leaf = col.crop(box)
        leaf.putalpha(op.crop(box))
        out.append(leaf)
    return out


def leaf_cluster(size=1024):
    img = Image.new('RGBA', (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    srcs = leaves()
    # twigs from the bottom center outward
    tips = []
    for i in range(7):
        a = -math.pi / 2 + rnd.uniform(-1.1, 1.1)
        x0, y0 = size * 0.5, size * 0.98
        L = size * rnd.uniform(0.45, 0.8)
        pts = [(x0, y0)]
        for k in range(1, 6):
            t = k / 5
            pts.append((x0 + math.cos(a) * L * t + rnd.uniform(-10, 10), y0 + math.sin(a) * L * t))
        d.line(pts, fill=(78, 58, 38, 255), width=int(10 - i * 0.6))
        tips += pts[2:]
    # leaves along the twigs, darker ones first (inner shade)
    for n in range(95):
        x, y = rnd.choice(tips)
        x += rnd.uniform(-70, 70); y += rnd.uniform(-70, 70)
        s = rnd.uniform(0.17, 0.27)
        leaf = rnd.choice(srcs)
        lw, lh = int(leaf.width * s), int(leaf.height * s)
        l = leaf.resize((lw, lh), Image.LANCZOS)
        shade = 0.55 + 0.45 * n / 95 + rnd.uniform(-0.08, 0.08)
        rgb = ImageEnhance.Brightness(l.convert('RGB')).enhance(shade)
        rgb = ImageEnhance.Color(rgb).enhance(rnd.uniform(0.8, 1.15))
        rgb.putalpha(l.getchannel('A'))
        rot = rgb.rotate(rnd.uniform(0, 360), resample=Image.BICUBIC, expand=True)
        img.alpha_composite(rot, (int(x - rot.width / 2), int(y - rot.height / 2)))
    return img


def pine_branch(w=1024, h=1024):
    img = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # main stem along the vertical center, side twigs, many needles
    def needles(x0, y0, x1, y1, length, count, width):
        for i in range(count):
            t = i / count
            x = x0 + (x1 - x0) * t; y = y0 + (y1 - y0) * t
            ang = math.atan2(y1 - y0, x1 - x0)
            for side in (-1, 1):
                a = ang + side * rnd.uniform(0.6, 1.1) - 0.25
                L = length * (1 - 0.6 * t) * rnd.uniform(0.75, 1.1)
                g = rnd.randint(55, 125)
                d.line([(x, y), (x + math.cos(a) * L, y + math.sin(a) * L)], fill=(int(g * 0.35), g, int(g * 0.4), 255), width=width)
    d.line([(w / 2, h), (w / 2, 20)], fill=(70, 52, 36, 255), width=14)
    twigs = []
    for k in range(11):
        y = h - 90 - k * 80
        for side in (-1, 1):
            ex = w / 2 + side * rnd.uniform(300, 470) * (1 - k / 16)
            ey = y - rnd.uniform(140, 240)
            twigs.append((w / 2, y, ex, ey))
            # sub twigs
            for j in range(2):
                t = rnd.uniform(0.3, 0.7)
                sx = w / 2 + (ex - w / 2) * t; sy = y + (ey - y) * t
                twigs.append((sx, sy, sx + side * rnd.uniform(60, 140), sy - rnd.uniform(90, 170)))
    for (x0, y0, x1, y1) in twigs:
        d.line([(x0, y0), (x1, y1)], fill=(66, 50, 34, 255), width=5)
    for (x0, y0, x1, y1) in twigs:
        needles(x0, y0, x1, y1, 85, 70, 4)
    needles(w / 2, h, w / 2, 20, 130, 170, 5)
    return img.filter(ImageFilter.SMOOTH)


def grass_blades(w=512, h=512):
    img = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for i in range(70):
        x0 = rnd.uniform(w * 0.06, w * 0.94)
        L = rnd.uniform(0.45, 0.98) * h
        bend = rnd.uniform(-0.35, 0.35) * L
        bw = rnd.uniform(7, 13)
        g = rnd.randint(150, 215)
        col = (int(g * rnd.uniform(0.75, 0.9)), g, int(g * rnd.uniform(0.45, 0.6)), 255)
        pts_l, pts_r = [], []
        for k in range(9):
            t = k / 8
            x = x0 + bend * t * t
            y = h - L * t
            half = bw * (1 - t) ** 0.8 / 2 + 0.5
            pts_l.append((x - half, y)); pts_r.append((x + half, y))
        d.polygon(pts_l + pts_r[::-1], fill=col)
    return img


def dilate_color(img):
    # spread leaf colors into transparent pixels so mipmaps do not get dark edges
    rgb = img.convert('RGB')
    a = img.getchannel('A')
    blur = img.filter(ImageFilter.GaussianBlur(12))
    base = Image.composite(rgb, blur.convert('RGB'), a.point(lambda v: 255 if v > 8 else 0))
    base.putalpha(a)
    return base


os.makedirs(OUT, exist_ok=True)
dilate_color(leaf_cluster()).save(os.path.join(OUT, 'leaf_cluster.png'))
dilate_color(pine_branch()).save(os.path.join(OUT, 'pine_branch.png'))
dilate_color(grass_blades()).save(os.path.join(OUT, 'grass_blades.png'))
print('foliage atlases written')
