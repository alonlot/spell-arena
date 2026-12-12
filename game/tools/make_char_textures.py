#!/usr/bin/env python3
"""Character textures (1k, tileable) in game/assets/textures/chars/<name>_<diff|nor_gl|arm>.jpg.
- steel, dark_steel: made here from filtered noise (brushed grain, scratches, grime).
- mail: ambientCG Chainmail004 (CC0); wool, linen, velvet, leather, burlap: Poly Haven (CC0).
  The fabrics are turned grey so the game can tint them per team.
Sources are downloaded once into the scratch folder given as the first argument (default /tmp/char_tex_src).
Run: python3 game/tools/make_char_textures.py [src_dir]"""
import io, json, os, sys, urllib.request, zipfile
import numpy as np
from PIL import Image, ImageFilter

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets', 'textures', 'chars')
SRC = sys.argv[1] if len(sys.argv) > 1 else '/tmp/char_tex_src'
UA = {'User-Agent': 'asset-fetch/1.0'}
N = 1024
rng = np.random.default_rng(7)


def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
        return r.read()


def ph(name, kind):
    p = os.path.join(SRC, f'{name}_{kind}.jpg')
    if not os.path.exists(p):
        files = json.loads(get(f'https://api.polyhaven.com/files/{name}'))
        key = {'diff': 'Diffuse', 'nor_gl': 'nor_gl', 'arm': 'arm'}[kind]
        os.makedirs(SRC, exist_ok=True)
        open(p, 'wb').write(get(files[key]['1k']['jpg']['url']))
    return Image.open(p).convert('RGB').resize((N, N), Image.LANCZOS)


def acg(asset):
    d = os.path.join(SRC, asset)
    if not os.path.isdir(d):
        z = zipfile.ZipFile(io.BytesIO(get(f'https://ambientcg.com/get?file={asset}_1K-JPG.zip')))
        z.extractall(d)
    return lambda m: Image.open(os.path.join(d, f'{asset}_1K-JPG_{m}.jpg'))


def save(name, diff, nor, arm):
    os.makedirs(OUT, exist_ok=True)
    diff.save(os.path.join(OUT, f'{name}_diff.jpg'), quality=88)
    nor.save(os.path.join(OUT, f'{name}_nor_gl.jpg'), quality=90)
    arm.save(os.path.join(OUT, f'{name}_arm.jpg'), quality=85)
    print('texture', name)


def noise(scale, aniso=(1.0, 1.0)):
    """Tileable band-limited noise in [-1, 1] (FFT filtered white noise). scale = feature size in pixels."""
    w = rng.standard_normal((N, N))
    fy = np.fft.fftfreq(N)[:, None] * aniso[1]
    fx = np.fft.fftfreq(N)[None, :] * aniso[0]
    f = np.sqrt(fx * fx + fy * fy)
    filt = np.exp(-(f * scale) ** 2 * 4.0)
    out = np.real(np.fft.ifft2(np.fft.fft2(w) * filt))
    out -= out.mean()
    return out / (np.abs(out).max() + 1e-9)


def scratches(count, length, width=1.0):
    img = np.zeros((N, N))
    for _ in range(count):
        x, y = rng.uniform(0, N, 2)
        a = rng.uniform(0, np.pi) if rng.random() < 0.4 else rng.normal(0.0, 0.25)
        l = rng.uniform(0.3, 1.0) * length
        t = np.linspace(0, l, int(l) + 1)
        xs = (x + np.cos(a) * t).astype(int) % N
        ys = (y + np.sin(a) * t).astype(int) % N
        img[ys, xs] = np.maximum(img[ys, xs], rng.uniform(0.4, 1.0))
    im = Image.fromarray((img * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(width * 0.6))
    return np.asarray(im).astype(float) / 255.0


def normal_from_height(h, strength):
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * strength
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * strength
    n = np.dstack([-dx, dy, np.ones_like(h)])
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    return Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8))


def rgb(a):
    return Image.fromarray(np.clip(a * 255, 0, 255).astype(np.uint8))


def steel(name, base, rough0, grime_amt):
    grain = noise(1.5, (0.08, 1.0))          # brushed streaks
    low = noise(90)
    mid = noise(18)
    sc = scratches(900, 60, 1.0) + scratches(200, 160, 0.8) * 0.6
    grime = np.clip(noise(60) * 0.8 + noise(12) * 0.35 - 0.15, 0, 1) * grime_amt
    lum = 1.0 + low * 0.06 + mid * 0.03 + grain * 0.025 + sc * 0.08 - grime * 0.45
    col = np.dstack([lum * base[0], lum * base[1], lum * base[2]])
    col[..., 0] += grime * 0.04
    rough = np.clip(rough0 + low * 0.07 + mid * 0.05 + grain * 0.03 - sc * 0.12 + grime * 0.35, 0.08, 1.0)
    metal = np.clip(1.0 - grime * 0.6, 0, 1)
    ao = np.clip(1.0 - grime * 0.25, 0, 1)
    h = grain * 0.15 + mid * 0.25 - sc * 0.8
    save(name, rgb(col), normal_from_height(h, 1.2), rgb(np.dstack([ao, rough, metal])))


def grey_fabric(name, src, target_mean=0.62, contrast=1.0):
    d = np.asarray(ph(src, 'diff')).astype(float) / 255.0
    l = d @ np.array([0.3, 0.55, 0.15])
    l = (l - l.mean()) * contrast + target_mean
    save(name, rgb(np.dstack([l, l, l])), ph(src, 'nor_gl'), ph(src, 'arm'))


def main():
    steel('steel', (0.66, 0.67, 0.70), 0.32, 0.55)
    steel('dark_steel', (0.24, 0.24, 0.26), 0.42, 0.8)
    m = acg('Chainmail004')
    op = np.asarray(m('Opacity').convert('L').resize((N, N))).astype(float) / 255.0
    c = np.asarray(m('Color').convert('RGB').resize((N, N))).astype(float) / 255.0
    c = c * (0.15 + 0.85 * op[..., None])
    rough = np.asarray(m('Roughness').convert('L').resize((N, N))).astype(float) / 255.0
    met = np.asarray(m('Metalness').convert('L').resize((N, N))).astype(float) / 255.0 * op
    ao = 0.35 + 0.65 * op
    save('mail', rgb(c), m('NormalGL').convert('RGB').resize((N, N)), rgb(np.dstack([ao, np.maximum(rough, 1 - op), met])))
    grey_fabric('wool', 'poly_wool_herringbone', 0.6, 1.3)
    grey_fabric('linen', 'rough_linen', 0.66, 1.6)
    grey_fabric('velvet', 'velour_velvet', 0.55, 1.4)
    save('leather', ph('brown_leather', 'diff'), ph('brown_leather', 'nor_gl'), ph('brown_leather', 'arm'))
    save('burlap', ph('hessian_230', 'diff'), ph('hessian_230', 'nor_gl'), ph('hessian_230', 'arm'))


main()
