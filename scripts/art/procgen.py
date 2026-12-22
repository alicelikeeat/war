"""
《辉砂战线》代码生成的 2D 素材：阵营徽记、阵营纹样、HUD 图标、战斗特效贴图、App 图标。
全部由几何形状和噪声算出来，不用任何外部图片。

运行：python3 scripts/art/procgen.py
需要：pip install pillow numpy

输出：
- War/Resources/Assets.xcassets/Brand/      emblem-*、pattern-*、icon-*（界面用）
- War/Resources/Assets.xcassets/FX.spriteatlas  proj-*、boom0..7、smoke、scorch、shock、spark（战斗特效）
- War/Resources/Assets.xcassets/AppIcon.appiconset/icon.png
- /tmp/war-art/tex/  emblem-*.png、pattern-*.png（给 render.py 贴到建筑上）
"""
import os, json, math, shutil
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
XC = os.path.join(ROOT, "War", "Resources", "Assets.xcassets")
TEX = "/tmp/war-art/tex"

FACTIONS = ["bastion", "tide", "echo", "canopy", "neon"]
PAL = {
    "bastion": dict(main="#FF8A3D", sub="#5B6470", acc="#F2E6D0", dark="#2E333A", glow="#FFC24A"),
    "tide":    dict(main="#2FC6F0", sub="#FF7A6B", acc="#EAFBFF", dark="#14506A", glow="#FFD36B"),
    "echo":    dict(main="#A66BFF", sub="#2A2440", acc="#4FFFE0", dark="#1C1830", glow="#4FFFE0"),
    "canopy":  dict(main="#5CC45A", sub="#7A5634", acc="#FFD75A", dark="#3B2A18", glow="#FFE27A"),
    "neon":    dict(main="#FF4FB4", sub="#2A1D4F", acc="#FFC94A", dark="#1A1236", glow="#FFC94A"),
}
OUTLINE = (24, 20, 28, 255)

def rgb(h, a=255):
    h = h.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), a)

def mix(c1, c2, t):
    return tuple(int(round(c1[i] * (1 - t) + c2[i] * t)) for i in range(4))

# ---------------------------------------------------------------- 资源目录

def imageset(folder, name, img, scale="3x"):
    d = os.path.join(folder, name + ".imageset")
    if os.path.isdir(d):
        shutil.rmtree(d)
    os.makedirs(d)
    fn = name + "@3x.png"
    img.save(os.path.join(d, fn), optimize=True)
    with open(os.path.join(d, "Contents.json"), "w") as f:
        json.dump({"images": [{"idiom": "universal", "scale": "1x"}, {"idiom": "universal", "scale": "2x"},
                              {"idiom": "universal", "filename": fn, "scale": "3x"}],
                   "info": {"author": "xcode", "version": 1}}, f, indent=2)

def folder(name, atlas=False):
    d = os.path.join(XC, name + (".spriteatlas" if atlas else ""))
    if os.path.isdir(d):
        shutil.rmtree(d)
    os.makedirs(d)
    info = {"info": {"author": "xcode", "version": 1}}
    if not atlas:
        info["properties"] = {"provides-namespace": False}
    with open(os.path.join(d, "Contents.json"), "w") as f:
        json.dump(info, f, indent=2)
    return d

# ---------------------------------------------------------------- 画图小工具（4 倍超采样）

SS = 4

class Pad:
    """在 size*SS 的画布上画，最后缩小，边缘自然抗锯齿。坐标用 0..1。"""
    def __init__(self, size):
        self.n = size * SS
        self.size = size
        self.img = Image.new("RGBA", (self.n, self.n), (0, 0, 0, 0))
        self.d = ImageDraw.Draw(self.img)

    def P(self, pts):
        return [(x * self.n, y * self.n) for (x, y) in pts]

    def poly(self, pts, fill, outline=None, w=0.0):
        self.d.polygon(self.P(pts), fill=fill)
        if outline is not None and w > 0:
            pp = self.P(pts)
            self.d.line(pp + [pp[0]], fill=outline, width=max(1, int(w * self.n)), joint="curve")

    def circle(self, cx, cy, r, fill=None, outline=None, w=0.0):
        n = self.n
        self.d.ellipse([(cx - r) * n, (cy - r) * n, (cx + r) * n, (cy + r) * n], fill=fill,
                       outline=outline, width=max(1, int(w * n)) if outline is not None else 0)

    def line(self, pts, fill, w):
        self.d.line(self.P(pts), fill=fill, width=max(1, int(w * self.n)), joint="curve")

    def arc(self, cx, cy, r, a0, a1, fill, w):
        n = self.n
        self.d.arc([(cx - r) * n, (cy - r) * n, (cx + r) * n, (cy + r) * n], a0, a1, fill=fill, width=max(1, int(w * n)))

    def done(self):
        return self.img.resize((self.size, self.size), Image.LANCZOS)

def ngon(cx, cy, r, n, rot=0.0):
    return [(cx + r * math.cos(rot + i * math.tau / n), cy + r * math.sin(rot + i * math.tau / n)) for i in range(n)]

def starpts(cx, cy, ro, ri, n, rot=-math.pi / 2):
    out = []
    for i in range(n * 2):
        r = ro if i % 2 == 0 else ri
        a = rot + i * math.pi / n
        out.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return out

def vgrad(img, top, bottom):
    """把不透明区域换成竖向渐变色（保留 alpha）。"""
    a = np.asarray(img).astype(np.float32)
    H = a.shape[0]
    t = np.linspace(0, 1, H)[:, None]
    for i in range(3):
        a[..., i] = top[i] * (1 - t) + bottom[i] * t
    return Image.fromarray(a.astype(np.uint8))

def shape_layer(size, draw, color_top, color_bottom):
    p = Pad(size)
    draw(p, (255, 255, 255, 255))
    return vgrad(p.done(), color_top, color_bottom)

def over(base, top):
    base.alpha_composite(top)
    return base

def outline_of(img, px, color=OUTLINE):
    a = img.split()[3]
    dil = a.filter(ImageFilter.MaxFilter(px * 2 + 1))
    o = Image.new("RGBA", img.size, color)
    o.putalpha(dil)
    return o

# ---------------------------------------------------------------- 阵营徽记

def badge_shape(f):
    """徽记底板形状：每个阵营一种。"""
    if f == "bastion":
        return lambda p, c: p.poly(ngon(0.5, 0.5, 0.44, 6, 0), c)
    if f == "tide":
        return lambda p, c: p.circle(0.5, 0.5, 0.42, fill=c)
    if f == "echo":
        return lambda p, c: p.poly([(0.5, 0.05), (0.93, 0.5), (0.5, 0.95), (0.07, 0.5)], c)
    if f == "canopy":
        def leaf(p, c):
            pts = []
            for i in range(41):
                t = i / 40
                a = math.pi * t
                pts.append((0.5 - 0.4 * math.sin(a) * (1 - 0.15 * t), 0.08 + 0.84 * t ** 1.08))
            for i in range(41):
                t = 1 - i / 40
                a = math.pi * t
                pts.append((0.5 + 0.4 * math.sin(a) * (1 - 0.15 * t), 0.08 + 0.84 * t ** 1.08))
            p.poly(pts, c)
        return leaf
    return lambda p, c: p.poly(starpts(0.5, 0.52, 0.47, 0.33, 8, -math.pi / 2), c)

def emblem_symbol(f, p):
    pal = PAL[f]
    acc, glow, dark, sub = rgb(pal["acc"]), rgb(pal["glow"]), rgb(pal["dark"]), rgb(pal["sub"])
    if f == "bastion":
        # 工字钢 + 四颗铆钉 + 底部警示斜纹
        p.poly([(0.33, 0.24), (0.67, 0.24), (0.67, 0.32), (0.55, 0.32), (0.55, 0.62), (0.67, 0.62), (0.67, 0.7),
                (0.33, 0.7), (0.33, 0.62), (0.45, 0.62), (0.45, 0.32), (0.33, 0.32)], acc, OUTLINE, 0.018)
        for (x, y) in ((0.24, 0.5), (0.76, 0.5), (0.36, 0.17), (0.64, 0.17)):
            p.circle(x, y, 0.035, fill=dark)
        for i in range(5):
            x = 0.3 + i * 0.1
            p.poly([(x, 0.76), (x + 0.05, 0.76), (x + 0.0, 0.84), (x - 0.05, 0.84)], dark)
    elif f == "tide":
        # 珊瑚色的太阳 + 三道浪
        p.circle(0.62, 0.34, 0.1, fill=sub)
        for i, y in enumerate((0.47, 0.59, 0.71)):
            pts = []
            for j in range(33):
                t = j / 32
                x = 0.2 + 0.6 * t
                pts.append((x, y + 0.035 * math.sin(t * math.tau * 1.5 + i)))
            p.line(pts, acc, 0.055 - i * 0.008)
    elif f == "echo":
        # 中线两侧镜像的折角，一半实一半虚
        p.line([(0.5, 0.16), (0.5, 0.84)], acc, 0.02)
        for i, y in enumerate((0.34, 0.5, 0.66)):
            p.poly([(0.47, y - 0.08), (0.47, y + 0.08), (0.3 - i * 0.02, y)], acc)
            p.poly([(0.53, y - 0.08), (0.53, y + 0.08), (0.7 + i * 0.02, y)], (acc[0], acc[1], acc[2], 110))
    elif f == "canopy":
        # 年轮 + 一株两叶的芽
        for r in (0.13, 0.2, 0.27):
            p.arc(0.5, 0.66, r, 200, 340, (dark[0], dark[1], dark[2], 170), 0.022)
        p.line([(0.5, 0.66), (0.5, 0.3)], acc, 0.035)
        p.poly([(0.5, 0.42), (0.34, 0.3), (0.3, 0.38), (0.42, 0.46)], acc)
        p.poly([(0.5, 0.36), (0.68, 0.22), (0.72, 0.31), (0.58, 0.4)], acc)
    else:
        # 聚光灯光锥 + 金色五角星
        p.poly([(0.5, 0.06), (0.24, 0.62), (0.76, 0.62)], (255, 255, 255, 60))
        p.poly(starpts(0.5, 0.52, 0.22, 0.09, 5), glow, OUTLINE, 0.016)
        for (x, y, r) in ((0.27, 0.3, 0.03), (0.75, 0.33, 0.025), (0.7, 0.75, 0.02)):
            p.poly(starpts(x, y, r * 1.8, r * 0.5, 4, 0), acc)

def emblem(f, size):
    pal = PAL[f]
    base = shape_layer(size, badge_shape(f), mix(rgb(pal["main"]), (255, 255, 255, 255), 0.18), mix(rgb(pal["main"]), (0, 0, 0, 255), 0.22))
    out = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    out = over(out, outline_of(base, max(2, size // 40)))
    out = over(out, base)
    # 内圈高光
    p = Pad(size)
    badge_shape(f)(p, (255, 255, 255, 40))
    hl = p.done().crop((0, 0, size, size // 2))
    tmp = Image.new("RGBA", (size, size), (0, 0, 0, 0)); tmp.paste(hl, (0, 0))
    a = np.asarray(tmp).copy(); a[..., 3] = (a[..., 3] * np.asarray(base)[..., 3] / 255).astype(np.uint8)
    out = over(out, Image.fromarray(a))
    p = Pad(size)
    emblem_symbol(f, p)
    return over(out, p.done())

# ---------------------------------------------------------------- 阵营纹样（无缝平铺）

def pattern_mask(f, n=256):
    """白色图案在黑底上，周期能整除 n，所以能无缝平铺。"""
    big = Image.new("L", (n * 3 * SS, n * 3 * SS), 0)
    d = ImageDraw.Draw(big)
    S = n * SS
    def P(x, y):
        return (x * SS + S, y * SS + S)
    if f == "bastion":   # 防滑钢板：交错的豆形凸起
        step = 32
        for gy in range(-2, n // step + 2):
            for gx in range(-2, n // step + 2):
                cx, cy = gx * step + step / 2, gy * step + step / 2
                horiz = (gx + gy) % 2 == 0
                w, h = (12, 4) if horiz else (4, 12)
                x0, y0 = P(cx - w, cy - h); x1, y1 = P(cx + w, cy + h)
                d.ellipse([x0, y0, x1, y1], fill=255)
    elif f == "tide":    # 鱼鳞浪纹
        step = 32
        for gy in range(-2, n // 16 + 2):
            for gx in range(-2, n // step + 2):
                cx = gx * step + (step / 2 if gy % 2 else 0); cy = gy * 16
                x0, y0 = P(cx - 16, cy - 16); x1, y1 = P(cx + 16, cy + 16)
                d.arc([x0, y0, x1, y1], 0, 180, fill=255, width=3 * SS)
    elif f == "echo":    # 三角切面：交替深浅
        step = 32
        for gy in range(-2, n // step + 2):
            for gx in range(-2, n // step + 2):
                x, y = gx * step, gy * step
                a = [P(x, y), P(x + step, y), P(x, y + step)]
                b = [P(x + step, y), P(x + step, y + step), P(x, y + step)]
                d.polygon(a, fill=150 if (gx + gy) % 2 else 60)
                d.polygon(b, fill=60 if (gx + gy) % 2 else 200)
    elif f == "canopy":  # 蜂巢六边形描边
        r = 16
        dx, dy = r * math.sqrt(3), r * 1.5
        # 让周期整除 n：用 n/8 的横向周期近似
        dx = n / round(n / dx); dy = n / round(n / dy / 2) / 1.0 * 1.0
        rows = int(n / dy) + 4
        for gy in range(-2, rows):
            for gx in range(-2, int(n / dx) + 3):
                cx = gx * dx + (dx / 2 if gy % 2 else 0); cy = gy * dy
                pts = [P(cx + r * math.cos(math.pi / 6 + i * math.pi / 3), cy + r * math.sin(math.pi / 6 + i * math.pi / 3)) for i in range(6)]
                d.line(pts + [pts[0]], fill=255, width=3 * SS)
    else:                # 半调圆点，夹着小星星
        step = 32
        for gy in range(-2, n // step + 2):
            for gx in range(-2, n // step + 2):
                cx, cy = gx * step + (step / 2 if gy % 2 else 0), gy * step
                if (gx + gy) % 3 == 0:
                    pts = [P(cx + (7 if i % 2 == 0 else 2.6) * math.cos(-math.pi / 2 + i * math.pi / 5),
                             cy + (7 if i % 2 == 0 else 2.6) * math.sin(-math.pi / 2 + i * math.pi / 5)) for i in range(10)]
                    d.polygon(pts, fill=255)
                else:
                    x0, y0 = P(cx - 4, cy - 4); x1, y1 = P(cx + 4, cy + 4)
                    d.ellipse([x0, y0, x1, y1], fill=200)
    tile = big.crop((S, S, 2 * S, 2 * S)).resize((n, n), Image.LANCZOS)
    return tile

def pattern_ui(f, n=256):
    m = np.asarray(pattern_mask(f, n)).astype(np.float32) / 255.0
    c = rgb(PAL[f]["acc"])
    a = np.zeros((n, n, 4), np.uint8)
    a[..., 0], a[..., 1], a[..., 2] = c[0], c[1], c[2]
    a[..., 3] = (m * 255).astype(np.uint8)
    return Image.fromarray(a)

# ---------------------------------------------------------------- HUD 图标

def icon_ore(size):
    """辉砂：一颗切面分明的金色晶体，旁边一颗小的。"""
    p = Pad(size)
    gold, light, deep = rgb("#FFC94A"), rgb("#FFF0B0"), rgb("#D9861C")
    def gem(cx, cy, w, h, s):
        top, mid, bot = cy - h * 0.5, cy - h * 0.12, cy + h * 0.5
        out = [(cx - w, mid), (cx - w * 0.55, top), (cx + w * 0.55, top), (cx + w, mid), (cx, bot)]
        p.poly(out, gold, OUTLINE, 0.045 * s)
        p.poly([(cx - w, mid), (cx + w, mid), (cx, bot)], deep)                       # 下半暗面
        p.poly([(cx - w * 0.55, top), (cx + w * 0.55, top), (cx + w * 0.25, mid), (cx - w * 0.25, mid)], light)  # 台面高光
        p.poly([(cx - w * 0.25, mid), (cx + w * 0.25, mid), (cx, bot)], gold)
        p.line(out + [out[0]], OUTLINE, 0.045 * s)
    gem(0.7, 0.66, 0.16, 0.36, 0.7)
    gem(0.42, 0.5, 0.32, 0.7, 1.0)
    return p.done()

def icon_power(size):
    p = Pad(size)
    p.circle(0.5, 0.5, 0.4, fill=None, outline=rgb("#5FE3A1"), w=0.07)
    p.poly([(0.56, 0.12), (0.3, 0.55), (0.48, 0.55), (0.42, 0.88), (0.7, 0.42), (0.52, 0.42)], rgb("#C9FFDF"), OUTLINE, 0.04)
    return p.done()

def icon_pop(size):
    p = Pad(size)
    c, c2 = rgb("#EAF2FF"), rgb("#9DB2D6")
    for (cx, col, s) in ((0.34, c2, 0.85), (0.6, c, 1.0)):
        p.circle(cx, 0.36, 0.13 * s, fill=col, outline=OUTLINE, w=0.035)
        p.poly([(cx - 0.2 * s, 0.86), (cx - 0.16 * s, 0.58), (cx + 0.16 * s, 0.58), (cx + 0.2 * s, 0.86)], col, OUTLINE, 0.035)
        p.poly([(cx - 0.15 * s, 0.32), (cx + 0.15 * s, 0.32), (cx + 0.1 * s, 0.22), (cx - 0.1 * s, 0.22)], col)  # 头盔沿
    return p.done()

# ---------------------------------------------------------------- 噪声

def value_noise(n, cells, seed):
    rng = np.random.default_rng(seed)
    g = rng.random((cells + 1, cells + 1))
    g[-1, :] = g[0, :]; g[:, -1] = g[:, 0]
    x = np.linspace(0, cells, n, endpoint=False)
    i = x.astype(int); t = x - i
    t = t * t * (3 - 2 * t)
    a = g[i][:, i]; b = g[i][:, i + 1]; c = g[i + 1][:, i]; d = g[i + 1][:, i + 1]
    tx = t[None, :]; ty = t[:, None]
    return (a * (1 - tx) + b * tx) * (1 - ty) + (c * (1 - tx) + d * tx) * ty

def fbm(n, seed, octaves=4, base=4):
    out = np.zeros((n, n)); amp = 1.0; tot = 0
    for o in range(octaves):
        out += value_noise(n, base * 2 ** o, seed + o * 13) * amp
        tot += amp; amp *= 0.5
    return out / tot

def radial(n):
    y, x = np.mgrid[0:n, 0:n].astype(np.float32)
    c = (n - 1) / 2
    return np.sqrt((x - c) ** 2 + (y - c) ** 2) / c, np.arctan2(y - c, x - c)

def ramp(t, stops):
    """t∈[0,1] → RGBA，stops: [(pos, (r,g,b,a)), ...]"""
    out = np.zeros(t.shape + (4,), np.float32)
    for k in range(len(stops) - 1):
        p0, c0 = stops[k]; p1, c1 = stops[k + 1]
        m = (t >= p0) & (t <= p1)
        u = ((t - p0) / max(1e-6, p1 - p0))[m][:, None]
        out[m] = np.array(c0, np.float32) * (1 - u) + np.array(c1, np.float32) * u
    out[t > stops[-1][0]] = stops[-1][1]
    return out

def to_img(a):
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))

# ---------------------------------------------------------------- 战斗特效

def boom_frame(i, frames=8, n=128):
    """火球：前几帧白热扩张，后几帧变成翻滚的烟。"""
    t = i / (frames - 1)
    r, ang = radial(n)
    nz = fbm(n, 77 + i * 3, 4, 3)
    radius = 0.35 + 0.6 * (1 - (1 - t) ** 2)
    edge = radius * (0.78 + 0.35 * nz)
    inside = np.clip((edge - r) / 0.12, 0, 1)
    heat = np.clip((1 - r / np.maximum(edge, 1e-3)) * (1.2 - t * 1.1) + nz * 0.25 - t * 0.2, 0, 1)
    col = ramp(heat, [(0.0, (60, 40, 40, 255)), (0.25, (150, 70, 40, 255)), (0.5, (255, 130, 40, 255)),
                      (0.75, (255, 210, 90, 255)), (1.0, (255, 250, 220, 255))])
    smoke = np.clip(t * 1.4 - 0.25, 0, 1)
    grey = np.stack([70 + nz * 50] * 3 + [np.full_like(nz, 255)], -1)
    col = col * (1 - smoke * (1 - heat)[..., None] * 0.9) + grey * (smoke * (1 - heat))[..., None] * 0.9
    alpha = inside * (1 - max(0, t - 0.6) / 0.4 * 0.85)
    col[..., 3] = alpha * 255
    return to_img(col)

def smoke(n=64):
    r, _ = radial(n)
    nz = fbm(n, 5, 4, 3)
    a = np.clip((0.95 - r - (1 - nz) * 0.5) / 0.3, 0, 1)
    v = 120 + nz * 80
    return to_img(np.stack([v, v * 0.97, v * 0.93, a * 200], -1))

def scorch(n=128):
    r, ang = radial(n)
    nz = fbm(n, 21, 5, 4)
    edge = 0.62 + 0.35 * (nz - 0.5) * 2
    a = np.clip((edge - r) / 0.18, 0, 1) * (0.55 + 0.45 * nz)
    v = 30 + nz * 25
    return to_img(np.stack([v * 1.05, v * 0.9, v * 0.8, a * 235], -1))

def shock(n=128):
    r, ang = radial(n)
    ringv = np.exp(-((r - 0.82) / 0.07) ** 2)
    nz = fbm(n, 9, 3, 6)
    a = ringv * (0.7 + 0.3 * nz)
    return to_img(np.stack([np.full_like(a, 255), np.full_like(a, 245), np.full_like(a, 220), a * 255], -1))

def spark(n=32):
    p = Pad(n)
    p.poly(starpts(0.5, 0.5, 0.48, 0.1, 4, 0), (255, 255, 255, 255))
    img = p.done()
    return over(img.filter(ImageFilter.GaussianBlur(1.2)), img)

def projectile(f, n=48):
    """阵营弹头：朝右（+x）画，游戏里按飞行方向转。"""
    pal = PAL[f]
    p = Pad(n)
    main, acc, glow = rgb(pal["main"]), rgb(pal["acc"]), rgb(pal["glow"])
    if f == "bastion":    # 铆钉弹：粗短的钢弹 + 橙色尾焰
        p.poly([(0.08, 0.44), (0.4, 0.4), (0.4, 0.6), (0.08, 0.56)], (glow[0], glow[1], glow[2], 140))
        p.poly([(0.38, 0.36), (0.72, 0.36), (0.9, 0.5), (0.72, 0.64), (0.38, 0.64)], rgb("#C7CCD4"), OUTLINE, 0.05)
        p.line([(0.5, 0.36), (0.5, 0.64)], main, 0.06)
    elif f == "tide":     # 水弹：圆头水滴拖尾
        p.poly([(0.06, 0.5), (0.55, 0.36), (0.55, 0.64)], (acc[0], acc[1], acc[2], 120))
        p.circle(0.64, 0.5, 0.17, fill=main, outline=OUTLINE, w=0.045)
        p.circle(0.69, 0.44, 0.05, fill=acc)
    elif f == "echo":     # 棱镜碎片：细长的青色三角
        p.poly([(0.06, 0.5), (0.5, 0.44), (0.5, 0.56)], (acc[0], acc[1], acc[2], 110))
        p.poly([(0.42, 0.36), (0.94, 0.5), (0.42, 0.64), (0.52, 0.5)], acc, OUTLINE, 0.04)
    elif f == "canopy":   # 带翅的种子
        p.poly([(0.1, 0.3), (0.55, 0.47), (0.3, 0.5)], (main[0], main[1], main[2], 200))
        p.poly([(0.1, 0.7), (0.55, 0.53), (0.3, 0.5)], (main[0], main[1], main[2], 200))
        p.circle(0.64, 0.5, 0.14, fill=rgb("#8A5A2E"), outline=OUTLINE, w=0.045)
    else:                 # 金星火花
        p.poly([(0.06, 0.5), (0.5, 0.4), (0.5, 0.6)], (main[0], main[1], main[2], 150))
        p.poly(starpts(0.66, 0.5, 0.26, 0.11, 5), glow, OUTLINE, 0.04)
    img = p.done()
    return over(img.filter(ImageFilter.GaussianBlur(1.5)), img)

# ---------------------------------------------------------------- App 图标

def app_icon(n=1024):
    y, x = np.mgrid[0:n, 0:n].astype(np.float32) / n
    bg = ramp(np.clip(y * 0.9 + 0.05, 0, 1), [(0, (34, 26, 48, 255)), (1, (14, 12, 22, 255))])
    r = np.sqrt((x - 0.5) ** 2 + (y - 0.56) ** 2)
    glowa = np.clip(1 - r / 0.5, 0, 1) ** 2
    bg[..., 0] += glowa * 140; bg[..., 1] += glowa * 90; bg[..., 2] += glowa * 20
    img = to_img(bg)
    # 五枚徽记围成一圈
    for i, f in enumerate(FACTIONS):
        a = -math.pi / 2 + i * math.tau / 5
        e = emblem(f, 230)
        cx, cy = 0.5 + 0.33 * math.cos(a), 0.54 + 0.31 * math.sin(a)
        img.alpha_composite(e, (int(cx * n - 115), int(cy * n - 115)))
    # 中央辉砂晶簇
    c = icon_ore(420)
    img.alpha_composite(c, (n // 2 - 210, int(n * 0.54) - 230))
    return img.convert("RGB")

# ---------------------------------------------------------------- 主流程

if __name__ == "__main__":
    os.makedirs(TEX, exist_ok=True)
    brand = folder("Brand")
    for f in FACTIONS:
        e = emblem(f, 192)
        imageset(brand, "emblem-" + f, e)
        emblem(f, 512).save(os.path.join(TEX, "emblem-%s.png" % f))
        imageset(brand, "pattern-" + f, pattern_ui(f, 256))
        pattern_mask(f, 512).save(os.path.join(TEX, "pattern-%s.png" % f))
    imageset(brand, "icon-ore", icon_ore(72))
    imageset(brand, "icon-power", icon_power(72))
    imageset(brand, "icon-pop", icon_pop(72))

    fx = folder("FX", atlas=True)
    for i in range(8):
        imageset(fx, "boom%d" % i, boom_frame(i))
    imageset(fx, "smoke", smoke())
    imageset(fx, "scorch", scorch())
    imageset(fx, "shock", shock())
    imageset(fx, "spark", spark())
    for f in FACTIONS:
        imageset(fx, "proj-" + f, projectile(f))

    app_icon().save(os.path.join(XC, "AppIcon.appiconset", "icon.png"), optimize=True)
    print("ok")
