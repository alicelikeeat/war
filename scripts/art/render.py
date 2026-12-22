"""
《辉砂战线》3D 预渲染：用 Blender（bpy 模块）程序化搭低多边形模型，渲染成精灵图，
写进 War/Resources/Assets.xcassets 里的 sprite atlas。

运行：python3 scripts/art/render.py [--only bastion] [--quick]
需要：pip install bpy pillow numpy

约定（和 War/Game/Textures.swift 的 SpriteBank 一致，改这里要一起改那边）：
- 1 个 Blender 单位 = 地图 1 格 = 24 pt；贴图按 @3x 输出，1 格 = 72 px。
- 相机正交，仰角 ELEV（从地平线算），从南往北看；光从左上（西北）来。
- 单位：16 个朝向，第 k 张朝向场景角度 k*22.5°（0 = 向右，逆时针）。
  画框边长 = 单位半径 * 2 * UNIT_FRAME 格，地面原点在画面正中。
- 建筑：一张图，宽 = 占地 * BLD_W 格，高 = 占地 * BLD_H 格，
  占地中心在横向正中、纵向 BLD_ANCHOR_Y 处（从下往上的比例）。
  模型沿 Y 拉长 1/sin(ELEV)，让地面上的占地看起来是正方形，和俯视地形对齐。
"""
import bpy, bmesh, math, os, sys, json, shutil, argparse
from mathutils import Vector, Euler
import numpy as np
from PIL import Image, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
XC = os.path.join(ROOT, "War", "Resources", "Assets.xcassets")
TMP = "/tmp/war-art"

ELEV = 52.0
DIRS = 16
UNIT_FRAME = 1.9
BLD_W, BLD_H, BLD_ANCHOR_Y = 1.24, 1.62, 0.38
PX_PER_CELL = 72

FACTIONS = ["bastion", "tide", "echo", "canopy", "neon"]
ROLES = ["harvester", "infantry", "antiArmor", "tank", "artillery", "special", "commander"]
ROLE_RADIUS = {"harvester": 0.55, "infantry": 0.25, "antiArmor": 0.25, "tank": 0.45,
               "artillery": 0.45, "special": 0.5, "commander": 0.4}
ROLE_SCALE = {"harvester": 1.1, "infantry": 1.45, "antiArmor": 1.45, "tank": 1.25,
              "artillery": 1.2, "special": 1.25, "commander": 1.25}
ROLE_FRAME = {"infantry": 2.7, "antiArmor": 2.7, "commander": 2.4}
BUILDINGS = [("hq", 3), ("power", 2), ("refinery", 3), ("barracks", 2), ("factory", 3),
             ("turret", 1), ("radar", 2), ("tech", 2)]

def hexc(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4))

def lin(c):
    return tuple(((x + 0.055) / 1.055) ** 2.4 if x > 0.04045 else x / 12.92 for x in c)

PAL = {
    "bastion": dict(main="#FF8A3D", sub="#5B6470", acc="#F2E6D0", dark="#2E333A", glow="#FFC24A", glass="#7FD3FF"),
    "tide":    dict(main="#2FC6F0", sub="#FF7A6B", acc="#EAFBFF", dark="#14506A", glow="#FFD36B", glass="#EAFBFF"),
    "echo":    dict(main="#A66BFF", sub="#2A2440", acc="#4FFFE0", dark="#1C1830", glow="#4FFFE0", glass="#4FFFE0"),
    "canopy":  dict(main="#5CC45A", sub="#7A5634", acc="#FFD75A", dark="#3B2A18", glow="#FFE27A", glass="#C8FFB0"),
    "neon":    dict(main="#FF4FB4", sub="#2A1D4F", acc="#FFC94A", dark="#1A1236", glow="#FFC94A", glass="#FFF6C9"),
}
SAND = "#FFB52E"

# ---------------------------------------------------------------- 场景

def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    PARTS.clear(); MATS.clear()
    s = bpy.context.scene
    s.render.engine = "CYCLES"
    s.cycles.device = "CPU"
    s.cycles.samples = ARGS.samples
    s.cycles.use_adaptive_sampling = True
    s.cycles.use_denoising = True
    s.cycles.max_bounces = 4
    s.cycles.diffuse_bounces = 2
    s.cycles.glossy_bounces = 1
    s.cycles.transmission_bounces = 1
    s.render.film_transparent = True
    s.render.image_settings.file_format = "PNG"
    s.render.image_settings.color_mode = "RGBA"
    s.view_settings.view_transform = "Standard"
    s.view_settings.look = "None"
    s.render.threads_mode = "AUTO"
    # 天光
    w = bpy.data.worlds.new("w"); s.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (*lin(hexc("#BFD6EE")), 1)
    bg.inputs[1].default_value = 0.42
    # 太阳：左上
    sun = bpy.data.lights.new("sun", "SUN"); sun.energy = 4.2; sun.angle = math.radians(6)
    sun.color = lin(hexc("#FFF1DA"))
    so = bpy.data.objects.new("sun", sun); s.collection.objects.link(so)
    so.rotation_euler = Vector((0.42, -0.5, -1.9)).normalized().to_track_quat("-Z", "Y").to_euler()
    # 补光：右下，冷色，不投影
    fill = bpy.data.lights.new("fill", "SUN"); fill.energy = 0.7; fill.color = lin(hexc("#A9C8FF"))
    try:
        fill.use_shadow = False
    except Exception:
        pass
    fo = bpy.data.objects.new("fill", fill); s.collection.objects.link(fo)
    fo.rotation_euler = Vector((-0.6, 0.8, -0.9)).normalized().to_track_quat("-Z", "Y").to_euler()
    # 地面：只接影子
    bpy.ops.mesh.primitive_plane_add(size=40)
    g = bpy.context.object; g.name = "ground"; g.is_shadow_catcher = True
    # 相机
    cam = bpy.data.cameras.new("cam"); cam.type = "ORTHO"
    co = bpy.data.objects.new("cam", cam); s.collection.objects.link(co); s.camera = co
    return s, co

def aim_camera(co, target, scale, res_x, res_y, shift_y=0.0):
    e = math.radians(ELEV)
    d = 30
    co.location = Vector((target[0], target[1] - d * math.cos(e), target[2] + d * math.sin(e)))
    co.rotation_euler = Euler((math.pi / 2 - e, 0, 0), "XYZ")
    co.data.ortho_scale = scale
    co.data.shift_y = shift_y
    co.data.clip_end = 100
    s = bpy.context.scene
    s.render.resolution_x = res_x; s.render.resolution_y = res_y; s.render.resolution_percentage = 100

# ---------------------------------------------------------------- 材质

MATS = {}

def mat(name, color, rough=0.55, metal=0.0, emit=0.0, alpha=1.0):
    key = (name, color, rough, metal, emit, alpha)
    if key in MATS:
        return MATS[key]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    p = m.node_tree.nodes["Principled BSDF"]
    c = lin(hexc(color))
    p.inputs["Base Color"].default_value = (*c, 1)
    p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal
    if emit > 0:
        p.inputs["Emission Color"].default_value = (*c, 1)
        p.inputs["Emission Strength"].default_value = emit
    if alpha < 1:
        p.inputs["Alpha"].default_value = alpha
    MATS[key] = m
    return m

TEX = os.path.join(TMP, "tex")   # procgen.py 生成的徽记和纹样

def _img(path):
    name = os.path.basename(path)
    if name in bpy.data.images:
        return bpy.data.images[name]
    return bpy.data.images.load(path)

def patmat(f, color, rough=0.55, metal=0.0, strength=0.55, scale=0.9):
    """阵营纹样墙面：底色上叠一层代码生成的无缝纹样（深浅交替），盒式投影。"""
    key = ("pat", f, color, rough, metal, strength, scale)
    if key in MATS:
        return MATS[key]
    m = bpy.data.materials.new(f + "pat")
    m.use_nodes = True
    nt = m.node_tree
    p = nt.nodes["Principled BSDF"]
    p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal
    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp = nt.nodes.new("ShaderNodeMapping"); mp.inputs["Scale"].default_value = (scale, scale, scale)
    it = nt.nodes.new("ShaderNodeTexImage"); it.image = _img(os.path.join(TEX, "pattern-%s.png" % f))
    it.projection = "BOX"; it.projection_blend = 0.25
    it.image.colorspace_settings.name = "Non-Color"
    mx = nt.nodes.new("ShaderNodeMix"); mx.data_type = "RGBA"; mx.blend_type = "MIX"
    c = lin(hexc(color))
    lum = 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2]
    # 亮色墙压暗一点，暗色墙提亮一点，纹样都看得见
    alt = tuple(min(1.0, x * 0.72) for x in c) if lum > 0.08 else tuple(min(1.0, x * 1.9 + 0.035) for x in c)
    mx.inputs[6].default_value = (*c, 1)
    mx.inputs[7].default_value = (*alt, 1)
    mul = nt.nodes.new("ShaderNodeMath"); mul.operation = "MULTIPLY"; mul.inputs[1].default_value = strength
    L = nt.links
    L.new(tc.outputs["Object"], mp.inputs["Vector"])
    L.new(mp.outputs["Vector"], it.inputs["Vector"])
    L.new(it.outputs["Color"], mul.inputs[0])
    L.new(mul.outputs[0], mx.inputs[0])
    L.new(mx.outputs[2], p.inputs["Base Color"])
    MATS[key] = m
    return m

def emblem_mat(f):
    key = ("emblem", f)
    if key in MATS:
        return MATS[key]
    m = bpy.data.materials.new(f + "emblem")
    m.use_nodes = True
    nt = m.node_tree
    p = nt.nodes["Principled BSDF"]
    p.inputs["Roughness"].default_value = 0.45
    it = nt.nodes.new("ShaderNodeTexImage"); it.image = _img(os.path.join(TEX, "emblem-%s.png" % f))
    it.interpolation = "Cubic"
    nt.links.new(it.outputs["Color"], p.inputs["Base Color"])
    nt.links.new(it.outputs["Color"], p.inputs["Emission Color"])
    p.inputs["Emission Strength"].default_value = 0.25
    nt.links.new(it.outputs["Alpha"], p.inputs["Alpha"])
    MATS[key] = m
    return m

def roof_emblem(k, size, loc):
    bpy.ops.mesh.primitive_plane_add(size=size, location=loc)
    return _fin(bpy.context.object, emblem_mat(k.f))

def emblem_plate(k, size, loc, lean=0.45):
    """阵营徽记牌：立在建筑正面，往后仰一点，从斜上方看得更正。"""
    bpy.ops.mesh.primitive_plane_add(size=size, location=loc, rotation=(math.pi / 2 - lean, 0, 0))
    return _fin(bpy.context.object, emblem_mat(k.f))

class Kit:
    """一个阵营的造型工具箱：同一种“块”在不同阵营长得不一样。"""
    def __init__(self, f):
        self.f = f
        p = PAL[f]
        self.p = p
        self.M = mat(f + "main", p["main"], 0.45, 0.1)
        self.S = mat(f + "sub", p["sub"], 0.6, 0.35 if f in ("bastion", "echo") else 0.0)
        self.A = mat(f + "acc", p["acc"], 0.5)
        self.D = mat(f + "dark", p["dark"], 0.7)
        self.G = mat(f + "glow", p["glow"], 0.3, 0, 3.0)
        self.GL = mat(f + "glass", p["glass"], 0.08, 0, 0.8)
        self.SAND = mat("sand", SAND, 0.25, 0, 1.1)
        self.TREAD = mat("tread", "#24272C", 0.8)
        self.SKIN = mat("skin", "#F2C9A8", 0.6)
        self.WOOD = mat("wood", "#7A5634", 0.8)
        # 墙面带阵营纹样的版本
        wall_hex = {"bastion": p["main"], "tide": p["acc"], "echo": p["sub"], "canopy": "#7A5634", "neon": p["sub"]}[f]
        self.WP = patmat(f, wall_hex, 0.55, 0.3 if f == "echo" else 0.05)
        self.SP = patmat(f, p["sub"], 0.6, 0.35 if f in ("bastion", "echo") else 0.0)
        self.MP = patmat(f, p["main"], 0.45, 0.1)

# ---------------------------------------------------------------- 几何积木

PARTS = []

def _fin(o, m, bevel=0.0, seg=1, smooth=False, parent=None):
    if m is not None:
        o.data.materials.append(m)
    if bevel > 0:
        b = o.modifiers.new("b", "BEVEL"); b.width = bevel; b.segments = seg; b.limit_method = "ANGLE"
    if smooth:
        for poly in o.data.polygons:
            poly.use_smooth = True
    PARTS.append(o)
    return o

def box(sx, sy, sz, loc, m, bevel=0.0, seg=1, rot=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc, rotation=rot)
    o = bpy.context.object; o.scale = (sx, sy, sz)
    bpy.ops.object.transform_apply(scale=True)
    return _fin(o, m, bevel, seg)

def cyl(r, h, loc, m, n=16, rot=(0, 0, 0), bevel=0.0, smooth=False, r2=None):
    if r2 is None:
        bpy.ops.mesh.primitive_cylinder_add(vertices=n, radius=r, depth=h, location=loc, rotation=rot)
    else:
        bpy.ops.mesh.primitive_cone_add(vertices=n, radius1=r, radius2=r2, depth=h, location=loc, rotation=rot)
    o = bpy.context.object
    return _fin(o, m, bevel, 1, smooth)

def cone(r, h, loc, m, n=16, rot=(0, 0, 0), r2=0.0):
    bpy.ops.mesh.primitive_cone_add(vertices=n, radius1=r, radius2=r2, depth=h, location=loc, rotation=rot)
    return _fin(bpy.context.object, m)

def ball(r, loc, m, scale=(1, 1, 1), sub=2, smooth=True, ico=False):
    if ico:
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=sub, radius=r, location=loc)
    else:
        bpy.ops.mesh.primitive_uv_sphere_add(segments=16, ring_count=10, radius=r, location=loc)
    o = bpy.context.object; o.scale = scale
    bpy.ops.object.transform_apply(scale=True)
    return _fin(o, m, smooth=smooth)

def star(r_out, r_in, h, loc, m, points=5, rot=(0, 0, 0)):
    bm = bmesh.new()
    vs_top, vs_bot = [], []
    for i in range(points * 2):
        a = math.pi / 2 + i * math.pi / points
        r = r_out if i % 2 == 0 else r_in
        vs_bot.append(bm.verts.new((r * math.cos(a), r * math.sin(a), -h / 2)))
        vs_top.append(bm.verts.new((r * math.cos(a), r * math.sin(a), h / 2)))
    bm.faces.new(vs_top); bm.faces.new(list(reversed(vs_bot)))
    n = len(vs_top)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((vs_bot[i], vs_bot[j], vs_top[j], vs_top[i]))
    me = bpy.data.meshes.new("star"); bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new("star", me); bpy.context.scene.collection.objects.link(o)
    o.location = loc; o.rotation_euler = rot
    return _fin(o, m)

def diamond(r, h, loc, m, rot=(0, 0, 0), up=None):
    """双四棱锥（棱镜）。"""
    up = h / 2 if up is None else up
    bm = bmesh.new()
    ring = [bm.verts.new((r * math.cos(a), r * math.sin(a), 0)) for a in (0, math.pi / 2, math.pi, 1.5 * math.pi)]
    t = bm.verts.new((0, 0, up)); b = bm.verts.new((0, 0, -(h - up)))
    for i in range(4):
        j = (i + 1) % 4
        bm.faces.new((ring[i], ring[j], t)); bm.faces.new((ring[j], ring[i], b))
    me = bpy.data.meshes.new("dia"); bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new("dia", me); bpy.context.scene.collection.objects.link(o)
    o.location = loc; o.rotation_euler = rot
    return _fin(o, m)

def hexprism(r, h, loc, m, rot=(0, 0, 0), bevel=0.02):
    return cyl(r, h, loc, m, n=6, rot=rot, bevel=bevel)

# 阵营“块”：车身、塔、核心

def k_hull(k, sx, sy, sz, loc):
    f = k.f
    x, y, z = loc
    if f == "bastion":
        o = box(sx, sy, sz, loc, k.M, bevel=min(sx, sy) * 0.18)
        box(sx * 0.98, sy * 0.16, sz * 0.4, (x, y - sy * 0.42, z + sz * 0.05), k.D)  # 黄黑斜纹位置用暗条
        for i in range(-2, 3):
            box(sx * 0.06, sy * 0.17, sz * 0.42, (x + i * sx * 0.18, y - sy * 0.42, z + sz * 0.06), mat("hazard", "#FFD24A", 0.5), rot=(0, 0, 0.6))
        return o
    if f == "tide":
        return ball(0.5, (x, y, z), k.M, scale=(sx, sy * 1.05, sz * 1.4))
    if f == "echo":
        o = diamond(max(sx, sy) * 0.62, sz * 2.6, (x, y, z), k.M, rot=(0, 0, math.pi / 4))
        o.scale = (sx / max(sx, sy), sy / max(sx, sy), 1)
        return o
    if f == "canopy":
        return ball(0.5, (x, y, z), k.M, scale=(sx, sy, sz * 1.6), ico=True, sub=1, smooth=False)
    if f == "neon":
        o = box(sx, sy, sz, loc, k.M, bevel=min(sx, sy) * 0.3, seg=3)
        box(sx * 1.02, sy * 0.06, sz * 0.25, (x, y + sy * 0.35, z + sz * 0.2), k.G)
        box(sx * 1.02, sy * 0.06, sz * 0.25, (x, y - sy * 0.35, z + sz * 0.2), k.G)
        return o

def k_wheels(k, sx, sy, z, loc):
    x, y, _ = loc
    f = k.f
    if f in ("bastion", "neon"):
        for sgn in (-1, 1):
            box(sx * 0.22, sy * 1.04, z * 1.1, (x + sgn * sx * 0.45, y, z * 0.55), k.TREAD, bevel=0.03)
            for i in range(4):
                cyl(z * 0.36, sx * 0.24, (x + sgn * sx * 0.45, y + (i - 1.5) * sy * 0.26, z * 0.45), k.D, n=10, rot=(0, math.pi / 2, 0))
    elif f == "tide":
        ball(0.5, (x, y, z * 0.3), k.A, scale=(sx * 1.15, sy * 1.15, z * 0.5))
    elif f == "echo":
        for sgn in (-1, 1):
            box(sx * 0.12, sy * 0.8, 0.03, (x + sgn * sx * 0.5, y, z * 0.35), k.G)
    elif f == "canopy":
        for sgn in (-1, 1):
            for i in range(3):
                leg = cyl(0.03, z * 1.6, (x + sgn * sx * 0.55, y + (i - 1) * sy * 0.3, z * 0.5), k.D, n=6,
                          rot=(0, sgn * 0.9, 0))

def k_core(k, r, loc):
    f = k.f
    if f == "echo":
        return diamond(r, r * 2.2, loc, k.G)
    if f == "canopy":
        return ball(r, loc, k.G, ico=True, sub=1, smooth=False)
    if f == "neon":
        return star(r * 1.2, r * 0.5, r * 0.6, loc, k.G)
    if f == "tide":
        return ball(r, loc, k.GL)
    return hexprism(r, r * 0.8, loc, k.G)

def k_tower(k, r, h, loc):
    x, y, z = loc
    f = k.f
    if f == "bastion":
        return hexprism(r, h, (x, y, z + h / 2), k.S)
    if f == "tide":
        return cyl(r, h, (x, y, z + h / 2), k.M, n=20, r2=r * 0.7, smooth=True)
    if f == "echo":
        return diamond(r * 1.1, h * 1.3, (x, y, z + h * 0.55), k.M, up=h * 0.75)
    if f == "canopy":
        cyl(r * 0.45, h, (x, y, z + h / 2), k.WOOD, n=8)
        return ball(r * 1.15, (x, y, z + h), k.M, ico=True, sub=1, smooth=False)
    if f == "neon":
        cyl(r, h, (x, y, z + h / 2), k.S, n=12)
        for i in range(3):
            cyl(r * 1.04, h * 0.06, (x, y, z + h * (0.3 + i * 0.25)), k.G, n=12)
        return None

def k_roof(k, sx, sy, loc):
    x, y, z = loc
    f = k.f
    if f == "bastion":
        box(sx, sy, 0.06, (x, y, z + 0.03), k.S, bevel=0.02)
        for i in range(3):
            box(sx * 0.2, sy * 0.7, 0.08, (x + (i - 1) * sx * 0.3, y, z + 0.08), k.M, bevel=0.02)
        return None
    if f == "tide":
        ball(0.5, (x, y, z), k.M, scale=(sx, sy, 0.34))
        return cyl(min(sx, sy) * 0.18, 0.06, (x, y, z + 0.16), k.S, n=16)
    if f == "echo":
        box(sx, sy, 0.04, (x, y, z + 0.02), k.D)
        for i in (-1, 1):
            box(sx, 0.02, 0.05, (x, y + i * sy * 0.3, z + 0.04), k.G)
        return diamond(min(sx, sy) * 0.22, 0.3, (x, y, z + 0.2), k.M)
    if f == "canopy":
        return ball(0.5, (x, y, z + 0.05), k.M, scale=(sx * 1.1, sy * 1.1, 0.45), ico=True, sub=2, smooth=False)
    if f == "neon":
        box(sx, sy, 0.06, (x, y, z + 0.03), k.M, bevel=0.02)
        return star(min(sx, sy) * 0.28, min(sx, sy) * 0.12, 0.05, (x, y, z + 0.08), k.G)

def k_block(k, sx, sy, sz, loc):
    """建筑主体块。loc 是底面中心。"""
    x, y, z = loc
    f = k.f
    if f == "bastion":
        box(sx, sy, sz, (x, y, z + sz / 2), k.M, bevel=0.06)
        box(sx * 1.02, sy * 0.1, sz * 0.3, (x, y - sy * 0.46, z + sz * 0.18), k.S, bevel=0.02)
        for i in (-1, 1):
            for j in (-1, 1):
                ball(0.035, (x + i * sx * 0.42, y - sy * 0.51, z + sz * (0.5 + j * 0.25)), k.A)
    elif f == "tide":
        ball(0.5, (x, y, z + sz * 0.35), k.M, scale=(sx, sy, sz * 1.5))
        cyl(max(sx, sy) * 0.52, 0.05, (x, y, z + 0.025), k.A, n=24)
    elif f == "echo":
        box(sx, sy, sz, (x, y, z + sz / 2), k.S, bevel=0.01)
        for i in (-1, 1):
            box(sx * 1.01, 0.025, sz * 0.9, (x, y + i * sy * 0.5, z + sz / 2), k.G)
            box(0.025, sy * 1.01, sz * 0.9, (x + i * sx * 0.5, y, z + sz / 2), k.G)
        diamond(min(sx, sy) * 0.35, sz * 0.8, (x, y, z + sz + sz * 0.3), k.M)
    elif f == "canopy":
        cyl(min(sx, sy) * 0.42, sz, (x, y, z + sz / 2), k.WOOD, n=9, r2=min(sx, sy) * 0.3)
        ball(0.5, (x, y, z + sz * 0.95), k.M, scale=(sx * 1.05, sy * 1.05, sz * 1.0), ico=True, sub=2, smooth=False)
        for a in range(5):
            ang = a * 1.256
            ball(0.05, (x + math.cos(ang) * sx * 0.38, y + math.sin(ang) * sy * 0.38, z + sz * 1.05), k.G, ico=True, sub=1)
    elif f == "neon":
        box(sx, sy, sz, (x, y, z + sz / 2), k.S, bevel=0.08, seg=2)
        box(sx * 0.86, 0.04, sz * 0.55, (x, y - sy * 0.5, z + sz * 0.55), k.M)
        for i in range(5):
            ball(0.04, (x + (i - 2) * sx * 0.18, y - sy * 0.52, z + sz * 0.2), k.G)

def k_pad(k, side):
    """建筑地基。"""
    f = k.f
    c = {"bastion": mat("concrete", "#9A9488", 0.85), "tide": k.A, "echo": k.D, "canopy": mat("moss", "#4E8A3C", 0.9), "neon": k.D}[f]
    if f == "canopy":
        ball(0.5, (0, 0, 0.0), c, scale=(side * 0.98, side * 0.98, 0.12), ico=True, sub=2, smooth=False)
    elif f == "tide":
        cyl(side * 0.47, 0.05, (0, 0, 0.025), mat("tiderim", "#BFEFF7", 0.4), n=32)
        cyl(side * 0.41, 0.06, (0, 0, 0.03), mat("tidedeck", "#4F8796", 0.6), n=32)
    else:
        box(side * 0.9, side * 0.9, 0.05, (0, 0, 0.025), c, bevel=0.04)

# ---------------------------------------------------------------- 单位
# 模型朝 +Y（向前），原点在地面中心，尺寸按 1 格 = 1。

def person(k, s, helmet=True, weapon="rifle"):
    f = k.f
    p = k.p
    # 腿/身体
    cyl(0.07 * s, 0.16 * s, (0, 0, 0.08 * s), k.D, n=8)
    if f == "tide":
        ball(0.11 * s, (0, 0, 0.22 * s), k.M, scale=(1, 0.8, 1.2))
    elif f == "echo":
        diamond(0.12 * s, 0.26 * s, (0, 0, 0.23 * s), k.D, rot=(0, 0, math.pi / 4))
        box(0.02 * s, 0.13 * s, 0.02 * s, (0, 0.07 * s, 0.24 * s), k.G)
    elif f == "canopy":
        ball(0.12 * s, (0, 0, 0.22 * s), k.M, scale=(1, 0.85, 1.1), ico=True, sub=1, smooth=False)
    elif f == "neon":
        cyl(0.11 * s, 0.2 * s, (0, 0, 0.22 * s), k.M, n=10)
        star(0.06 * s, 0.025 * s, 0.02 * s, (0, 0.11 * s, 0.24 * s), k.G, rot=(math.pi / 2, 0, 0))
    else:
        box(0.2 * s, 0.14 * s, 0.2 * s, (0, 0, 0.22 * s), k.M, bevel=0.03 * s)
    # 头
    ball(0.075 * s, (0, 0.01 * s, 0.39 * s), k.SKIN)
    if helmet:
        if f == "bastion":
            ball(0.088 * s, (0, 0.0, 0.42 * s), k.M, scale=(1, 1, 0.75))
            box(0.2 * s, 0.05 * s, 0.015 * s, (0, 0.06 * s, 0.4 * s), k.M)
        elif f == "tide":
            ball(0.085 * s, (0, -0.01 * s, 0.42 * s), mat("tidehair", "#2FC6F0", 0.5), scale=(1, 1.1, 0.8))
        elif f == "echo":
            box(0.16 * s, 0.06 * s, 0.03 * s, (0, 0.06 * s, 0.4 * s), k.G)
            ball(0.08 * s, (0, -0.01 * s, 0.42 * s), k.D, scale=(1, 1, 0.8))
        elif f == "canopy":
            cone(0.1 * s, 0.12 * s, (0, 0, 0.47 * s), k.M, n=7)
        elif f == "neon":
            ball(0.082 * s, (0, -0.01 * s, 0.42 * s), mat("neonhair", "#E8EAF0", 0.4), scale=(1, 1.1, 0.8))
            cyl(0.09 * s, 0.015 * s, (0, 0, 0.39 * s), k.G, n=12, rot=(math.pi / 2, 0, 0))
    # 武器
    if weapon == "rifle":
        box(0.035 * s, 0.26 * s, 0.035 * s, (0.1 * s, 0.1 * s, 0.25 * s), k.D)
        box(0.02 * s, 0.03 * s, 0.02 * s, (0.1 * s, 0.24 * s, 0.25 * s), k.G)
    elif weapon == "tube":
        cyl(0.045 * s, 0.36 * s, (0.11 * s, 0.03 * s, 0.34 * s), k.S, n=10, rot=(math.pi / 2, 0, 0))
        cyl(0.05 * s, 0.03 * s, (0.11 * s, 0.21 * s, 0.34 * s), k.G, n=10, rot=(math.pi / 2, 0, 0))

def m_infantry(k):
    person(k, 1.15, weapon="rifle")
    # 两个小兵编队感：一个小一点的跟在后面
def m_antiArmor(k):
    person(k, 1.15, weapon="tube")
    box(0.12, 0.08, 0.14, (0, -0.1, 0.25), k.S, bevel=0.02)

def m_tank(k):
    f = k.f
    L, W, H = 0.7, 0.52, 0.16
    k_wheels(k, W, L, 0.1, (0, 0, 0))
    k_hull(k, W * 0.86, L * 0.92, H, (0, 0, 0.18))
    # 炮塔
    tz = 0.32
    if f == "bastion":
        hexprism(0.17, 0.12, (0, -0.03, tz), k.S)
        cyl(0.035, 0.42, (0, 0.24, tz + 0.01), k.D, n=10, rot=(math.pi / 2, 0, 0))
        cyl(0.05, 0.06, (0, 0.44, tz + 0.01), k.S, n=10, rot=(math.pi / 2, 0, 0))
        k_core(k, 0.05, (0, -0.03, tz + 0.08))
    elif f == "tide":
        ball(0.15, (0, -0.02, tz), k.GL, scale=(1, 1.15, 0.8))
        for sx in (-0.07, 0.07):
            cyl(0.025, 0.32, (sx, 0.22, tz - 0.02), k.S, n=8, rot=(math.pi / 2, 0, 0))
        cone(0.08, 0.14, (0, -0.28, tz + 0.02), k.S, n=4, rot=(math.pi / 2 + 0.3, 0, 0))
    elif f == "echo":
        diamond(0.15, 0.22, (0, -0.02, tz + 0.02), k.S)
        box(0.02, 0.46, 0.02, (0, 0.24, tz), k.G)
        diamond(0.045, 0.09, (0, -0.02, tz + 0.14), k.G)
    elif f == "canopy":
        ball(0.15, (0, -0.02, tz + 0.02), k.WOOD, scale=(1, 1, 0.7), ico=True, sub=1, smooth=False)
        cyl(0.04, 0.34, (0, 0.2, tz + 0.04), k.D, n=6, rot=(math.pi / 2 - 0.15, 0, 0))
        for a in range(4):
            ball(0.05, (math.cos(a * 1.57) * 0.12, math.sin(a * 1.57) * 0.12 - 0.02, tz + 0.08), k.G, ico=True, sub=1)
    elif f == "neon":
        box(0.3, 0.24, 0.12, (0, -0.04, tz), k.S, bevel=0.03)
        for sx in (-0.08, 0.08):
            cyl(0.06, 0.03, (sx, 0.09, tz + 0.01), k.D, n=12, rot=(math.pi / 2, 0, 0))
            cyl(0.03, 0.035, (sx, 0.095, tz + 0.01), k.G, n=12, rot=(math.pi / 2, 0, 0))
        cone(0.1, 0.14, (0, 0.24, tz + 0.02), k.A, n=12, rot=(-math.pi / 2, 0, 0))

def m_artillery(k):
    f = k.f
    L, W = 0.74, 0.5
    k_wheels(k, W, L, 0.1, (0, 0, 0))
    k_hull(k, W * 0.84, L * 0.9, 0.13, (0, -0.02, 0.16))
    if f == "neon":
        # 舞台音炮：大音箱
        box(0.36, 0.2, 0.24, (0, -0.06, 0.38), k.S, bevel=0.03)
        for sx in (-0.09, 0.09):
            cyl(0.075, 0.03, (sx, 0.05, 0.38), k.D, n=14, rot=(math.pi / 2, 0, 0))
            cyl(0.035, 0.035, (sx, 0.055, 0.38), k.G, n=12, rot=(math.pi / 2, 0, 0))
    elif f == "echo" or f == "canopy":
        # 发射架
        for i in range(3):
            for j in range(2):
                m_ = k.G if f == "echo" else k.M
                if f == "echo":
                    diamond(0.05, 0.16, ((i - 1) * 0.11, -0.04 + j * 0.13, 0.36), m_, rot=(0.6, 0, 0))
                else:
                    ball(0.06, ((i - 1) * 0.12, -0.06 + j * 0.13, 0.33), m_, ico=True, sub=1, smooth=False)
        box(0.38, 0.32, 0.04, (0, 0.0, 0.27), k.D)
    else:
        base = (0, -0.1, 0.3)
        cyl(0.1, 0.1, base, k.S, n=10 if f != "bastion" else 6)
        cyl(0.04, 0.62, (0, 0.14, 0.44), k.D, n=10, rot=(math.pi / 2 - 0.55, 0, 0))
        cyl(0.055, 0.08, (0, 0.38, 0.6), k.S, n=10, rot=(math.pi / 2 - 0.55, 0, 0))

def m_harvester(k):
    f = k.f
    L, W = 0.9, 0.62
    k_wheels(k, W, L, 0.12, (0, 0, 0))
    k_hull(k, W * 0.86, L * 0.9, 0.16, (0, 0, 0.2))
    # 驾驶舱
    if f == "echo":
        diamond(0.12, 0.2, (0, 0.28, 0.36), k.GL)
    elif f == "canopy":
        ball(0.12, (0, 0.28, 0.34), k.GL, scale=(1, 1, 0.8))
    else:
        box(0.3, 0.16, 0.14, (0, 0.28, 0.36), k.S, bevel=0.03)
        box(0.26, 0.02, 0.07, (0, 0.365, 0.38), k.GL)
    # 料斗里的辉砂
    box(0.44, 0.4, 0.1, (0, -0.12, 0.35), k.D, bevel=0.02)
    for (x, y, h) in ((-0.1, -0.15, 0.16), (0.08, -0.08, 0.2), (0.0, -0.22, 0.14), (0.12, -0.25, 0.12), (-0.12, -0.04, 0.12)):
        cone(0.05, h, (x, y, 0.4 + h / 2), k.SAND, n=5)
    # 前铲
    box(0.6, 0.06, 0.1, (0, 0.47, 0.1), k.A, bevel=0.02, rot=(0.4, 0, 0))

def m_special(k):
    f = k.f
    if f == "bastion":   # 移动棱堡
        k_wheels(k, 0.7, 0.8, 0.12, (0, 0, 0))
        hexprism(0.38, 0.2, (0, 0, 0.24), k.M)
        hexprism(0.26, 0.14, (0, 0, 0.4), k.S)
        for sx in (-0.1, 0, 0.1):
            cyl(0.03, 0.4, (sx, 0.24, 0.44), k.D, n=8, rot=(math.pi / 2, 0, 0))
        k_core(k, 0.07, (0, -0.05, 0.5))
    elif f == "tide":    # 海鳗突击艇：蛇形
        pts = [(0, 0.42), (0.1, 0.24), (-0.05, 0.06), (0.06, -0.12), (-0.04, -0.3), (0.02, -0.44)]
        for i, (x, y) in enumerate(pts):
            r = 0.13 - i * 0.015
            ball(r, (x, y, 0.15), k.M if i % 2 == 0 else k.S, scale=(1, 1.1, 0.75))
        ball(0.03, (0.05, 0.48, 0.2), k.G); ball(0.03, (-0.05, 0.48, 0.2), k.G)
        cone(0.12, 0.2, (0, -0.06, 0.28), k.A, n=3, rot=(0, 0, 0))
    elif f == "echo":    # 隐形棱镜：半透明
        ghost = mat("echoghost", PAL["echo"]["main"], 0.1, 0, 0.6, alpha=0.35)
        diamond(0.42, 0.36, (0, 0, 0.22), ghost, rot=(0, 0, math.pi / 4))
        diamond(0.12, 0.2, (0, 0, 0.26), k.G)
        for a in range(4):
            box(0.4, 0.012, 0.012, (math.cos(a * 1.57 + 0.78) * 0.15, math.sin(a * 1.57 + 0.78) * 0.15, 0.2), k.G, rot=(0, 0, a * 1.57 + 0.78))
    elif f == "canopy":  # 孢子步行者
        for i in range(6):
            a = i * math.pi / 3
            cyl(0.03, 0.42, (math.cos(a) * 0.22, math.sin(a) * 0.22, 0.14), k.D, n=6, rot=(math.sin(a) * 0.9, -math.cos(a) * 0.9, 0))
        ball(0.24, (0, 0, 0.32), k.M, scale=(1, 1.1, 0.7), ico=True, sub=1, smooth=False)
        for a in range(6):
            ball(0.05, (math.cos(a) * 0.14, math.sin(a) * 0.14, 0.45), k.G, ico=True, sub=1)
        ball(0.08, (0, 0, 0.48), k.WOOD)
    elif f == "neon":    # 巡演舞台车
        k_wheels(k, 0.62, 0.8, 0.11, (0, 0, 0))
        box(0.56, 0.76, 0.12, (0, 0, 0.2), k.S, bevel=0.04)
        star(0.28, 0.12, 0.08, (0, -0.02, 0.32), k.M)
        star(0.12, 0.05, 0.09, (0, -0.02, 0.36), k.G)
        for sx in (-0.22, 0.22):
            cyl(0.02, 0.3, (sx, 0.28, 0.4), k.D, n=6)
            cone(0.06, 0.08, (sx, 0.28, 0.56), k.A, n=10, rot=(math.pi, 0, 0))

def face(z, y=0.02, r=0.14, dz=0.0):
    """Q 版脸：两只大眼睛 + 高光 + 小嘴 + 腮红。"""
    eye = mat("eye", "#2A1E2E", 0.3)
    hi = mat("eyehi", "#FFFFFF", 0.2, 0, 0.5)
    blush = mat("blush", "#FF8FA3", 0.6)
    fy = y + r * 0.9
    for sx in (-1, 1):
        ball(0.028, (sx * 0.055, fy, z + dz), eye, scale=(0.8, 0.5, 1.15))
        ball(0.009, (sx * 0.055 + 0.008, fy + 0.012, z + dz + 0.012), hi)
        ball(0.02, (sx * 0.085, fy - 0.02, z + dz - 0.04), blush, scale=(1, 0.4, 0.6))
    ball(0.012, (0, fy + 0.005, z + dz - 0.055), mat("mouth", "#B5485E", 0.5), scale=(1.6, 0.5, 0.7))

def m_commander(k):
    """Q 版指挥官：大头、小身体、标志性道具。全部原创造型。"""
    f = k.f
    S = 1.0
    # 光环底座
    cyl(0.32, 0.02, (0, 0, 0.01), k.G, n=32)
    cyl(0.29, 0.03, (0, 0, 0.012), k.D, n=32)
    if f == "bastion":   # 朵朵：小个子、橙色贴纸头盔、扛巨锤
        box(0.2, 0.15, 0.2, (0, 0, 0.18), k.S, bevel=0.04)
        box(0.21, 0.04, 0.05, (0, -0.07, 0.14), mat("hazard", "#FFD24A", 0.5))
        ball(0.15, (0, 0.02, 0.42), k.SKIN)
        face(0.4, r=0.15)
        ball(0.16, (0, -0.02, 0.5), k.M, scale=(1, 1, 0.6))
        box(0.3, 0.06, 0.02, (0, 0.11, 0.5), k.M)
        for (x, y, c) in ((-0.08, 0.06, "#4FD2FF"), (0.07, 0.07, "#FF5C8A"), (0.0, -0.1, "#7DFF9A")):
            ball(0.025, (x, y, 0.56), mat("st" + c, c, 0.4), scale=(1, 1, 0.4))
        ball(0.045, (0, -0.1, 0.36), mat("hair", "#7A4A2A", 0.7))
        # 巨锤：扛在右肩
        cyl(0.022, 0.62, (0.16, -0.02, 0.38), k.WOOD, n=8, rot=(0.0, 0.5, 0))
        box(0.2, 0.14, 0.14, (0.31, -0.02, 0.64), k.D, bevel=0.03, rot=(0, 0.5, 0))
        box(0.06, 0.15, 0.15, (0.39, -0.02, 0.68), k.G, rot=(0, 0.5, 0))
    elif f == "tide":    # 汐音：站在冲浪板舞台上，青色长发，贝壳耳机
        ball(0.5, (0, 0, 0.04), k.A, scale=(0.32, 0.68, 0.05))
        box(0.3, 0.04, 0.02, (0, 0.2, 0.065), k.S)
        cyl(0.09, 0.18, (0, 0, 0.2), k.S, n=12, r2=0.06)
        ball(0.14, (0, 0.02, 0.42), k.SKIN)
        face(0.41)
        ball(0.155, (0, -0.04, 0.46), mat("tidehair", "#2FC6F0", 0.45), scale=(1, 1.05, 0.95))
        ball(0.09, (0, -0.16, 0.32), mat("tidehair", "#2FC6F0", 0.45), scale=(1, 1, 1.6))
        for sx in (-0.15, 0.15):
            ball(0.05, (sx, 0.0, 0.43), mat("shell", "#FFB3A8", 0.3), scale=(0.6, 1, 1))
        cyl(0.012, 0.16, (0.12, 0.1, 0.3), k.D, n=6, rot=(0.6, 0, 0))
        ball(0.03, (0.12, 0.17, 0.37), k.G)
        for a in (0.4, 2.2, 4.0):
            cyl(0.18, 0.012, (math.cos(a) * 0.04, math.sin(a) * 0.04, 0.3 + a * 0.03), mat("water", "#BDF2FF", 0.05, 0, 0.6, alpha=0.6), n=24, rot=(0.5, 0.2 * a, 0))
    elif f == "echo":    # 零：悬浮椅、全息棋盘、黑发紫挑染
        cyl(0.17, 0.04, (0, -0.02, 0.16), k.D, n=6)
        box(0.3, 0.05, 0.2, (0, -0.15, 0.27), k.D, bevel=0.02)
        cyl(0.18, 0.01, (0, -0.02, 0.12), k.G, n=6)
        box(0.16, 0.14, 0.16, (0, 0.0, 0.26), mat("echocoat", "#2A2440", 0.5), bevel=0.03)
        box(0.17, 0.02, 0.14, (0, 0.075, 0.27), k.G)
        ball(0.14, (0, 0.02, 0.46), k.SKIN)
        face(0.44)
        ball(0.15, (0, -0.01, 0.5), mat("blackhair", "#1A1826", 0.5), scale=(1, 1, 0.85))
        box(0.03, 0.1, 0.03, (0.06, 0.08, 0.57), k.M)
        board = box(0.26, 0.26, 0.008, (0, 0.28, 0.32), mat("holo", PAL["echo"]["acc"], 0.1, 0, 1.5, alpha=0.45), rot=(0.25, 0, 0))
        for i in range(3):
            diamond(0.025, 0.06, (-0.07 + i * 0.07, 0.28, 0.37), k.M)
    elif f == "canopy":  # 苏蔓：花冠、长绿发、木药箱
        cyl(0.15, 0.24, (0, 0, 0.14), mat("robe", "#8A6A48", 0.8), n=10, r2=0.08)
        ball(0.14, (0, 0.02, 0.42), k.SKIN)
        face(0.41)
        ball(0.155, (0, -0.05, 0.46), mat("moss", "#4E8A3C", 0.8), scale=(1.05, 1.05, 1.0))
        ball(0.11, (0, -0.15, 0.3), mat("moss", "#4E8A3C", 0.8), scale=(1, 0.8, 1.6))
        for a in range(7):
            ang = a * 0.9
            ball(0.035, (math.cos(ang) * 0.13, math.sin(ang) * 0.13 - 0.02, 0.56), mat("flower" + str(a % 2), "#FFFFFF" if a % 2 else "#FFD75A", 0.5))
        box(0.14, 0.1, 0.1, (0.17, 0.05, 0.2), k.WOOD, bevel=0.015)
        ball(0.05, (0.17, 0.05, 0.28), k.M, ico=True, sub=1, smooth=False)
        ball(0.025, (0.2, 0.08, 0.31), k.G)
    elif f == "neon":    # 星澈：银发一缕品红、亮片外套、聚光灯
        cyl(0.09, 0.18, (0, 0, 0.2), k.M, n=12)
        star(0.05, 0.02, 0.02, (0, 0.09, 0.24), k.G, rot=(math.pi / 2, 0, 0))
        ball(0.14, (0, 0.02, 0.42), k.SKIN)
        face(0.41)
        ball(0.15, (0, -0.04, 0.47), mat("silver", "#E8EAF0", 0.35), scale=(1, 1.05, 0.9))
        box(0.03, 0.08, 0.06, (0.07, 0.08, 0.53), k.M)
        cyl(0.01, 0.16, (0.15, 0.1, 0.33), k.D, n=6, rot=(-0.9, 0, 0.3))
        cone(0.22, 0.5, (0, 0, 0.34), mat("spot", "#FFF6C9", 0.1, 0, 0.6, alpha=0.18), n=24)
        for a in range(5):
            star(0.03, 0.012, 0.01, (math.cos(a * 1.25) * 0.24, math.sin(a * 1.25) * 0.24, 0.5 + 0.03 * a), k.G)

UNIT_BUILDERS = dict(harvester=m_harvester, infantry=m_infantry, antiArmor=m_antiArmor, tank=m_tank,
                     artillery=m_artillery, special=m_special, commander=m_commander)

# ---------------------------------------------------------------- 建筑
# 原点在占地中心，占地 side × side 格。

def prism_roof(k, sx, sy, h, loc, m):
    """三角屋脊（沿 x 方向）。loc 是底面中心。"""
    x, y, z = loc
    bm = bmesh.new()
    a = [bm.verts.new((x - sx / 2, y - sy / 2, z)), bm.verts.new((x + sx / 2, y - sy / 2, z)),
         bm.verts.new((x + sx / 2, y + sy / 2, z)), bm.verts.new((x - sx / 2, y + sy / 2, z))]
    t = [bm.verts.new((x - sx / 2, y, z + h)), bm.verts.new((x + sx / 2, y, z + h))]
    bm.faces.new((a[0], a[1], t[1], t[0])); bm.faces.new((a[2], a[3], t[0], t[1]))
    bm.faces.new((a[0], t[0], a[3])); bm.faces.new((a[1], a[2], t[1]))
    me = bpy.data.meshes.new("roof"); bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new("roof", me); bpy.context.scene.collection.objects.link(o)
    return _fin(o, m)

def hangar(k, sx, sy, loc, m):
    """半圆筒机库顶（沿 y 方向）。"""
    x, y, z = loc
    o = cyl(sx / 2, sy, (x, y, z), m, n=20, rot=(math.pi / 2, 0, 0), smooth=True)
    return o

def flourish(k, sx, sy, z, loc):
    """阵营装饰：放在建筑正面上沿。"""
    x, y, _ = loc
    f = k.f
    if f == "bastion":
        for i in range(-3, 4):
            box(sx * 0.07, 0.03, 0.06, (x + i * sx * 0.13, y - sy / 2 - 0.01, z), mat("hazard", "#FFD24A", 0.5), rot=(0, 0.6, 0))
    elif f == "tide":
        for i in range(-2, 3):
            cone(0.05, 0.12, (x + i * sx * 0.2, y - sy / 2, z + 0.05), k.S, n=3, rot=(0, 0, 0))
    elif f == "echo":
        box(sx * 1.01, 0.02, 0.025, (x, y - sy / 2 - 0.005, z), k.G)
    elif f == "canopy":
        for i in range(-2, 3):
            ball(0.05, (x + i * sx * 0.2, y - sy / 2, z), k.M, ico=True, sub=1, smooth=False)
    elif f == "neon":
        for i in range(-3, 4):
            ball(0.028, (x + i * sx * 0.13, y - sy / 2 - 0.01, z), k.G)

def wall(k, sx, sy, sz, loc, roof=True, emblem=True):
    """通用主体：主色墙 + 浅色顶，配阵营装饰。loc 是底面中心。"""
    x, y, z = loc
    f = k.f
    wallm = k.WP
    topm = k.SP if f == "bastion" else k.MP
    bev = {"bastion": 0.04, "tide": 0.12, "echo": 0.0, "canopy": 0.06, "neon": 0.06}[f]
    box(sx, sy, sz, (x, y, z + sz / 2), wallm, bevel=bev, seg=2 if f in ("tide", "neon") else 1)
    if roof:
        box(sx * 1.04, sy * 1.04, 0.06, (x, y, z + sz + 0.03), topm, bevel=0.02)
    flourish(k, sx, sy, z + sz * 0.75, loc)
    if emblem and sx >= 0.45:
        # 屋顶平铺一枚徽记：模型沿 Y 拉长后，从斜上方看正好是正的
        es = min(sx, sy) * 0.62
        roof_emblem(k, es, (x, y, z + sz + (0.065 if roof else 0.005)))

def b_hq(k, s):
    k_pad(k, s)
    f = k.f
    wall(k, s * 0.72, s * 0.56, 0.42, (0, 0.04, 0.05), emblem=False)
    for sx in (-1, 1):
        roof_emblem(k, s * 0.2, (sx * s * 0.22, -s * 0.06, 0.545))
    # 中央指挥塔
    cyl(0.32, 0.6, (0, 0.1, 0.77), k.S if f != "canopy" else k.WOOD, n=6 if f == "bastion" else (4 if f == "echo" else 16), smooth=f in ("tide", "neon"))
    cyl(0.36, 0.06, (0, 0.1, 1.08), k.M, n=6 if f == "bastion" else (4 if f == "echo" else 16))
    k_core(k, 0.17, (0, 0.1, 1.3))
    # 两侧旗杆
    for sx in (-1, 1):
        cyl(0.02, 0.9, (sx * s * 0.34, -s * 0.24, 0.5), k.D, n=6)
        box(0.34, 0.012, 0.3, (sx * s * 0.34 + sx * 0.18, -s * 0.24, 0.8), k.M)
        emblem_plate(k, 0.26, (sx * s * 0.34 + sx * 0.18, -s * 0.24 - 0.012, 0.8), lean=0.0)
    # 大门
    box(0.42, 0.05, 0.28, (0, -s * 0.24 - 0.01, 0.19), k.D)
    if f == "neon":
        star(0.34, 0.15, 0.06, (0, -s * 0.24 - 0.04, 0.62), k.G, rot=(math.pi / 2, 0, 0))

def b_power(k, s):
    k_pad(k, s)
    # 两座冷却塔，顶上发光
    for i, (x, y) in enumerate(((-0.3, 0.15), (0.32, -0.05))):
        h = 0.85 if i == 0 else 0.7
        cyl(0.3, h, (x, y, 0.05 + h / 2), k.S if k.f != "tide" else k.A, n=20, r2=0.2, smooth=True)
        cyl(0.205, 0.05, (x, y, 0.05 + h), k.G, n=20)
        cyl(0.31, 0.07, (x, y, 0.05 + h * 0.35), k.M, n=20)
    wall(k, 0.5, 0.36, 0.26, (0, -s * 0.28, 0.05))
    k_core(k, 0.09, (0.0, -s * 0.28, 0.48))

def b_refinery(k, s):
    k_pad(k, s)
    wall(k, s * 0.46, s * 0.4, 0.4, (-s * 0.2, s * 0.14, 0.05))
    # 三个料仓
    for (x, y) in ((s * 0.22, s * 0.28), (s * 0.34, s * 0.02), (s * 0.12, s * 0.02)):
        cyl(0.2, 0.7, (x, y, 0.4), k.M, n=6 if k.f == "bastion" else 16, smooth=k.f != "bastion")
        cone(0.2, 0.16, (x, y, 0.83), k.S, n=6 if k.f == "bastion" else 16)
        cyl(0.205, 0.05, (x, y, 0.55), k.G, n=6 if k.f == "bastion" else 16)
    # 传送带 + 卸货台上的辉砂堆
    box(0.12, s * 0.46, 0.05, (-s * 0.05, -s * 0.12, 0.3), k.D, rot=(0.35, 0, 0))
    box(s * 0.44, s * 0.3, 0.05, (-s * 0.22, -s * 0.3, 0.07), k.D)
    for (x, y, h) in ((-0.55, -0.85, 0.22), (-0.35, -0.95, 0.16), (-0.75, -0.95, 0.14), (-0.45, -0.75, 0.12)):
        cone(0.09, h, (x, y, 0.1 + h / 2), k.SAND, n=5)

def b_barracks(k, s):
    k_pad(k, s)
    f = k.f
    box(s * 0.7, s * 0.42, 0.3, (0, 0.14, 0.2), k.WP, bevel=0.03)
    prism_roof(k, s * 0.76, s * 0.5, 0.28, (0, 0.14, 0.35), k.MP)
    # 前坡上贴一枚徽记，顺着坡度
    slope = math.atan2(0.28, s * 0.25)
    bpy.ops.mesh.primitive_plane_add(size=s * 0.2, location=(0, 0.14 - s * 0.125, 0.35 + 0.14 + 0.012), rotation=(slope, 0, 0))
    _fin(bpy.context.object, emblem_mat(f))
    flourish(k, s * 0.7, s * 0.42, 0.3, (0, 0.14, 0))
    box(0.22, 0.04, 0.2, (0, -s * 0.07 + 0.0, 0.15), k.D)
    # 训练场：几个木桩和一面旗
    for i in range(4):
        cyl(0.03, 0.18, (-0.5 + i * 0.22, -s * 0.33, 0.14), k.WOOD, n=6)
    cyl(0.018, 0.7, (s * 0.38, -s * 0.34, 0.4), k.D, n=6)
    box(0.3, 0.012, 0.26, (s * 0.38 + 0.15, -s * 0.34, 0.6), k.G if f in ("echo", "neon") else k.M)
    emblem_plate(k, 0.22, (s * 0.38 + 0.15, -s * 0.34 - 0.012, 0.6), lean=0.0)


def b_factory(k, s):
    k_pad(k, s)
    f = k.f
    # 机库：半圆筒顶
    box(s * 0.62, s * 0.6, 0.22, (-s * 0.06, s * 0.08, 0.16), k.SP if f in ("bastion", "echo", "neon") else k.WP, bevel=0.02)
    hangar(k, s * 0.62, s * 0.6, (-s * 0.06, s * 0.08, 0.27), k.MP)
    roof_emblem(k, s * 0.24, (-s * 0.06, s * 0.02, 0.27 + s * 0.31 + 0.02))
    # 大门（正面）
    box(s * 0.36, 0.04, 0.34, (-s * 0.06, -s * 0.22 - 0.01, 0.22), k.D)
    for i in range(4):
        box(s * 0.36, 0.045, 0.012, (-s * 0.06, -s * 0.22 - 0.012, 0.1 + i * 0.08), k.S)
    flourish(k, s * 0.62, s * 0.6, 0.46, (-s * 0.06, s * 0.08, 0))
    # 吊车
    cyl(0.04, 1.0, (s * 0.38, s * 0.3, 0.55), k.D, n=6)
    box(0.06, 0.8, 0.06, (s * 0.38, s * 0.0, 1.05), k.M)
    box(0.02, 0.02, 0.3, (s * 0.38, -s * 0.2, 0.9), k.D)
    # 出车坡
    box(0.6, s * 0.16, 0.03, (-s * 0.06, -s * 0.36, 0.06), k.S, rot=(0.08, 0, 0))

def b_turret(k, s):
    k_pad(k, s)
    f = k.f
    cyl(0.32, 0.22, (0, 0, 0.16), k.SP, n=6 if f == "bastion" else (4 if f == "echo" else 16))
    cyl(0.25, 0.06, (0, 0, 0.3), k.M, n=6 if f == "bastion" else (4 if f == "echo" else 16))
    top = 0.42
    if f == "neon":
        cone(0.2, 0.26, (0, 0.08, top + 0.05), k.A, n=14, rot=(-1.2, 0, 0))
        cyl(0.17, 0.02, (0, 0.18, top + 0.1), k.G, n=14, rot=(-1.2 + math.pi / 2, 0, 0))
    elif f == "echo":
        diamond(0.18, 0.28, (0, 0, top + 0.08), k.M)
        box(0.025, 0.5, 0.025, (0, 0.28, top + 0.06), k.G)
    elif f == "tide":
        ball(0.17, (0, 0, top), k.GL)
        for sx in (-0.07, 0.07):
            cyl(0.026, 0.44, (sx, 0.26, top), k.M, n=8, rot=(math.pi / 2, 0, 0))
    elif f == "canopy":
        ball(0.18, (0, 0, top), k.WOOD, scale=(1, 1, 0.7), ico=True, sub=1, smooth=False)
        cyl(0.045, 0.42, (0, 0.26, top + 0.05), k.D, n=6, rot=(math.pi / 2 - 0.15, 0, 0))
        ball(0.07, (0, 0, top + 0.12), k.M, ico=True, sub=1, smooth=False)
    else:
        box(0.3, 0.3, 0.16, (0, -0.02, top), k.M, bevel=0.03)
        for sx in (-0.06, 0.06):
            cyl(0.03, 0.46, (sx, 0.28, top + 0.02), k.D, n=8, rot=(math.pi / 2, 0, 0))

def b_radar(k, s):
    k_pad(k, s)
    wall(k, s * 0.36, s * 0.34, 0.3, (-s * 0.2, -s * 0.16, 0.05))
    # 高桅杆 + 大雷达盘
    cyl(0.07, 0.9, (s * 0.15, s * 0.14, 0.5), k.D, n=8)
    dish = mat(k.f + "dish", PAL[k.f]["acc"], 0.35)
    cyl(0.48, 0.1, (s * 0.15, s * 0.14, 1.02), dish, n=24, r2=0.1, rot=(0.7, 0, 0.5))
    cyl(0.49, 0.03, (s * 0.15, s * 0.14 - 0.01, 1.0), k.M, n=24, rot=(0.7, 0, 0.5))
    ball(0.05, (s * 0.15, s * 0.14 + 0.05, 1.1), k.G)

def b_tech(k, s):
    k_pad(k, s)
    f = k.f
    cyl(s * 0.36, 0.2, (0, 0, 0.15), k.SP, n=8 if f != "tide" else 24)
    flourish(k, s * 0.6, s * 0.6, 0.2, (0, 0, 0))
    # 玻璃穹顶 + 发光尖塔
    ball(s * 0.3, (0, 0, 0.25), mat(f + "dome", PAL[f]["glass"], 0.05, 0, 0.35, alpha=0.55), scale=(1, 1, 0.75))
    k_core(k, 0.13, (0, 0, 0.45))
    cyl(0.03, 0.6, (0, 0, 0.85), k.D, n=6)
    diamond(0.07, 0.2, (0, 0, 1.2), k.G)

BUILDERS = dict(hq=b_hq, power=b_power, refinery=b_refinery, barracks=b_barracks, factory=b_factory,
                turret=b_turret, radar=b_radar, tech=b_tech)

# ---------------------------------------------------------------- 辉砂矿

def build_ore(variant):
    k = Kit("bastion")
    import random
    rnd = random.Random(variant * 17 + 3)
    n = 4 + variant
    for i in range(n):
        a = rnd.random() * math.tau; r = rnd.random() * 0.28
        h = 0.18 + rnd.random() * 0.28
        cone(0.06 + rnd.random() * 0.04, h, (math.cos(a) * r, math.sin(a) * r, h / 2), k.SAND, n=5,
             rot=(rnd.uniform(-0.3, 0.3), rnd.uniform(-0.3, 0.3), rnd.random()))
    ball(0.42, (0, 0, -0.02), mat("orebed", "#8E6A3C", 0.9), scale=(1, 1, 0.08), ico=True, sub=1, smooth=False)

# ---------------------------------------------------------------- 地面点缀（中立，沙漠色系）

def build_prop(v):
    import random
    rnd = random.Random(v * 31 + 7)
    stone = mat("stone", "#B98E5E", 0.9); stone2 = mat("stone2", "#8F6A45", 0.9)
    olive = mat("olive", "#7E8F3E", 0.85); olive2 = mat("olive2", "#5E7032", 0.85)
    rust = mat("rust", "#8A4A2C", 0.75, 0.3); steel = mat("steel", "#6B7078", 0.5, 0.6)
    pale = mat("palecrystal", "#C9D7DE", 0.3); bone = mat("bleach", "#E8DCC4", 0.7)
    if v in (0, 1):          # 风蚀岩：两三块压扁的多面石
        for i in range(2 + v):
            r = 0.16 + rnd.random() * 0.14
            a = rnd.random() * math.tau; d = rnd.random() * 0.18
            ball(r, (math.cos(a) * d, math.sin(a) * d, r * 0.35), stone if i % 2 == 0 else stone2,
                 scale=(1, 0.8 + rnd.random() * 0.4, 0.55 + rnd.random() * 0.3), ico=True, sub=1, smooth=False)
    elif v == 2:             # 干灌木：一团低矮的多面球
        for i in range(6):
            a = rnd.random() * math.tau; d = rnd.random() * 0.16
            r = 0.08 + rnd.random() * 0.06
            ball(r, (math.cos(a) * d, math.sin(a) * d, r * 0.9), olive if i % 2 else olive2, ico=True, sub=1, smooth=False)
    elif v == 3:             # 铃柱：一节节叠起来的圆柱植物
        z = 0.0
        for i in range(4):
            r = 0.1 - i * 0.015
            ball(r, (0, 0, z + r), olive if i % 2 == 0 else olive2, scale=(1, 1, 1.1))
            z += r * 1.8
        ball(0.06, (0.11, 0, 0.18), olive2); ball(0.05, (0.15, 0, 0.26), olive)
        ball(0.035, (0, 0, z + 0.02), mat("bloom", "#FF7A6B", 0.5))
    elif v == 4:             # 枯竭的辉砂：失去光泽的晶片，半埋在沙里
        for i in range(4):
            a = rnd.random() * math.tau; d = rnd.random() * 0.15
            h = 0.12 + rnd.random() * 0.16
            cone(0.05, h, (math.cos(a) * d, math.sin(a) * d, h * 0.3), pale, n=5,
                 rot=(rnd.uniform(-0.6, 0.6), rnd.uniform(-0.6, 0.6), 0))
    elif v == 5:             # 战车残骸：斜插的装甲板 + 一只轮子
        box(0.42, 0.06, 0.24, (0, 0, 0.1), rust, rot=(0.5, 0.2, 0.4))
        cyl(0.11, 0.06, (0.2, -0.12, 0.08), steel, n=10, rot=(0, math.pi / 2, 0.3))
        box(0.12, 0.12, 0.05, (-0.18, 0.1, 0.03), steel, rot=(0, 0, 0.7))
    elif v == 6:             # 断柱：风化的石柱残桩和散落的石块
        cyl(0.13, 0.3, (0, 0, 0.15), bone, n=10)
        cyl(0.15, 0.05, (0, 0, 0.32), bone, n=10, rot=(0.12, 0.05, 0))
        for i in range(3):
            box(0.08, 0.06, 0.05, (0.2 - i * 0.12, -0.18, 0.025), bone, rot=(0, 0, rnd.random()))
    else:                    # 草丛：一撮细长的锥
        for i in range(9):
            a = rnd.random() * math.tau; d = rnd.random() * 0.12
            h = 0.12 + rnd.random() * 0.12
            cone(0.018, h, (math.cos(a) * d, math.sin(a) * d, h / 2), olive if i % 2 else olive2, n=4,
                 rot=(rnd.uniform(-0.4, 0.4), rnd.uniform(-0.4, 0.4), 0))

def do_props():
    atlas = new_atlas("Props")
    s, cam = reset()
    for v in range(8):
        clear_parts()
        build_prop(v)
        root = join_parts()
        root.scale = (1, 1 / math.sin(math.radians(ELEV)), 1.2)
        out = "%s/prop%d.png" % (TMP, v)
        shoot(root, cam, (0, 0, 0.1), 1.0, 72, 72, out)
        write_imageset(atlas, "prop%d" % v, out)
        print("prop", v, "done", flush=True)

# ---------------------------------------------------------------- 渲染 + 后处理

def clear_parts():
    for o in PARTS:
        bpy.data.objects.remove(o, do_unlink=True)
    PARTS.clear()

def join_parts():
    """把零件合成一个空物体下，方便整体旋转/缩放。"""
    root = bpy.data.objects.new("root", None)
    bpy.context.scene.collection.objects.link(root)
    for o in PARTS:
        o.parent = root
    PARTS.append(root)
    return root

def render_to(path):
    s = bpy.context.scene
    s.render.filepath = path
    bpy.ops.render.render(write_still=True)

def set_visible(root, cam_visible):
    for o in PARTS:
        if o is root:
            continue
        o.visible_camera = cam_visible

def composite(color_png, shadow_png, out_png, outline=True, outline_rgb=(24, 20, 28)):
    c = Image.open(color_png).convert("RGBA")
    sh = Image.open(shadow_png).convert("RGBA")
    ca = np.asarray(c).astype(np.float32) / 255.0
    sa = np.asarray(sh).astype(np.float32)[..., 3] / 255.0
    H, W = sa.shape
    out = np.zeros((H, W, 4), np.float32)
    # 影子：统一成偏暖的深褐、最多 45% 不透明
    shadow_a = np.clip((sa - 0.06) * 0.85, 0, 0.45)
    out[..., 0] = 0.16; out[..., 1] = 0.11; out[..., 2] = 0.08; out[..., 3] = shadow_a
    if outline:
        mask = Image.fromarray((np.clip(ca[..., 3], 0, 1) * 255).astype(np.uint8))
        r = max(1, round(W / 90))
        dil = np.asarray(mask.filter(ImageFilter.MaxFilter(r * 2 + 1))).astype(np.float32) / 255.0
        ol = np.clip(dil * 0.85, 0, 1)
        oc = np.array(outline_rgb, np.float32) / 255.0
        a0 = out[..., 3]
        a = ol + a0 * (1 - ol)
        out[..., :3] = (oc * ol[..., None] + out[..., :3] * a0[..., None] * (1 - ol[..., None])) / np.maximum(a, 1e-6)[..., None]
        out[..., 3] = a
    a1 = ca[..., 3]
    a0 = out[..., 3]
    a = a1 + a0 * (1 - a1)
    out[..., :3] = (ca[..., :3] * a1[..., None] + out[..., :3] * a0[..., None] * (1 - a1[..., None])) / np.maximum(a, 1e-6)[..., None]
    out[..., 3] = a
    Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8)).save(out_png, optimize=True)

def shoot(root, cam, target, scale, rx, ry, out_png, shift_y=0.0, outline=True):
    aim_camera(cam, target, scale, rx, ry, shift_y)
    s = bpy.context.scene
    s.cycles.samples = ARGS.samples
    set_visible(root, True)
    bpy.data.objects["ground"].visible_camera = False
    render_to(TMP + "/c.png")
    s.cycles.samples = max(4, ARGS.samples // 4)
    set_visible(root, False)
    bpy.data.objects["ground"].visible_camera = True
    render_to(TMP + "/s.png")
    set_visible(root, True)
    composite(TMP + "/c.png", TMP + "/s.png", out_png, outline)

# ---------------------------------------------------------------- 资源目录

def write_imageset(atlas_dir, name, src_png):
    d = os.path.join(atlas_dir, name + ".imageset")
    os.makedirs(d, exist_ok=True)
    fn = name + "@3x.png"
    shutil.copyfile(src_png, os.path.join(d, fn))
    with open(os.path.join(d, "Contents.json"), "w") as f:
        json.dump({"images": [{"idiom": "universal", "scale": "1x"}, {"idiom": "universal", "scale": "2x"},
                              {"idiom": "universal", "filename": fn, "scale": "3x"}],
                   "info": {"author": "xcode", "version": 1}}, f, indent=2)

def new_atlas(name):
    d = os.path.join(XC, name + ".spriteatlas")
    if os.path.isdir(d):
        shutil.rmtree(d)
    os.makedirs(d)
    with open(os.path.join(d, "Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)
    return d

# ---------------------------------------------------------------- 主流程

def do_faction(f):
    fi = FACTIONS.index(f)
    only_buildings = ARGS.what == "buildings"
    atlas = os.path.join(XC, "F%d.spriteatlas" % fi) if only_buildings else new_atlas("F%d" % fi)
    k = None
    s, cam = reset()
    k = Kit(f)
    for role in ROLES:
        if only_buildings or (ARGS.role and role != ARGS.role):
            continue
        clear_parts()
        UNIT_BUILDERS[role](k)
        root = join_parts()
        root.scale = (ROLE_SCALE[role],) * 3
        r = ROLE_RADIUS[role]
        ext = r * 2 * ROLE_FRAME.get(role, UNIT_FRAME)
        px = int(round(ext * PX_PER_CELL / 2)) * 2
        dirs = 1 if ARGS.quick else DIRS
        for d in range(dirs):
            theta = d * 2 * math.pi / DIRS
            root.rotation_euler = Euler((0, 0, theta - math.pi / 2), "XYZ")
            out = "%s/u%d-%s-%02d.png" % (TMP, fi, role, d)
            shoot(root, cam, (0, 0, 0), ext, px, px, out)
            write_imageset(atlas, "u%d-%s-%02d" % (fi, role, d), out)
        print(f, role, "done", flush=True)
    if not ARGS.role:
        e = math.radians(ELEV)
        for (name, side) in BUILDINGS:
            clear_parts()
            BUILDERS[name](k, side)
            root = join_parts()
            root.scale = (1, 1 / math.sin(e), 1.35)
            w = side * BLD_W; h = side * BLD_H
            px_w = int(round(w * PX_PER_CELL)); px_h = int(round(h * PX_PER_CELL))
            # 让占地中心落在画面纵向 BLD_ANCHOR_Y 处：ortho_scale 对应较长边（高）
            shift = (0.5 - BLD_ANCHOR_Y) * 1.0  # 以画面高度为单位
            out = "%s/b%d-%s.png" % (TMP, fi, name)
            # 地面上一个点相对相机目标的屏幕偏移 = y * sin(e)；用 shift_y 把画面往上挪
            shoot(root, cam, (0, 0, 0), h, px_w, px_h, out, shift_y=shift * (1.0 if px_h >= px_w else px_h / px_w))
            write_imageset(atlas, "b%d-%s" % (fi, name), out)
            print(f, name, "done", flush=True)

def do_ore():
    atlas = new_atlas("Misc")
    s, cam = reset()
    for v in range(3):
        clear_parts()
        build_ore(v)
        root = join_parts()
        out = "%s/ore%d.png" % (TMP, v)
        shoot(root, cam, (0, 0, 0), 1.1, 80, 80, out)
        write_imageset(atlas, "ore%d" % v, out)

def do_portraits():
    """指挥官头像：同一个 Q 版模型的正面特写。"""
    d = os.path.join(XC, "Portraits")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1}, "properties": {"provides-namespace": False}}, f)
    global ELEV
    old = ELEV
    ELEV = 14.0
    for fi, f in enumerate(FACTIONS):
        if ARGS.only and f != ARGS.only:
            continue
        s, cam = reset()
        k = Kit(f)
        clear_parts()
        m_commander(k)
        root = join_parts()
        root.rotation_euler = Euler((0, 0, math.pi + 0.35), "XYZ")
        out = "%s/portrait%d.png" % (TMP, fi)
        s.cycles.samples = ARGS.samples * 2
        aim_camera(cam, (0, 0, 0.36), 0.62, 360, 360)
        set_visible(root, True)
        bpy.data.objects["ground"].visible_camera = False
        render_to(TMP + "/c.png")
        img = Image.open(TMP + "/c.png")
        img.save(out, optimize=True)
        write_imageset(d, "portrait-%s" % f, out)
    ELEV = old

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", default="")
    ap.add_argument("--role", default="")
    ap.add_argument("--quick", action="store_true")
    ap.add_argument("--samples", type=int, default=24)
    ap.add_argument("--what", default="all")  # all / units / ore / portraits
    ARGS = ap.parse_args()
    os.makedirs(TMP, exist_ok=True)
    if ARGS.what in ("all", "units", "buildings"):
        for f in FACTIONS:
            if ARGS.only and f != ARGS.only:
                continue
            do_faction(f)
    if ARGS.what in ("all", "ore"):
        do_ore()
    if ARGS.what in ("all", "props"):
        do_props()
    if ARGS.what in ("all", "portraits"):
        do_portraits()
