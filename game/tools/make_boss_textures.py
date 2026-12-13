#!/usr/bin/env python3
"""Textures of the Archivist boss (own work, made here; no third-party sources):
  assets/textures/boss/parchment.png  aged parchment (RGB): blotches, fibres, stains, darker burnt edges
  assets/textures/boss/glyphs.png     a sheet of 16 x 8 invented runes, white on black (a mask for glowing ink)
  assets/textures/boss/ink_lines.png  rows of handwriting-like rune lines, white on black (page text from afar)
Run: python3 game/tools/make_boss_textures.py
"""
import math
import os
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, '..', 'assets', 'textures', 'boss')


def value_noise(size, cell, rng):
    g = rng.random((size // cell + 2, size // cell + 2))
    y, x = np.mgrid[0:size, 0:size] / cell
    x0 = x.astype(int)
    y0 = y.astype(int)
    fx = x - x0
    fy = y - y0
    fx = fx * fx * (3 - 2 * fx)
    fy = fy * fy * (3 - 2 * fy)
    a = g[y0 % g.shape[0], x0 % g.shape[1]]
    b = g[y0 % g.shape[0], (x0 + 1) % g.shape[1]]
    c = g[(y0 + 1) % g.shape[0], x0 % g.shape[1]]
    d = g[(y0 + 1) % g.shape[0], (x0 + 1) % g.shape[1]]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def parchment(size=1024):
    rng = np.random.default_rng(7)
    n = sum(value_noise(size, c, rng) * w for c, w in ((256, 0.45), (96, 0.3), (32, 0.15), (8, 0.1)))
    n = (n - n.min()) / (n.max() - n.min())
    fib = value_noise(size, 4, rng)
    fib = np.array(Image.fromarray((fib * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.6))) / 255.0
    base = np.array([0.86, 0.76, 0.56])
    dark = np.array([0.55, 0.42, 0.25])
    img = base[None, None, :] * (1 - n[..., None] * 0.35) + dark[None, None, :] * (n[..., None] * 0.35)
    img *= (0.94 + 0.08 * fib[..., None])
    # stains: soft rings
    st = Image.new('L', (size, size), 0)
    dr = ImageDraw.Draw(st)
    r = random.Random(3)
    for _ in range(9):
        cx, cy, rad = r.randint(0, size), r.randint(0, size), r.randint(30, 140)
        dr.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], outline=110, width=r.randint(3, 8))
        dr.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=25)
    st = np.array(st.filter(ImageFilter.GaussianBlur(5))) / 255.0
    img *= (1 - st[..., None] * np.array([0.25, 0.32, 0.45]))
    # burnt, darker edges (the texture tiles a single page: UV 0..1)
    y, x = np.mgrid[0:size, 0:size] / (size - 1)
    e = np.minimum(np.minimum(x, 1 - x), np.minimum(y, 1 - y))
    e = e + (n - 0.5) * 0.05
    edge = np.clip(1 - e / 0.09, 0, 1) ** 2
    img *= (1 - edge[..., None] * np.array([0.55, 0.62, 0.72]))
    return Image.fromarray(np.clip(img * 255, 0, 255).astype(np.uint8), 'RGB')


def glyph(dr, x0, y0, w, h, r, width):
    """An invented rune: a stem and two or three strokes, arcs and dots."""
    cx = x0 + w / 2
    pts = []
    stem = r.random() < 0.8
    if stem:
        dr.line([(cx + r.uniform(-w * 0.15, w * 0.15), y0 + h * 0.12), (cx + r.uniform(-w * 0.15, w * 0.15), y0 + h * 0.88)], fill=255, width=width)
    for _ in range(r.randint(2, 3)):
        k = r.random()
        if k < 0.45:
            a = (x0 + r.uniform(0.15, 0.85) * w, y0 + r.uniform(0.1, 0.9) * h)
            b = (x0 + r.uniform(0.15, 0.85) * w, y0 + r.uniform(0.1, 0.9) * h)
            dr.line([a, b], fill=255, width=width)
        elif k < 0.8:
            rx = r.uniform(0.18, 0.35) * w
            ry = r.uniform(0.15, 0.3) * h
            ax = x0 + r.uniform(0.3, 0.7) * w
            ay = y0 + r.uniform(0.3, 0.7) * h
            s = r.choice([0, 90, 180, 270])
            dr.arc([ax - rx, ay - ry, ax + rx, ay + ry], s, s + r.choice([120, 180, 240]), fill=255, width=width)
        else:
            ax = x0 + r.uniform(0.2, 0.8) * w
            ay = y0 + r.uniform(0.15, 0.85) * h
            rr = width * 0.9
            dr.ellipse([ax - rr, ay - rr, ax + rr, ay + rr], fill=255)


def glyph_sheet():
    W, H = 1024, 512
    im = Image.new('L', (W, H), 0)
    dr = ImageDraw.Draw(im)
    r = random.Random(11)
    cw, ch = W // 16, H // 8
    for j in range(8):
        for i in range(16):
            glyph(dr, i * cw + 6, j * ch + 6, cw - 12, ch - 12, r, 5)
    return im.filter(ImageFilter.GaussianBlur(0.8))


def ink_lines():
    W, H = 1024, 1024
    im = Image.new('L', (W, H), 0)
    dr = ImageDraw.Draw(im)
    r = random.Random(23)
    y = 70
    while y < H - 80:
        x = 70 + (r.randint(0, 2) * 20 if y > 70 else 0)
        end = W - 70 - r.randint(0, 260)
        while x < end:
            gw = r.randint(22, 34)
            glyph(dr, x, y, gw, 46, r, 3)
            x += gw + (r.randint(14, 26) if r.random() < 0.18 else 2)
        y += 62
    return im.filter(ImageFilter.GaussianBlur(0.6))


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    parchment().save(os.path.join(OUT, 'parchment.png'), optimize=True)
    glyph_sheet().save(os.path.join(OUT, 'glyphs.png'), optimize=True)
    ink_lines().save(os.path.join(OUT, 'ink_lines.png'), optimize=True)
    for f in sorted(os.listdir(OUT)):
        print(f, os.path.getsize(os.path.join(OUT, f)))
