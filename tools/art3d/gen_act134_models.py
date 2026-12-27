"""
gen_act134_models.py — 使用 Blender 5.3.1 批量生成 V3 Phase 2 全部 27 件风格化低模 .glb

用法：
  blender --background --python-exit-code 1 --python tools/art3d/gen_act134_models.py

产出清单（严守零动物生态、静态障碍禁大朵珊瑚粉花、轻薄本低面预算）：
  Art3D/Act1_Forest/ (7 件):
    PROP_Act1_MegaRocks_2x2 / Log_2x1 / Stump_2x1 / Tree_1x1 / Stump_1x1 / Boulder_1x1 / Sign_1x1
  Art3D/Act3_Metro/ (6 件):
    PROP_Act3_Greenhouse_2x2 / Turnstile_2x1 / Bench_2x1 / Steel_1x1 / Grate_1x1 / Pillar_1x1
  Art3D/Act4_Archive/ (6 件):
    PROP_Act4_Pod_2x2 / Cabinet_2x1 / Incubator_2x1 / Server_1x1 / Terminal_1x1 / Crate_1x1
  Art3D/Flora/ (8 件，机关 A1 × 3 + 机关 C × 5):
    FLORA_MechA1_Pad_01 / Bud_01 / Bloom_01
    FLORA_MechC_MotherClosed_01 / MotherOpen_01 / Pod4_01 / Pod3_01 / Pod5_01
"""

import math
import os
import sys
import bpy
import bmesh
from mathutils import Euler, Matrix, Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, "..", ".."))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)

import blender_export_v3 as v3

OUT_ACT1 = os.path.join(REPO_ROOT, "Art3D", "Act1_Forest")
OUT_ACT3 = os.path.join(REPO_ROOT, "Art3D", "Act3_Metro")
OUT_ACT4 = os.path.join(REPO_ROOT, "Art3D", "Act4_Archive")
OUT_FLORA = os.path.join(REPO_ROOT, "Art3D", "Flora")


def add_box(bm, tl, size, center, rot=(0.0, 0.0, 0.0), tag=0):
    mat = Matrix.Translation(center) @ Euler(rot, "XYZ").to_matrix().to_4x4()
    mat = mat @ Matrix.Diagonal((size[0], size[1], size[2], 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=mat)
    vs = set(res["verts"])
    for f in bm.faces:
        if all(v in vs for v in f.verts):
            f[tl] = tag


def add_cone(bm, tl, segs, r1, r2, depth, center, rot=(0.0, 0.0, 0.0), tag=0):
    mat = Matrix.Translation(center) @ Euler(rot, "XYZ").to_matrix().to_4x4()
    res = bmesh.ops.create_cone(
        bm, cap_ends=True, cap_tris=False, segments=segs,
        radius1=r1, radius2=r2, depth=depth, matrix=mat,
    )
    vs = set(res["verts"])
    for f in bm.faces:
        if all(v in vs for v in f.verts):
            f[tl] = tag


def add_ico(bm, tl, subdiv, radius, center, scale=(1.0, 1.0, 1.0), rot=(0.0, 0.0, 0.0), tag=0):
    mat = Matrix.Translation(center) @ Euler(rot, "XYZ").to_matrix().to_4x4()
    mat = mat @ Matrix.Diagonal((scale[0], scale[1], scale[2], 1.0))
    res = bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=radius, matrix=mat)
    vs = set(res["verts"])
    for f in bm.faces:
        if all(v in vs for v in f.verts):
            f[tl] = tag


def finish(name, bm, tl, palette, out_path, mode="hard", hemi_z=0.06):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    face_tags = [f[tl] for f in bm.faces]

    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)

    max_z = max((v.co.z for v in mesh.vertices), default=1.0)
    min_z = min((v.co.z for v in mesh.vertices), default=0.0)
    dz = max(max_z - min_z, 0.01)

    def color_fn(poly, _m):
        t = face_tags[poly.index] if poly.index < len(face_tags) else 0
        hex_c = palette.get(t, "#727874")
        h_ratio = (poly.center.z - min_z) / dz
        shade = 0.88 + 0.16 * h_ratio
        return v3.hex_to_linear_rgba(hex_c, shade)

    v3.assign_face_colors(obj, color_fn)
    v3.export_glb(obj, out_path, mode=mode, hemi_center_z=hemi_z)


def build_act1_forest():
    # 1. MegaRocks 2x2（多棱苔岩巨石阵 + 暗绿蕨丛 + 赭褐小木耳菌）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_ico(bm, tl, 1, 0.70, (-0.30, 0.18, 0.52), (1.16, 0.96, 0.92), (0.1, 0.2, 0.4), tag=0)
    add_ico(bm, tl, 1, 0.58, (0.38, -0.22, 0.40), (1.12, 1.05, 0.82), (-0.1, 0.15, -0.5), tag=0)
    add_ico(bm, tl, 1, 0.44, (0.28, 0.38, 0.30), (1.22, 0.86, 0.72), (0.0, 0.0, 0.8), tag=1)
    add_ico(bm, tl, 1, 0.38, (-0.42, -0.36, 0.26), (1.06, 1.12, 0.65), (0.0, 0.0, -0.4), tag=1)
    # 岩缝蕨叶扇与赭褐小菌伞（严格零大粉花、零动物）
    for k in range(4):
        ang = k * 0.9 + 0.4
        add_box(bm, tl, (0.34, 0.08, 0.03), (-0.02 + math.cos(ang) * 0.22, -0.42 + math.sin(ang) * 0.18, 0.14), (0.0, -0.35, ang), tag=2)
    for (mx, my, mz, mr) in [(-0.08, 0.56, 0.34, 0.085), (0.05, 0.62, 0.28, 0.065)]:
        add_cone(bm, tl, 7, mr, mr * 0.35, 0.05, (mx, my, mz), (0.1, 0.0, 0.0), tag=3)
    finish("PROP_Act1_MegaRocks_2x2", bm, tl, {0: "#545D57", 1: "#496649", 2: "#3B5B40", 3: "#8E6F4E"},
           os.path.join(OUT_ACT1, "PROP_Act1_MegaRocks_2x2.glb"))

    # 2. Log 2x1（带年轮端面与枝杈的青苔横倒木 + 小木耳）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 10, 0.29, 0.23, 1.72, (0.0, 0.0, 0.25), (0.0, math.pi * 0.5, 0.05), tag=0)
    add_cone(bm, tl, 8, 0.22, 0.22, 0.04, (-0.86, -0.04, 0.25), (0.0, math.pi * 0.5, 0.05), tag=2)
    add_cone(bm, tl, 6, 0.11, 0.05, 0.40, (-0.32, 0.16, 0.40), (-0.45, 0.55, 0.3), tag=0)
    add_ico(bm, tl, 1, 0.19, (0.18, 0.04, 0.45), (1.65, 0.92, 0.46), tag=1)
    add_ico(bm, tl, 1, 0.16, (-0.42, -0.04, 0.43), (1.35, 0.82, 0.46), tag=1)
    for (fx, fy, fz) in [(0.54, 0.22, 0.28), (0.62, 0.20, 0.22)]:
        add_cone(bm, tl, 7, 0.07, 0.03, 0.04, (fx, fy, fz), (0.4, 0.0, 0.0), tag=3)
    finish("PROP_Act1_Log_2x1", bm, tl, {0: "#5A4638", 1: "#4D6F4B", 2: "#8E775E", 3: "#9B7B54"},
           os.path.join(OUT_ACT1, "PROP_Act1_Log_2x1.glb"))

    # 3. Stump 2x1（盘根大树桩 + 年轮切面 + 5 条扶根 + 根间蕨丛）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 10, 0.58, 0.42, 0.96, (-0.10, 0.0, 0.48), tag=0)
    add_cone(bm, tl, 8, 0.40, 0.38, 0.06, (-0.10, 0.0, 0.96), tag=2)
    add_cone(bm, tl, 8, 0.22, 0.21, 0.075, (-0.10, 0.0, 0.97), tag=3)
    for rx, ry, ang in [(-0.56, 0.12, 0.3), (0.48, 0.18, -0.4), (0.58, -0.18, -0.8), (-0.42, -0.26, 0.9), (0.14, 0.42, 1.3)]:
        add_box(bm, tl, (0.54, 0.18, 0.20), (rx, ry, 0.12), (0.0, 0.24, ang), tag=0)
    add_ico(bm, tl, 1, 0.19, (0.36, 0.04, 0.26), (1.25, 1.0, 0.62), tag=1)
    finish("PROP_Act1_Stump_2x1", bm, tl, {0: "#544134", 1: "#4C6E4A", 2: "#8B755D", 3: "#75604A"},
           os.path.join(OUT_ACT1, "PROP_Act1_Stump_2x1.glb"))

    # 4. Tree 1x1（高耸密林古树：扶根树干 + 分杈树枝 + 5 团云状绘本树冠，触发北侧 Dither）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 8, 0.26, 0.12, 1.28, (0.0, 0.0, 0.64), (0.04, -0.03, 0.0), tag=0)
    for k in range(3):
        ang = k * (math.tau / 3.0) + 0.3
        add_box(bm, tl, (0.32, 0.11, 0.15), (math.cos(ang) * 0.20, math.sin(ang) * 0.20, 0.09), (0.0, 0.32, ang), tag=0)
    add_ico(bm, tl, 2, 0.60, (0.0, 0.0, 1.54), (1.14, 1.08, 0.82), tag=1)
    add_ico(bm, tl, 1, 0.46, (0.30, -0.18, 1.80), (1.02, 1.0, 0.80), tag=2)
    add_ico(bm, tl, 1, 0.42, (-0.28, 0.16, 1.86), (1.0, 1.0, 0.84), tag=2)
    add_ico(bm, tl, 1, 0.36, (-0.12, -0.26, 1.66), (1.05, 0.95, 0.78), tag=1)
    add_ico(bm, tl, 1, 0.34, (0.04, 0.12, 2.08), (1.0, 1.0, 0.75), tag=3)
    finish("PROP_Act1_Tree_1x1", bm, tl, {0: "#523F32", 1: "#3B5940", 2: "#4C6E4D", 3: "#5C7E57"},
           os.path.join(OUT_ACT1, "PROP_Act1_Tree_1x1.glb"), mode="flora", hemi_z=1.35)

    # 5. Stump 1x1（带年轮切面与苔帽的树桩）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 9, 0.42, 0.30, 0.56, (0.0, 0.0, 0.28), tag=0)
    add_cone(bm, tl, 8, 0.28, 0.27, 0.05, (0.0, 0.0, 0.56), tag=2)
    for ang in (0.4, 2.5, 4.7):
        add_box(bm, tl, (0.24, 0.10, 0.12), (math.cos(ang) * 0.30, math.sin(ang) * 0.30, 0.08), (0.0, 0.28, ang), tag=0)
    add_ico(bm, tl, 1, 0.16, (0.24, -0.16, 0.15), (1.1, 0.9, 0.6), tag=1)
    finish("PROP_Act1_Stump_1x1", bm, tl, {0: "#574336", 1: "#4C6C4A", 2: "#8E785F"},
           os.path.join(OUT_ACT1, "PROP_Act1_Stump_1x1.glb"))

    # 6. Boulder 1x1（双块叠棱苔石 + 草簇）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_ico(bm, tl, 1, 0.44, (-0.04, 0.02, 0.34), (1.08, 0.95, 0.84), (0.12, -0.15, 0.3), tag=0)
    add_ico(bm, tl, 1, 0.26, (0.22, -0.18, 0.20), (1.0, 0.9, 0.72), (-0.1, 0.1, 0.6), tag=0)
    add_ico(bm, tl, 1, 0.24, (0.14, 0.14, 0.48), (1.15, 0.92, 0.44), tag=1)
    finish("PROP_Act1_Boulder_1x1", bm, tl, {0: "#56605A", 1: "#4C6C4A"},
           os.path.join(OUT_ACT1, "PROP_Act1_Boulder_1x1.glb"))

    # 7. Sign 1x1（石堆基座 + 歪斜双木指路牌 + 缠绕青藤）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_ico(bm, tl, 1, 0.28, (0.0, 0.0, 0.14), (1.15, 1.0, 0.55), tag=2)
    add_cone(bm, tl, 6, 0.06, 0.048, 1.24, (0.02, 0.0, 0.66), (0.12, 0.16, 0.0), tag=0)
    add_box(bm, tl, (0.68, 0.06, 0.24), (0.12, -0.05, 1.08), (0.12, 0.16, 0.10), tag=1)
    add_box(bm, tl, (0.50, 0.05, 0.18), (0.02, -0.04, 0.80), (0.12, 0.16, -0.20), tag=3)
    add_ico(bm, tl, 1, 0.12, (-0.06, 0.04, 0.46), (1.0, 1.0, 1.25), tag=4)
    finish("PROP_Act1_Sign_1x1", bm, tl, {0: "#63544B", 1: "#825B44", 2: "#556058", 3: "#74523E", 4: "#486848"},
           os.path.join(OUT_ACT1, "PROP_Act1_Sign_1x1.glb"))


def build_act3_metro():
    # 8. Greenhouse 2x2（拱形锻铁玻璃温室残架 + 矮石墙基 + 斜裂淡青玻璃 + 室内暗绿蕨丛）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (1.78, 1.72, 0.26), (0.0, 0.0, 0.13), tag=0)
    for (px, py) in [(-0.78, -0.76), (0.0, -0.76), (0.78, -0.76), (-0.78, 0.76), (0.0, 0.76), (0.78, 0.76)]:
        add_box(bm, tl, (0.09, 0.09, 1.12), (px, py, 0.72), tag=1)
    # 人字温室顶梁骨架
    for rx in (-0.78, 0.0, 0.78):
        add_box(bm, tl, (0.08, 0.86, 0.08), (rx, -0.38, 1.44), (0.42, 0.0, 0.0), tag=1)
        add_box(bm, tl, (0.08, 0.86, 0.08), (rx, 0.38, 1.44), (-0.42, 0.0, 0.0), tag=1)
    add_box(bm, tl, (1.66, 0.08, 0.09), (0.0, 0.0, 1.62), tag=1)
    # 残存斜裂冷青玻璃屋顶片 + 室内暗绿蕨簇
    add_box(bm, tl, (0.80, 0.76, 0.04), (-0.36, -0.34, 1.46), (0.42, 0.0, 0.0), tag=2)
    add_box(bm, tl, (0.68, 0.64, 0.04), (0.38, 0.32, 1.44), (-0.42, 0.0, 0.04), tag=2)
    add_ico(bm, tl, 1, 0.44, (0.16, -0.14, 0.44), (1.35, 1.12, 0.68), tag=3)
    add_ico(bm, tl, 1, 0.32, (-0.32, 0.22, 0.38), (1.1, 1.1, 0.60), tag=3)
    finish("PROP_Act3_Greenhouse_2x2", bm, tl, {0: "#536068", 1: "#425056", 2: "#7CA7B2", 3: "#3B6254"},
           os.path.join(OUT_ACT3, "PROP_Act3_Greenhouse_2x2.glb"))

    # 9. Turnstile 2x1（双箱锈蚀地铁检票闸机 + 刷卡斜台 + 三杆转臂）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for sx in (-0.56, 0.56):
        add_box(bm, tl, (0.36, 0.66, 0.74), (sx, 0.0, 0.37), tag=0)
        add_box(bm, tl, (0.40, 0.70, 0.09), (sx, 0.0, 0.78), tag=1)
        add_box(bm, tl, (0.28, 0.24, 0.06), (sx, 0.26, 0.84), (0.26, 0.0, 0.0), tag=3)
    for (az, ar) in [(0.54, 0.08), (0.38, -0.14)]:
        add_cone(bm, tl, 6, 0.032, 0.028, 0.78, (0.0, 0.0, az), (0.0, math.pi * 0.5 + ar, 0.08), tag=2)
    add_cone(bm, tl, 6, 0.028, 0.024, 0.56, (-0.12, -0.10, 0.46), (0.35, math.pi * 0.42, -0.25), tag=2)
    finish("PROP_Act3_Turnstile_2x1", bm, tl, {0: "#54636D", 1: "#7B5B48", 2: "#939A9A", 3: "#C0A456"},
           os.path.join(OUT_ACT3, "PROP_Act3_Turnstile_2x1.glb"))

    # 10. Bench 2x1（铸铁支腿 + 三条板条木石站台长椅 + 靠背横梁）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for sx in (-0.58, 0.58):
        add_box(bm, tl, (0.14, 0.48, 0.38), (sx, 0.0, 0.19), tag=1)
        add_box(bm, tl, (0.10, 0.10, 0.42), (sx, -0.24, 0.56), (-0.16, 0.0, 0.0), tag=1)
    add_box(bm, tl, (1.68, 0.20, 0.09), (0.0, 0.12, 0.41), (0.0, 0.02, 0.0), tag=0)
    add_box(bm, tl, (1.64, 0.20, 0.09), (0.02, -0.12, 0.40), (0.04, -0.04, -0.02), tag=0)
    add_box(bm, tl, (1.64, 0.08, 0.16), (0.0, -0.28, 0.70), (-0.16, 0.02, 0.0), tag=2)
    finish("PROP_Act3_Bench_2x1", bm, tl, {0: "#75828A", 1: "#4C5862", 2: "#69777F"},
           os.path.join(OUT_ACT3, "PROP_Act3_Bench_2x1.glb"))

    # 11. Steel 1x1（高耸铆接工字钢承重柱 + 螺栓底板 + 斜撑肋板，触发北侧 Dither）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.68, 0.68, 0.20), (0.0, 0.0, 0.10), tag=2)
    add_box(bm, tl, (0.48, 0.10, 2.04), (0.0, 0.18, 1.18), tag=0)
    add_box(bm, tl, (0.48, 0.10, 2.04), (0.0, -0.18, 1.18), tag=0)
    add_box(bm, tl, (0.10, 0.36, 2.04), (0.0, 0.0, 1.18), tag=1)
    for hz in (0.55, 1.15, 1.75):
        add_box(bm, tl, (0.52, 0.44, 0.07), (0.0, 0.0, hz), tag=2)
    finish("PROP_Act3_Steel_1x1", bm, tl, {0: "#54626A", 1: "#7A5744", 2: "#46525A"},
           os.path.join(OUT_ACT3, "PROP_Act3_Steel_1x1.glb"))

    # 12. Grate 1x1（带通风格栅与压力阀门的地铁排水泵箱）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.76, 0.68, 0.54), (0.0, 0.0, 0.27), tag=0)
    for gy in (-0.18, 0.0, 0.18):
        add_box(bm, tl, (0.62, 0.09, 0.08), (0.0, gy, 0.57), tag=1)
    add_cone(bm, tl, 8, 0.11, 0.11, 0.32, (0.20, 0.0, 0.72), tag=2)
    add_cone(bm, tl, 8, 0.16, 0.16, 0.05, (0.20, 0.0, 0.89), tag=3)
    finish("PROP_Act3_Grate_1x1", bm, tl, {0: "#4F5E68", 1: "#7E5E48", 2: "#6D7C84", 3: "#B49652"},
           os.path.join(OUT_ACT3, "PROP_Act3_Grate_1x1.glb"))

    # 13. Pillar 1x1（站台瓷砖柱 + 警示黄环带 + 顶冠线脚）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.70, 0.70, 0.22), (0.0, 0.0, 0.11), tag=1)
    add_box(bm, tl, (0.56, 0.56, 0.96), (0.0, 0.0, 0.68), tag=0)
    add_box(bm, tl, (0.60, 0.60, 0.14), (0.0, 0.0, 0.88), tag=2)
    add_box(bm, tl, (0.64, 0.64, 0.12), (0.0, 0.0, 1.20), tag=1)
    finish("PROP_Act3_Pillar_1x1", bm, tl, {0: "#6B7C88", 1: "#4C5A64", 2: "#BEA256"},
           os.path.join(OUT_ACT3, "PROP_Act3_Pillar_1x1.glb"))


def build_act4_archive():
    # 14. Pod 2x2（停摆植物标本维生舱：八角洁净底座 + 淡青环带 + 玻璃舱 + 内封深绿蕨标本 + 双钛金支柱）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (1.72, 1.58, 0.26), (0.0, 0.0, 0.13), tag=0)
    add_cone(bm, tl, 12, 0.64, 0.62, 0.08, (0.0, 0.0, 0.30), tag=3)
    add_cone(bm, tl, 12, 0.56, 0.52, 1.06, (0.0, 0.0, 0.86), tag=2)
    # 舱内深绿植物标本剪影
    add_ico(bm, tl, 1, 0.30, (0.0, 0.0, 0.80), (0.9, 0.9, 1.35), tag=4)
    add_cone(bm, tl, 12, 0.64, 0.42, 0.26, (0.0, 0.0, 1.50), tag=1)
    for sx in (-0.66, 0.66):
        add_box(bm, tl, (0.14, 0.24, 1.24), (sx, 0.0, 0.88), tag=1)
    finish("PROP_Act4_Pod_2x2", bm, tl, {0: "#58626B", 1: "#7B868E", 2: "#739BA4", 3: "#5AAEC0", 4: "#386352"},
           os.path.join(OUT_ACT4, "PROP_Act4_Pod_2x2.glb"))

    # 15. Cabinet 2x1（倾倒多屉档案柜 + 错位拉出抽屉 + 散落档案盒）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (1.66, 0.66, 0.54), (0.0, 0.0, 0.27), (0.0, 0.0, 0.06), tag=0)
    add_box(bm, tl, (0.48, 0.52, 0.22), (-0.42, 0.26, 0.16), (0.0, 0.0, 0.22), tag=1)
    add_box(bm, tl, (0.46, 0.48, 0.18), (0.34, -0.24, 0.14), (0.0, 0.0, -0.18), tag=1)
    add_box(bm, tl, (0.52, 0.44, 0.16), (0.12, 0.04, 0.60), (0.04, -0.08, 0.12), tag=2)
    add_box(bm, tl, (0.34, 0.28, 0.10), (-0.36, -0.02, 0.58), (0.0, 0.0, -0.14), tag=3)
    finish("PROP_Act4_Cabinet_2x1", bm, tl, {0: "#5E6870", 1: "#7A848C", 2: "#9EA6A8", 3: "#C2B9A2"},
           os.path.join(OUT_ACT4, "PROP_Act4_Cabinet_2x1.glb"))

    # 16. Incubator 2x1（裂开玻璃培养箱 + 内部植物托盘 + 淡青指示条）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (1.70, 0.74, 0.34), (0.0, 0.0, 0.17), tag=0)
    add_box(bm, tl, (1.52, 0.58, 0.50), (0.0, 0.0, 0.58), tag=2)
    add_ico(bm, tl, 1, 0.22, (-0.28, 0.0, 0.46), (1.3, 0.9, 0.65), tag=4)
    add_box(bm, tl, (1.66, 0.70, 0.12), (0.0, 0.0, 0.88), (0.0, 0.06, 0.0), tag=1)
    add_box(bm, tl, (0.64, 0.06, 0.06), (0.0, 0.38, 0.24), tag=3)
    finish("PROP_Act4_Incubator_2x1", bm, tl, {0: "#5B666E", 1: "#828D94", 2: "#7CA6AA", 3: "#60B2C0", 4: "#3F6A56"},
           os.path.join(OUT_ACT4, "PROP_Act4_Incubator_2x1.glb"))

    # 17. Server 1x1（高耸档案数据机柜 + 多层百叶模块 + 淡青/琥珀状态灯，触发北侧 Dither）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.76, 0.70, 0.20), (0.0, 0.0, 0.10), tag=1)
    add_box(bm, tl, (0.64, 0.58, 1.94), (0.0, 0.0, 1.15), (0.03, -0.02, 0.0), tag=0)
    for sz in (0.74, 1.16, 1.58):
        add_box(bm, tl, (0.52, 0.06, 0.24), (0.0, 0.30, sz), tag=2)
    add_box(bm, tl, (0.14, 0.07, 0.05), (-0.16, 0.31, 1.88), tag=3)
    add_box(bm, tl, (0.10, 0.07, 0.05), (0.16, 0.31, 1.88), tag=4)
    finish("PROP_Act4_Server_1x1", bm, tl, {0: "#545F69", 1: "#6C7780", 2: "#8EA0A8", 3: "#62B8C8", 4: "#D4A456"},
           os.path.join(OUT_ACT4, "PROP_Act4_Server_1x1.glb"))

    # 18. Terminal 1x1（旧观测终端台 + 键盘坡面 + 凹陷 CRT 显示器）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.74, 0.64, 0.54), (0.0, 0.0, 0.27), tag=0)
    add_box(bm, tl, (0.62, 0.26, 0.08), (0.0, 0.18, 0.56), (0.18, 0.0, 0.0), tag=1)
    add_box(bm, tl, (0.58, 0.42, 0.38), (0.0, -0.08, 0.76), (0.24, 0.0, 0.0), tag=1)
    add_box(bm, tl, (0.46, 0.06, 0.26), (0.0, 0.12, 0.78), (0.24, 0.0, 0.0), tag=2)
    finish("PROP_Act4_Terminal_1x1", bm, tl, {0: "#5C6770", 1: "#7E8992", 2: "#689EA8"},
           os.path.join(OUT_ACT4, "PROP_Act4_Terminal_1x1.glb"))

    # 19. Crate 1x1（肋条气密标本箱 + 四角护角 + 锁扣）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.74, 0.72, 0.60), (0.0, 0.0, 0.30), (0.0, 0.0, 0.08), tag=0)
    add_box(bm, tl, (0.80, 0.78, 0.11), (0.0, 0.0, 0.63), (0.0, 0.0, 0.08), tag=1)
    add_box(bm, tl, (0.16, 0.76, 0.18), (0.0, 0.0, 0.52), (0.0, 0.0, 0.08), tag=2)
    add_box(bm, tl, (0.42, 0.14, 0.06), (0.0, 0.0, 0.71), (0.0, 0.0, 0.08), tag=2)
    finish("PROP_Act4_Crate_1x1", bm, tl, {0: "#68727B", 1: "#8B959C", 2: "#505A64"},
           os.path.join(OUT_ACT4, "PROP_Act4_Crate_1x1.glb"))


def build_mech_a1_and_c():
    # 20. FLORA_MechA1_Pad_01（多层放射状菌褶感应菌垫）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 12, 0.45, 0.40, 0.04, (0.0, 0.0, 0.02), tag=0)
    add_cone(bm, tl, 12, 0.31, 0.28, 0.058, (0.0, 0.0, 0.036), tag=1)
    for k in range(6):
        ang = k * (math.tau / 6.0)
        add_box(bm, tl, (0.34, 0.045, 0.024), (math.cos(ang) * 0.22, math.sin(ang) * 0.22, 0.048), (0.0, 0.0, ang), tag=1)
    add_cone(bm, tl, 10, 0.17, 0.14, 0.082, (0.0, 0.0, 0.056), tag=2)
    finish("FLORA_MechA1_Pad_01", bm, tl, {0: "#485046", 1: "#A4ACA2", 2: "#F8FAF8"},
           os.path.join(OUT_FLORA, "FLORA_MechA1_Pad_01.glb"), mode="flora", hemi_z=0.0)

    # 21. FLORA_MechA1_Bud_01（螺旋茎秆 + 5 片暗萼包裹的紧闭荧光孢子苞）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 8, 0.12, 0.08, 0.26, (0.0, 0.0, 0.13), tag=0)
    add_ico(bm, tl, 1, 0.23, (0.0, 0.0, 0.34), (0.94, 0.94, 1.18), tag=2)
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.3
        add_ico(bm, tl, 1, 0.11, (math.cos(ang) * 0.16, math.sin(ang) * 0.16, 0.22), (1.0, 0.88, 1.05), tag=1)
    finish("FLORA_MechA1_Bud_01", bm, tl, {0: "#484C42", 1: "#8E948C", 2: "#F8FAF8"},
           os.path.join(OUT_FLORA, "FLORA_MechA1_Bud_01.glb"), mode="flora", hemi_z=0.08)

    # 22. FLORA_MechA1_Bloom_01（层叠伞菌孢子花簇：6 瓣波浪伞冠 + 3 伴生小伞菌）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 8, 0.14, 0.08, 0.38, (0.0, 0.0, 0.19), tag=0)
    add_cone(bm, tl, 12, 0.44, 0.18, 0.19, (0.0, 0.0, 0.42), tag=2)
    for k in range(6):
        ang = k * (math.tau / 6.0)
        add_ico(bm, tl, 1, 0.16, (math.cos(ang) * 0.27, math.sin(ang) * 0.27, 0.38), (1.12, 0.90, 0.56), tag=2)
    for (sx, sy, sh, sr) in [(-0.26, -0.20, 0.24, 0.19), (0.28, 0.18, 0.26, 0.20), (-0.18, 0.26, 0.20, 0.15)]:
        add_cone(bm, tl, 6, 0.07, 0.05, sh, (sx, sy, sh * 0.5), tag=0)
        add_cone(bm, tl, 9, sr, sr * 0.4, 0.12, (sx, sy, sh + 0.05), tag=1)
    finish("FLORA_MechA1_Bloom_01", bm, tl, {0: "#474D42", 1: "#D4D8D4", 2: "#FAFDF9"},
           os.path.join(OUT_FLORA, "FLORA_MechA1_Bloom_01.glb"), mode="flora", hemi_z=0.10)

    # 23. FLORA_MechC_MotherClosed_01（巨型深翠隐头无花果母囊，浑圆带 8 道清晰棱纹与金环顶孔）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_ico(bm, tl, 2, 0.46, (0.0, 0.0, 0.42), (1.06, 1.06, 0.94), tag=0)
    for k in range(8):
        ang = k * (math.tau / 8.0)
        add_ico(bm, tl, 1, 0.18, (math.cos(ang) * 0.34, math.sin(ang) * 0.34, 0.40), (0.65, 0.65, 1.45), (0.0, 0.0, ang), tag=1)
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.2
        add_box(bm, tl, (0.36, 0.16, 0.07), (math.cos(ang) * 0.36, math.sin(ang) * 0.36, 0.06), (0.0, -0.18, ang), tag=2)
    add_cone(bm, tl, 10, 0.19, 0.13, 0.11, (0.0, 0.0, 0.84), tag=3)
    finish("FLORA_MechC_MotherClosed_01", bm, tl, {0: "#245C4E", 1: "#2E715F", 2: "#1D493E", 3: "#EAD69A"},
           os.path.join(OUT_FLORA, "FLORA_MechC_MotherClosed_01.glb"), mode="flora", hemi_z=0.18)

    # 24. FLORA_MechC_MotherOpen_01（5 瓣厚实裂开摊平，露出暖金发光内花盘通行区）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 12, 0.31, 0.28, 0.04, (0.0, 0.0, 0.02), tag=2)
    for k in range(5):
        ang = k * (math.tau / 5.0)
        add_ico(bm, tl, 1, 0.21, (math.cos(ang) * 0.34, math.sin(ang) * 0.34, 0.06), (1.28, 0.86, 0.32), (0.0, 0.12, ang), tag=0)
        add_ico(bm, tl, 1, 0.14, (math.cos(ang) * 0.28, math.sin(ang) * 0.28, 0.088), (1.12, 0.76, 0.22), (0.0, 0.08, ang), tag=1)
    finish("FLORA_MechC_MotherOpen_01", bm, tl, {0: "#275E50", 1: "#DEC88E", 2: "#F6EBC4"},
           os.path.join(OUT_FLORA, "FLORA_MechC_MotherOpen_01.glb"), mode="flora", hemi_z=0.0)

    # 25. FLORA_MechC_Pod4_01（四棱裂果花粉小果，中性白果囊供按 key_id 染色）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 6, 0.06, 0.04, 0.18, (0.0, 0.0, 0.09), tag=0)
    add_cone(bm, tl, 8, 0.18, 0.08, 0.06, (0.0, 0.0, 0.16), tag=0)
    add_ico(bm, tl, 1, 0.22, (0.0, 0.0, 0.32), (0.95, 0.95, 1.15), tag=1)
    for k in range(4):
        ang = k * (math.tau / 4.0)
        add_box(bm, tl, (0.14, 0.14, 0.34), (math.cos(ang) * 0.14, math.sin(ang) * 0.14, 0.32), (0.0, 0.0, ang), tag=2)
    finish("FLORA_MechC_Pod4_01", bm, tl, {0: "#355E4E", 1: "#EAECE8", 2: "#FFFFFF"},
           os.path.join(OUT_FLORA, "FLORA_MechC_Pod4_01.glb"), mode="flora", hemi_z=0.14)

    # 26. FLORA_MechC_Pod3_01（三瓣垂果花粉小果）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 6, 0.06, 0.04, 0.20, (0.0, 0.0, 0.10), tag=0)
    add_cone(bm, tl, 8, 0.16, 0.08, 0.06, (0.0, 0.0, 0.17), tag=0)
    for k in range(3):
        ang = k * (math.tau / 3.0)
        add_ico(bm, tl, 1, 0.18, (math.cos(ang) * 0.14, math.sin(ang) * 0.14, 0.32), (0.95, 0.85, 1.25), (0.0, 0.16, ang), tag=2)
    add_ico(bm, tl, 1, 0.14, (0.0, 0.0, 0.44), (0.9, 0.9, 0.8), tag=1)
    finish("FLORA_MechC_Pod3_01", bm, tl, {0: "#355E4E", 1: "#DCE2DC", 2: "#FFFFFF"},
           os.path.join(OUT_FLORA, "FLORA_MechC_Pod3_01.glb"), mode="flora", hemi_z=0.14)

    # 27. FLORA_MechC_Pod5_01（五角星囊花粉小果）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 6, 0.06, 0.04, 0.18, (0.0, 0.0, 0.09), tag=0)
    add_cone(bm, tl, 8, 0.17, 0.08, 0.06, (0.0, 0.0, 0.16), tag=0)
    add_ico(bm, tl, 1, 0.20, (0.0, 0.0, 0.34), (1.0, 1.0, 0.95), tag=1)
    for k in range(5):
        ang = k * (math.tau / 5.0)
        add_cone(bm, tl, 4, 0.11, 0.02, 0.24, (math.cos(ang) * 0.18, math.sin(ang) * 0.18, 0.34), (0.0, math.pi * 0.42, ang), tag=2)
    finish("FLORA_MechC_Pod5_01", bm, tl, {0: "#355E4E", 1: "#E4E8E4", 2: "#FFFFFF"},
           os.path.join(OUT_FLORA, "FLORA_MechC_Pod5_01.glb"), mode="flora", hemi_z=0.14)


if __name__ == "__main__":
    build_act1_forest()
    build_act3_metro()
    build_act4_archive()
    build_mech_a1_and_c()
    print("[V3 Export] Done: 27 Phase 2 GLB assets generated.")
