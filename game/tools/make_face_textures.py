#!/usr/bin/env python3
"""Face and hair textures for the skinned characters (made here, no downloads):
- face_diff.jpg / face_nor_gl.jpg (512 x 512): the painted face of the wizards. The head mesh made by
  tools/blender/make_skinned_chars.py (build_head) maps it with a front planar projection:
  u = 0.5 + x / FACE_W, v = (FACE_TOP - z) / FACE_H (Blender metres, the face looks along -Y).
  Painted for reading at play distance: shadowed eye sockets, a lash line, warm cheeks and nose,
  a dark mouth line, brows; the normal map adds forehead and eye wrinkles and the folds by the nose.
- hair_diff.jpg / hair_nor_gl.jpg (256 x 512, tiles): grey strands along V (tinted per beard in
  CharMats), clumped into locks with dark gaps between them.
Run: python3 game/tools/make_face_textures.py"""
import os
import numpy as np
from PIL import Image, ImageFilter

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets', 'textures', 'chars')
FACE_W, FACE_TOP, FACE_H = 0.22, 1.84, 0.32       # keep in step with make_skinned_chars.py
N = 512
SKIN = np.array([186, 128, 98], float)            # sRGB base tone (CharMats c_skin uses the same)
rng = np.random.default_rng(11)


def blur_noise(h, w, sigma, seed):
    r = np.random.default_rng(seed)
    a = r.random((h, w))
    im = Image.fromarray((a * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(sigma))
    b = np.asarray(im, float) / 255.0
    return (b - b.mean()) / (b.std() + 1e-6)


def face():
    v, u = np.mgrid[0:N, 0:N] / (N - 1.0)
    x = (u - 0.5) * FACE_W                     # metres, + = the character's left (Blender +X)
    z = FACE_TOP - v * FACE_H

    def g(cx, cz, rx, rz):
        return np.exp(-(((x - cx) / rx) ** 2 + ((z - cz) / rz) ** 2))

    def g2(cx, cz, rx, rz):                     # both sides
        return g(cx, cz, rx, rz) + g(-cx, cz, rx, rz)

    col = np.ones((N, N, 3)) * SKIN
    mott = blur_noise(N, N, 6, 1) * 0.5 + blur_noise(N, N, 1.5, 2) * 0.5
    col *= (1.0 + 0.035 * mott)[..., None]

    def tint(mask, c, k=1.0):
        nonlocal col
        m = np.clip(mask * k, 0, 1)[..., None]
        col = col * (1 - m) + np.array(c, float) * m

    # warm, ruddy cheeks, nose and ears; the forehead a little paler
    tint(g2(0.046, 1.668, 0.022, 0.016), (196, 104, 84), 0.45)
    tint(g(0.0, 1.655, 0.012, 0.016), (200, 100, 82), 0.5)
    tint(g(0.0, 1.76, 0.06, 0.03), (196, 146, 118), 0.25)
    # the jaw and the temples a little darker (shading that survives flat light)
    tint(g2(0.075, 1.70, 0.02, 0.06), (130, 82, 64), 0.35)
    tint(g(0.0, 1.575, 0.05, 0.02), (150, 98, 76), 0.3)
    # eye sockets: deep, cool shadow around each eye, darkest above the lid; bags under the eyes
    tint(g2(0.033, 1.701, 0.026, 0.017), (92, 56, 50), 0.75)
    tint(g2(0.033, 1.708, 0.02, 0.008), (64, 38, 34), 0.6)
    tint(g2(0.034, 1.688, 0.017, 0.005), (120, 72, 62), 0.35)
    # the lash line: a dark almond over each eye
    for s in (1, -1):
        ex = x - s * 0.033
        arc = 1.7035 - 5.0 * ex ** 2
        lash = np.exp(-((z - arc) / 0.0016) ** 2) * (np.abs(ex) < 0.013)
        tint(lash, (34, 20, 18), 0.9)
    # brows (the geometry tufts sit on top; this gives them a dark root)
    for s in (1, -1):
        bx = (x - s * 0.034)
        arc = 1.7215 + 0.004 * (1 - (bx / 0.022) ** 2) - 0.003 * s * bx / 0.022 * -1
        brow = np.exp(-((z - arc) / 0.0035) ** 2) * np.exp(-(bx / 0.022) ** 4)
        tint(brow, (60, 44, 36), 0.7)
    # nose: shaded sides, nostrils
    tint(g2(0.012, 1.672, 0.004, 0.02), (140, 88, 70), 0.35)
    tint(g2(0.0085, 1.6475, 0.0035, 0.0022), (40, 20, 18), 0.95)
    # mouth: a dark line between the lips, a reddish lower lip, shadow below it
    mx = np.abs(x) / 0.024
    mline = np.exp(-((z - (1.6215 - 0.0025 * mx ** 2)) / 0.0018) ** 2) * np.exp(-mx ** 6)
    tint(np.exp(-((z - 1.6155) / 0.004) ** 2) * np.exp(-(np.abs(x) / 0.02) ** 4), (150, 70, 62), 0.6)
    tint(np.exp(-((z - 1.626) / 0.003) ** 2) * np.exp(-(np.abs(x) / 0.022) ** 4), (140, 76, 64), 0.45)
    tint(mline, (36, 16, 14), 1.0)
    tint(g(0.0, 1.607, 0.016, 0.005), (120, 74, 60), 0.4)
    # the white of the eyes: a patch in the top left corner (the eyeballs map to it)
    col[4:30, 4:30] = (206, 196, 182)
    col = np.clip(col, 0, 255).astype(np.uint8)
    Image.fromarray(col).save(os.path.join(OUT, 'face_diff.jpg'), quality=92)

    # height: wrinkles (forehead, crow's feet, under the eyes), the folds beside the nose, pores
    h = 0.15 * blur_noise(N, N, 0.8, 5) + 0.25 * blur_noise(N, N, 3, 6)
    for k, zz in enumerate((1.742, 1.753, 1.764, 1.776)):
        wav = zz + 0.0015 * np.sin(x * 90 + k)
        h -= 1.2 * np.exp(-((z - wav) / 0.0012) ** 2) * np.exp(-(x / 0.045) ** 4)
    for s in (1, -1):
        for k in range(4):
            ang = -0.5 + k * 0.33
            px, pz = s * 0.058, 1.700
            dx, dz = x - px, z - pz
            along = dx * s * np.cos(ang) + dz * np.sin(ang)
            perp = -dx * s * np.sin(ang) + dz * np.cos(ang)
            h -= 0.9 * np.exp(-(perp / 0.0009) ** 2) * (along > 0) * (along < 0.014)
        # the fold from the nose wing to the mouth corner
        t = np.clip((1.652 - z) / 0.034, 0, 1)
        fx = s * (0.018 + 0.012 * t)
        h -= 1.6 * np.exp(-((x - fx) / 0.0016) ** 2) * (z < 1.655) * (z > 1.612)
        # under-eye line
        h -= 0.8 * np.exp(-((z - (1.689 - 6 * (x - s * 0.034) ** 2)) / 0.001) ** 2) * (np.abs(x - s * 0.034) < 0.016)
    h = Image.fromarray(np.clip(h * 40 + 128, 0, 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.7))
    save_normal(np.asarray(h, float) / 255.0, 'face_nor_gl.jpg', 3.0)
    print('face textures')


def save_normal(h, name, strength):
    gy, gx = np.gradient(h)
    nx, ny = -gx * strength, gy * strength     # OpenGL convention (+Y up in the image)
    nz = np.ones_like(h)
    ln = np.sqrt(nx * nx + ny * ny + nz * nz)
    n = np.stack([nx / ln, ny / ln, nz / ln], -1)
    Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8)).save(os.path.join(OUT, name), quality=92)


def hair():
    W, H = 256, 512
    v, u = np.mgrid[0:H, 0:W] / np.array([H, W], float)[:, None, None]
    h = np.zeros((H, W))
    # locks: wide soft ridges that wander a little, strands: many thin lines inside them
    for k in range(9):
        c = rng.random()
        wob = 0.02 * np.sin(v * np.pi * 2 * rng.integers(1, 3) + rng.random() * 6)
        d = (u - c - wob + 0.5) % 1.0 - 0.5
        h += np.exp(-(d / (0.045 + 0.02 * rng.random())) ** 2) * (0.6 + 0.4 * rng.random())
    for k in range(160):
        c = rng.random()
        wob = 0.006 * np.sin(v * np.pi * 2 * rng.integers(1, 4) + rng.random() * 6)
        d = (u - c - wob + 0.5) % 1.0 - 0.5
        h += np.exp(-(d / 0.004) ** 2) * (0.2 + 0.3 * rng.random())
    h = (h - h.min()) / (h.max() - h.min())
    alb = 0.35 + 0.65 * h ** 0.8
    im = np.clip(alb * 255, 0, 255).astype(np.uint8)
    Image.fromarray(np.stack([im] * 3, -1)).save(os.path.join(OUT, 'hair_diff.jpg'), quality=90)
    save_normal(h, 'hair_nor_gl.jpg', 6.0)
    print('hair textures')


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    face()
    hair()
