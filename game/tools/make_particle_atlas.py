#!/usr/bin/env python3
"""Builds game/assets/fx/particle_atlas.png: 8x4 tiles of 128 px, procedural (no third-party art).
RGB = shading detail (mostly white, the game tints it), A = coverage.
Tile order must match VfxLayers.TILES in game/scripts/vfx_layers.gd.
Run: python3 game/tools/make_particle_atlas.py
"""
import os
import numpy as np
from PIL import Image

T = 128          # tile size
SS = 2           # supersampling
N = T * SS
rng = np.random.default_rng(7)

ys, xs = np.mgrid[0:N, 0:N]
X = (xs + 0.5) / N * 2.0 - 1.0
Y = 1.0 - (ys + 0.5) / N * 2.0      # +y is up in the tile
R = np.sqrt(X * X + Y * Y)
A = np.arctan2(Y, X)


def vnoise(x, y, seed=0, freq=4.0):
    """Smooth value noise on the grid, 0..1."""
    r = np.random.default_rng(seed)
    g = r.random((64, 64))
    x = x * freq + 16.0
    y = y * freq + 16.0
    xi = np.floor(x).astype(int) % 63
    yi = np.floor(y).astype(int) % 63
    fx = x - np.floor(x)
    fy = y - np.floor(y)
    fx = fx * fx * (3 - 2 * fx)
    fy = fy * fy * (3 - 2 * fy)
    a = g[yi, xi]; b = g[yi, xi + 1]; c = g[yi + 1, xi]; d = g[yi + 1, xi + 1]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def fbm(x, y, seed=0, freq=3.0, oct=4):
    s = 0.0; amp = 0.5; tot = 0.0
    for i in range(oct):
        s = s + amp * vnoise(x, y, seed + i, freq * (2 ** i))
        tot += amp
        amp *= 0.5
    return s / tot


def sstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def seg_dist(px, py, ax, ay, bx, by):
    dx, dy = bx - ax, by - ay
    t = np.clip(((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy + 1e-9), 0, 1)
    return np.sqrt((px - ax - t * dx) ** 2 + (py - ay - t * dy) ** 2)


def strokes(segs, width):
    d = np.full(X.shape, 9.0)
    for s in segs:
        d = np.minimum(d, seg_dist(X, Y, *s))
    return d


def poly_inside(pts):
    """Even-odd point in polygon for the grid."""
    inside = np.zeros(X.shape, bool)
    n = len(pts)
    for i in range(n):
        x1, y1 = pts[i]; x2, y2 = pts[(i + 1) % n]
        cond = ((y1 > Y) != (y2 > Y)) & (X < (x2 - x1) * (Y - y1) / (y2 - y1 + 1e-12) + x1)
        inside ^= cond
    return inside


def poly_edge_dist(pts):
    d = np.full(X.shape, 9.0)
    n = len(pts)
    for i in range(n):
        d = np.minimum(d, seg_dist(X, Y, *pts[i], *pts[(i + 1) % n]))
    return d


def soft_poly(pts, soft=0.02):
    inside = poly_inside(pts)
    d = poly_edge_dist(pts)
    return np.where(inside, sstep(0.0, soft, d) * 0.5 + 0.5, 0.5 - sstep(0.0, soft, d) * 0.5) * 2.0 - 0.0


def poly_alpha(pts, soft=0.015):
    inside = poly_inside(pts).astype(float)
    d = poly_edge_dist(pts)
    edge = np.clip(d / soft, 0, 1)
    return np.where(inside > 0, 0.5 + 0.5 * edge, 0.5 - 0.5 * edge)


def out(rgb, a):
    rgb = np.clip(rgb, 0, 1)
    if np.ndim(rgb) == 2:
        rgb = np.stack([rgb] * 3, -1)
    return np.concatenate([rgb, np.clip(a, 0, 1)[..., None]], -1)


# ---------------------------------------------------------------- tiles
def spark():
    core = np.exp(-R * R / 0.012) + 0.45 * np.exp(-R * R / 0.09)
    rays = np.exp(-np.abs(X) * 30) * np.exp(-np.abs(Y) * 2.2) + np.exp(-np.abs(Y) * 30) * np.exp(-np.abs(X) * 2.2)
    a = np.clip(core + 0.5 * rays, 0, 1) * sstep(1.0, 0.8, R)
    return out(np.ones_like(a), a)


def ember():
    n = fbm(X, Y, 11, 3.0)
    rr = R + (n - 0.5) * 0.35
    a = sstep(0.55, 0.25, rr) + 0.35 * np.exp(-R * R / 0.25)
    shade = 0.55 + 0.45 * sstep(0.5, 0.0, rr) + 0.2 * (fbm(X, Y, 3, 8.0) - 0.5)
    return out(shade, a * sstep(1.0, 0.85, R))


def flame():
    yy = (Y + 0.75) / 1.6                      # 0 at the base, 1 at the tip
    w = 0.5 * np.sqrt(np.clip(1 - yy, 0, 1)) * np.clip(yy * 3.0 + 0.2, 0, 1)
    n = fbm(X * 1.2, Y * 0.8, 21, 3.0)
    d = np.abs(X + (n - 0.5) * 0.35 * yy) / (w + 1e-4)
    a = sstep(1.0, 0.55, d) * sstep(-0.05, 0.06, yy) * sstep(1.02, 0.8, yy)
    shade = 0.6 + 0.4 * sstep(0.9, 0.0, d) * sstep(1.0, 0.2, yy)
    return out(shade, a)


def smoke():
    n = fbm(X, Y, 31, 2.5, 5)
    a = sstep(1.0, 0.2, R + (n - 0.5) * 0.9) * (0.55 + 0.45 * n)
    shade = 0.75 + 0.25 * fbm(X + 0.2, Y + 0.3, 32, 3.0)
    return out(shade, a)


def mist():
    n = fbm(X, Y, 41, 1.5, 3)
    a = np.exp(-R * R / 0.3) * (0.5 + 0.5 * n) * sstep(1.0, 0.6, R)
    return out(np.ones_like(a), a)


def petal(seed=0):
    # rounded petal pointing up with a notch at the tip, vein in the middle
    yy = (Y + 0.85) / 1.7
    w = 0.42 * np.sin(np.clip(yy, 0, 1) * np.pi) ** 0.7 * (0.55 + 0.45 * yy)
    notch = 0.0 * np.exp(-((X) ** 2) / 0.01) * sstep(0.8, 1.0, yy)
    inside = (np.abs(X) < w) & (yy > 0) & (yy < 1.0 - notch)
    a = inside.astype(float)
    edge = np.clip((w - np.abs(X)) / 0.03, 0, 1)
    vein = 1 - 0.25 * np.exp(-X * X / 0.0006) * sstep(0.95, 0.2, yy)
    shade = (0.7 + 0.3 * yy) * vein * (0.85 + 0.15 * edge)
    return out(shade, a * edge)


def leaf(seed=0):
    yy = (Y + 0.9) / 1.75
    bend = 0.12 * (yy - 0.5) ** 2 * (1 if seed == 0 else -1)
    x = X - bend
    w = 0.38 * np.sin(np.clip(yy, 0, 1) * np.pi) ** (0.9 if seed == 0 else 0.6)
    inside = (np.abs(x) < w) & (yy > 0.04) & (yy < 1)
    edge = np.clip((w - np.abs(x)) / 0.025, 0, 1)
    stem = (np.abs(x) < 0.025) & (yy > -0.05) & (yy < 0.1)
    rib = np.exp(-x * x / 0.0005)
    side = np.exp(-((np.abs(x) * 0.9 - (yy - 0.08) * 0.9 + 0.5) % 0.17 - 0.085) ** 2 / 0.0004) * (np.abs(x) < w * 0.9)
    shade = (0.75 + 0.2 * fbm(X, Y, 50 + seed, 6.0)) * (1 - 0.3 * rib - 0.18 * side) * (0.8 + 0.2 * edge)
    a = np.maximum(inside * edge, stem.astype(float))
    return out(shade, a)


def feather():
    yy = (Y + 0.95) / 1.85
    shaft = np.exp(-X * X / 0.0004) * (yy > 0) * (yy < 0.97)
    w = 0.34 * np.sin(np.clip((yy - 0.12) / 0.9, 0, 1) * np.pi) ** 0.6
    vane = (np.abs(X) < w) & (yy > 0.12) & (yy < 0.99)
    barbs = 0.5 + 0.5 * np.sin((Y * 1.0 - np.abs(X) * 0.9) * 120.0)
    notch = 0.05 * (0.5 + 0.5 * np.sin(Y * 23.0)) * sstep(0.3, 0.9, np.abs(X) / (w + 1e-4))
    edge = np.clip((w - notch - np.abs(X)) / 0.05, 0, 1)
    a = np.maximum(vane * (0.6 + 0.4 * edge) * edge, shaft)
    shade = 0.75 + 0.2 * barbs - 0.2 * (1 - edge) + 0.15 * shaft
    return out(shade, a)


def shard(seed=0):
    r = np.random.default_rng(100 + seed)
    pts = [(-0.18 + r.uniform(-0.1, 0.1), -0.9), (0.3, -0.35 + r.uniform(-0.1, 0.1)), (0.08 + r.uniform(-0.1, 0.1), 0.95),
           (-0.32, 0.1 + r.uniform(-0.15, 0.1))]
    a = poly_alpha(pts)
    # two facets split by a ridge line
    ridge = (X - pts[0][0]) * (pts[2][1] - pts[0][1]) - (Y - pts[0][1]) * (pts[2][0] - pts[0][0])
    shade = np.where(ridge > 0, 0.95, 0.62) + 0.25 * sstep(0.04, 0.0, poly_edge_dist(pts))
    return out(shade, a)


def crystal():
    pts = [(0, 0.98), (0.3, 0.55), (0.3, -0.55), (0, -0.98), (-0.3, -0.55), (-0.3, 0.55)]
    a = poly_alpha(pts)
    face = np.where(np.abs(X) < 0.1, 1.0, np.where(X > 0, 0.72, 0.52))
    cap = sstep(0.5, 0.6, np.abs(Y)) * 0.15
    edge = sstep(0.03, 0.0, poly_edge_dist(pts)) * 0.35
    line = sstep(0.015, 0.0, np.abs(np.abs(X) - 0.1)) * 0.2 * (np.abs(Y) < 0.58)
    return out(face + cap + edge + line, a)


RUNES = [
    [(0, -0.75, 0, 0.75), (0, 0.75, -0.4, 0.35), (0, 0.75, 0.4, 0.35)],                                   # arrow
    [(-0.25, -0.75, -0.25, 0.75), (-0.25, 0.75, 0.3, 0.4), (0.3, 0.4, -0.25, 0.05), (-0.25, 0.05, 0.35, -0.75)],  # R-like
    [(0, -0.75, 0, 0.75), (0, 0.1, -0.45, 0.65), (0, 0.1, 0.45, 0.65), (-0.3, -0.45, 0.3, -0.45)],            # elk
    [(0, 0.75, 0.45, 0.0), (0.45, 0.0, 0, -0.75), (0, -0.75, -0.45, 0.0), (-0.45, 0.0, 0, 0.75),
     (-0.45, 0.0, 0.45, 0.0)],                                                                             # diamond
]


def rune(i):
    d = strokes(RUNES[i], 0.06)
    a = sstep(0.075, 0.045, d) + 0.45 * np.exp(-d * d / 0.02)
    shade = 0.75 + 0.25 * sstep(0.06, 0.0, d)
    return out(shade, np.clip(a, 0, 1) * sstep(1.0, 0.9, R))


def ash():
    r = np.random.default_rng(77)
    ang = np.sort(r.uniform(0, 2 * np.pi, 7))
    pts = [(np.cos(t) * r.uniform(0.35, 0.7), np.sin(t) * r.uniform(0.3, 0.6)) for t in ang]
    a = poly_alpha(pts, 0.03)
    shade = 0.55 + 0.35 * fbm(X, Y, 78, 7.0) - 0.25 * sstep(0.08, 0.0, poly_edge_dist(pts))
    return out(shade, a)


def bubble():
    ring = np.exp(-((R - 0.82) ** 2) / 0.0025)
    fill = 0.12 * sstep(0.85, 0.5, R)
    hi = np.exp(-((X + 0.35) ** 2 + (Y - 0.4) ** 2) / 0.012)
    a = np.clip(ring + fill + hi, 0, 1) * sstep(0.98, 0.9, R)
    return out(0.75 + 0.25 * hi + 0.1 * ring, a)


def droplet():
    yy = Y + 0.25
    rr = np.sqrt(X * X + yy * yy)
    tip = (Y > -0.25) & (np.abs(X) < 0.55 * (1 - (Y + 0.25) / 1.05)) & (Y < 0.8)
    a = np.maximum(sstep(0.56, 0.53, rr), tip.astype(float))
    hi = np.exp(-((X + 0.2) ** 2 + (Y + 0.05) ** 2) / 0.01)
    shade = 0.6 + 0.3 * sstep(0.55, 0.0, rr) + 0.6 * hi
    return out(shade, a)


def ring():
    a = np.exp(-((R - 0.78) ** 2) / 0.0035) + 0.25 * np.exp(-((R - 0.78) ** 2) / 0.03)
    return out(np.ones_like(a), np.clip(a, 0, 1))


def star():
    ang = np.abs(np.cos(A * 2.0))
    k = R / (0.18 + 0.82 * ang ** 18)
    body = sstep(1.0, 0.0, k)
    core = np.exp(-R * R / 0.02) + 0.4 * np.exp(-R * R / 0.15)
    diag = np.exp(-np.abs(np.abs(X) - np.abs(Y)) * 40) * np.exp(-R * 4.0) * 0.6
    a = np.clip(body + core + diag, 0, 1) * sstep(1.0, 0.85, R)
    return out(np.ones_like(a), a)


def snowflake():
    segs = []
    for k in range(6):
        t = k * np.pi / 3
        c, s = np.cos(t), np.sin(t)
        segs.append((0, 0, c * 0.85, s * 0.85))
        for f, l in ((0.45, 0.22), (0.68, 0.14)):
            for sg in (1, -1):
                t2 = t + sg * np.pi / 4
                segs.append((c * f, s * f, c * f + np.cos(t2) * l, s * f + np.sin(t2) * l))
    d = strokes(segs, 0.03)
    a = sstep(0.04, 0.02, d) + 0.3 * np.exp(-d * d / 0.004)
    return out(np.ones_like(a), np.clip(a, 0, 1))


def arc(seed=0):
    r = np.random.default_rng(300 + seed)
    pts = [(0.0, -0.85)]
    n = 9
    for i in range(1, n):
        pts.append((r.uniform(-0.22, 0.22), -0.85 + 1.7 * i / n))
    pts.append((0.0, 0.85))
    segs = [(pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1]) for i in range(len(pts) - 1)]
    b = pts[4]
    segs.append((b[0], b[1], b[0] + 0.4 * (1 if seed else -1), b[1] + 0.25))
    d = strokes(segs, 0.02)
    a = sstep(0.03, 0.012, d) + 0.5 * np.exp(-d * d / 0.006)
    return out(np.ones_like(a), np.clip(a, 0, 1) * sstep(1.0, 0.85, np.maximum(np.abs(X), np.abs(Y))))


def dust():
    r = np.random.default_rng(91)
    a = np.zeros(X.shape)
    for i in range(9):
        cx, cy = r.normal(0, 0.3, 2)
        s = r.uniform(0.003, 0.012)
        a += np.exp(-((X - cx) ** 2 + (Y - cy) ** 2) / s)
    a = np.clip(a, 0, 1) * sstep(1.0, 0.8, R)
    return out(0.8 + 0.2 * fbm(X, Y, 92, 6.0), a)


def mote():
    a = np.exp(-R * R / 0.06) + 0.6 * np.exp(-R * R / 0.006)
    return out(np.ones_like(a), np.clip(a, 0, 1) * sstep(1.0, 0.8, R))


TILES = [
    spark, ember, flame, smoke, mist, lambda: petal(0), lambda: leaf(0), feather,
    lambda: shard(0), crystal, lambda: rune(0), lambda: rune(1), lambda: rune(2), lambda: rune(3), ash, bubble,
    droplet, ring, star, snowflake, lambda: arc(0), dust, mote, lambda: leaf(1),
    lambda: shard(1), lambda: arc(1),
]


def main():
    atlas = np.zeros((4 * T, 8 * T, 4))
    for i, fn in enumerate(TILES):
        img = fn()
        # downsample (box filter) for anti-aliasing
        img = img.reshape(T, SS, T, SS, 4).mean(axis=(1, 3))
        cx, cy = i % 8, i // 8
        atlas[cy * T:(cy + 1) * T, cx * T:(cx + 1) * T] = img
    # fade every tile border to zero so mipmaps do not bleed between tiles
    edge = np.ones(T)
    edge[:3] = 0; edge[-3:] = 0
    m = np.outer(edge, edge)
    for i in range(32):
        cx, cy = i % 8, i // 8
        atlas[cy * T:(cy + 1) * T, cx * T:(cx + 1) * T, 3] *= m
    here = os.path.dirname(os.path.abspath(__file__))
    dst = os.path.join(here, '..', 'assets', 'fx', 'particle_atlas.png')
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    Image.fromarray((atlas * 255 + 0.5).astype(np.uint8), 'RGBA').save(dst, optimize=True)
    print('wrote', os.path.normpath(dst), len(TILES), 'tiles')


if __name__ == '__main__':
    main()
