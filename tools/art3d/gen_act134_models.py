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
    # 1. MegaRocks 2x2（苔岩巨石阵）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_ico(bm, tl, 1, 0.68, (-0.30, 0.20, 0.52), (1.15, 0.95, 0.88), (0.1, 0.2, 0.4), tag=0)
    add_ico(bm, tl, 1, 0.56, (0.38, -0.22, 0.40), (1.10, 1.05, 0.80), (-0.1, 0.15, -0.5), tag=0)
    add_ico(bm, tl, 1, 0.42, (0.28, 0.38, 0.30), (1.20, 0.85, 0.72), (0.0, 0.0, 0.8), tag=1)
    add_ico(bm, tl, 1, 0.36, (-0.42, -0.36, 0.26), (1.05, 1.10, 0.65), (0.0, 0.0, -0.4), tag=1)
    finish("PROP_Act1_MegaRocks_2x2", bm, tl, {0: "#545D57", 1: "#49634A"},
           os.path.join(OUT_ACT1, "PROP_Act1_MegaRocks_2x2.glb"))

    # 2. Log 2x1（青苔横倒木）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 9, 0.28, 0.23, 1.72, (0.0, 0.0, 0.24), (0.0, math.pi * 0.5, 0.05), tag=0)
    add_cone(bm, tl, 6, 0.10, 0.05, 0.36, (-0.32, 0.16, 0.38), (-0.45, 0.55, 0.3), tag=0)
    add_ico(bm, tl, 1, 0.18, (0.18, 0.04, 0.44), (1.6, 0.9, 0.45), tag=1)
    add_ico(bm, tl, 1, 0.15, (-0.42, -0.04, 0.42), (1.3, 0.8, 0.45), tag=1)
    finish("PROP_Act1_Log_2x1", bm, tl, {0: "#5A4638", 1: "#4F6F4E"},
           os.path.join(OUT_ACT1, "PROP_Act1_Log_2x1.glb"))

    # 3. Stump 2x1（盘根大树桩）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 10, 0.56, 0.42, 0.96, (-0.10, 0.0, 0.48), tag=0)
    add_cone(bm, tl, 8, 0.40, 0.38, 0.06, (-0.10, 0.0, 0.96), tag=2)
    for rx, ry, ang in [(-0.56, 0.12, 0.3), (0.48, 0.18, -0.4), (0.58, -0.18, -0.8), (-0.42, -0.26, 0.9)]:
        add_box(bm, tl, (0.52, 0.18, 0.20), (rx, ry, 0.12), (0.0, 0.22, ang), tag=0)
    add_ico(bm, tl, 1, 0.18, (0.36, 0.04, 0.26), (1.2, 1.0, 0.6), tag=1)
    finish("PROP_Act1_Stump_2x1", bm, tl, {0: "#544134", 1: "#4D6D4B", 2: "#8B755D"},
           os.path.join(OUT_ACT1, "PROP_Act1_Stump_2x1.glb"))

    # 4. Tree 1x1（高耸密林树冠，高 ~2.25 格，触发 Dither 遮挡透视）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 8, 0.24, 0.13, 1.25, (0.0, 0.0, 0.62), (0.04, -0.03, 0.0), tag=0)
    add_ico(bm, tl, 2, 0.62, (0.0, 0.0, 1.56), (1.12, 1.08, 0.84), tag=1)
    add_ico(bm, tl, 1, 0.46, (0.28, -0.18, 1.82), (1.0, 1.0, 0.82), tag=2)
    add_ico(bm, tl, 1, 0.42, (-0.26, 0.16, 1.88), (1.0, 1.0, 0.85), tag=2)
    finish("PROP_Act1_Tree_1x1", bm, tl, {0: "#523F32", 1: "#3D5B42", 2: "#4E704F"},
           os.path.join(OUT_ACT1, "PROP_Act1_Tree_1x1.glb"), mode="flora", hemi_z=1.35)

    # 5. Stump 1x1
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 9, 0.40, 0.30, 0.56, (0.0, 0.0, 0.28), tag=0)
    add_cone(bm, tl, 8, 0.28, 0.27, 0.05, (0.0, 0.0, 0.56), tag=2)
    add_ico(bm, tl, 1, 0.15, (0.24, -0.16, 0.14), (1.1, 0.9, 0.6), tag=1)
    finish("PROP_Act1_Stump_1x1", bm, tl, {0: "#574336", 1: "#4C6C4A", 2: "#8E785F"},
           os.path.join(OUT_ACT1, "PROP_Act1_Stump_1x1.glb"))

    # 6. Boulder 1x1
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_ico(bm, tl, 1, 0.44, (0.0, 0.0, 0.34), (1.08, 0.95, 0.82), (0.12, -0.15, 0.3), tag=0)
    add_ico(bm, tl, 1, 0.24, (0.18, 0.16, 0.46), (1.1, 0.9, 0.45), tag=1)
    finish("PROP_Act1_Boulder_1x1", bm, tl, {0: "#56605A", 1: "#4C6A4A"},
           os.path.join(OUT_ACT1, "PROP_Act1_Boulder_1x1.glb"))

    # 7. Sign 1x1（半埋倾斜锈路牌地标）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_ico(bm, tl, 1, 0.28, (0.0, 0.0, 0.14), (1.1, 1.0, 0.55), tag=2)
    add_cone(bm, tl, 6, 0.055, 0.048, 1.15, (0.02, 0.0, 0.62), (0.14, 0.18, 0.0), tag=0)
    add_box(bm, tl, (0.64, 0.06, 0.36), (0.12, -0.06, 1.04), (0.14, 0.18, 0.12), tag=1)
    finish("PROP_Act1_Sign_1x1", bm, tl, {0: "#63544B", 1: "#7F5943", 2: "#4B6648"},
           os.path.join(OUT_ACT1, "PROP_Act1_Sign_1x1.glb"))


def build_act3_metro():
    # 8. Greenhouse 2x2（碎裂铁艺温室玻璃框）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (1.76, 1.72, 0.24), (0.0, 0.0, 0.12), tag=0)
    for (px, py) in [(-0.78, -0.76), (0.78, -0.76), (-0.78, 0.76), (0.78, 0.76)]:
        add_box(bm, tl, (0.10, 0.10, 1.18), (px, py, 0.74), tag=1)
    add_box(bm, tl, (1.66, 0.08, 0.08), (0.0, -0.76, 1.30), tag=1)
    add_box(bm, tl, (1.66, 0.08, 0.08), (0.0, 0.76, 1.30), tag=1)
    add_box(bm, tl, (0.08, 1.60, 0.08), (-0.78, 0.0, 1.30), tag=1)
    add_box(bm, tl, (0.08, 1.60, 0.08), (0.78, 0.0, 1.30), tag=1)
    # 局部残存冷青碎玻璃斜片 + 室内深绿苔丛
    add_box(bm, tl, (0.85, 0.78, 0.05), (-0.30, 0.18, 1.46), (0.28, -0.22, 0.05), tag=2)
    add_ico(bm, tl, 1, 0.42, (0.20, -0.14, 0.44), (1.3, 1.1, 0.65), tag=3)
    finish("PROP_Act3_Greenhouse_2x2", bm, tl, {0: "#536068", 1: "#455359", 2: "#7BA4AE", 3: "#3E6254"},
           os.path.join(OUT_ACT3, "PROP_Act3_Greenhouse_2x2.glb"))

    # 9. Turnstile 2x1（锈蚀地铁旋转闸机）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for sx in (-0.54, 0.54):
        add_box(bm, tl, (0.34, 0.62, 0.74), (sx, 0.0, 0.37), tag=0)
        add_box(bm, tl, (0.38, 0.66, 0.10), (sx, 0.0, 0.78), tag=1)
    add_box(bm, tl, (0.76, 0.06, 0.10), (0.0, 0.0, 0.52), (0.0, 0.12, 0.08), tag=2)
    add_box(bm, tl, (0.70, 0.06, 0.08), (0.0, -0.08, 0.34), (0.0, -0.18, -0.06), tag=2)
    finish("PROP_Act3_Turnstile_2x1", bm, tl, {0: "#54636D", 1: "#795A48", 2: "#8F9696"},
           os.path.join(OUT_ACT3, "PROP_Act3_Turnstile_2x1.glb"))

    # 10. Bench 2x1（开裂站台石凳）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.26, 0.44, 0.36), (-0.56, 0.0, 0.18), tag=1)
    add_box(bm, tl, (0.26, 0.44, 0.36), (0.56, 0.0, 0.18), tag=1)
    add_box(bm, tl, (0.94, 0.54, 0.14), (-0.42, 0.0, 0.42), (0.0, 0.04, 0.02), tag=0)
    add_box(bm, tl, (0.86, 0.54, 0.14), (0.46, 0.02, 0.40), (0.04, -0.07, -0.04), tag=0)
    finish("PROP_Act3_Bench_2x1", bm, tl, {0: "#717E86", 1: "#55616A"},
           os.path.join(OUT_ACT3, "PROP_Act3_Bench_2x1.glb"))

    # 11. Steel 1x1（高耸 H 型工字钢承重柱，高 ~2.20 格，触发 Dither 遮挡）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.64, 0.64, 0.22), (0.0, 0.0, 0.11), tag=2)
    add_box(bm, tl, (0.46, 0.10, 2.02), (0.0, 0.18, 1.18), tag=0)
    add_box(bm, tl, (0.46, 0.10, 2.02), (0.0, -0.18, 1.18), tag=0)
    add_box(bm, tl, (0.10, 0.36, 2.02), (0.0, 0.0, 1.18), tag=1)
    finish("PROP_Act3_Steel_1x1", bm, tl, {0: "#54626A", 1: "#745544", 2: "#4A565E"},
           os.path.join(OUT_ACT3, "PROP_Act3_Steel_1x1.glb"))

    # 12. Grate 1x1（排水泵箱）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.74, 0.66, 0.56), (0.0, 0.0, 0.28), tag=0)
    add_box(bm, tl, (0.62, 0.54, 0.10), (0.0, 0.0, 0.60), tag=1)
    add_cone(bm, tl, 8, 0.12, 0.12, 0.26, (0.18, 0.0, 0.72), tag=2)
    finish("PROP_Act3_Grate_1x1", bm, tl, {0: "#4F5E68", 1: "#7E5E48", 2: "#6D7C84"},
           os.path.join(OUT_ACT3, "PROP_Act3_Grate_1x1.glb"))

    # 13. Pillar 1x1（站台瓷砖柱）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.66, 0.66, 0.24), (0.0, 0.0, 0.12), tag=1)
    add_box(bm, tl, (0.54, 0.54, 0.92), (0.0, 0.0, 0.68), tag=0)
    add_box(bm, tl, (0.60, 0.60, 0.14), (0.0, 0.0, 1.18), tag=2)
    finish("PROP_Act3_Pillar_1x1", bm, tl, {0: "#6B7C88", 1: "#4E5C66", 2: "#B09652"},
           os.path.join(OUT_ACT3, "PROP_Act3_Pillar_1x1.glb"))


def build_act4_archive():
    # 14. Pod 2x2（停摆旧文明维生舱）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (1.68, 1.54, 0.30), (0.0, 0.0, 0.15), tag=0)
    add_cone(bm, tl, 12, 0.56, 0.52, 1.10, (0.0, 0.0, 0.82), tag=2)
    add_cone(bm, tl, 12, 0.62, 0.44, 0.24, (0.0, 0.0, 1.46), tag=1)
    for sx in (-0.64, 0.64):
        add_box(bm, tl, (0.14, 0.24, 1.18), (sx, 0.0, 0.86), tag=1)
    finish("PROP_Act4_Pod_2x2", bm, tl, {0: "#58626B", 1: "#7B868E", 2: "#6F949C"},
           os.path.join(OUT_ACT4, "PROP_Act4_Pod_2x2.glb"))

    # 15. Cabinet 2x1（倾倒铁皮档案柜）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (1.64, 0.64, 0.54), (0.0, 0.0, 0.27), (0.0, 0.0, 0.06), tag=0)
    add_box(bm, tl, (0.48, 0.50, 0.22), (-0.42, 0.24, 0.16), (0.0, 0.0, 0.22), tag=1)
    add_box(bm, tl, (0.46, 0.46, 0.18), (0.34, -0.22, 0.14), (0.0, 0.0, -0.18), tag=1)
    add_box(bm, tl, (0.52, 0.44, 0.16), (0.12, 0.04, 0.60), (0.04, -0.08, 0.12), tag=2)
    finish("PROP_Act4_Cabinet_2x1", bm, tl, {0: "#5E6870", 1: "#78828A", 2: "#9AA2A4"},
           os.path.join(OUT_ACT4, "PROP_Act4_Cabinet_2x1.glb"))

    # 16. Incubator 2x1（裂开玻璃培养箱）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (1.68, 0.72, 0.34), (0.0, 0.0, 0.17), tag=0)
    add_box(bm, tl, (1.52, 0.58, 0.52), (0.0, 0.0, 0.58), tag=2)
    add_box(bm, tl, (1.64, 0.68, 0.12), (0.0, 0.0, 0.88), (0.0, 0.06, 0.0), tag=1)
    finish("PROP_Act4_Incubator_2x1", bm, tl, {0: "#5B666E", 1: "#828D94", 2: "#7AA4A8"},
           os.path.join(OUT_ACT4, "PROP_Act4_Incubator_2x1.glb"))

    # 17. Server 1x1（高耸档案数据机柜，高 ~2.15 格，触发 Dither 遮挡）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.74, 0.68, 0.20), (0.0, 0.0, 0.10), tag=1)
    add_box(bm, tl, (0.64, 0.58, 1.92), (0.0, 0.0, 1.14), (0.03, -0.02, 0.0), tag=0)
    add_box(bm, tl, (0.52, 0.06, 0.24), (0.0, 0.30, 1.56), tag=2)
    add_box(bm, tl, (0.52, 0.06, 0.24), (0.0, 0.30, 1.12), tag=2)
    finish("PROP_Act4_Server_1x1", bm, tl, {0: "#545F69", 1: "#6C7780", 2: "#8EA0A8"},
           os.path.join(OUT_ACT4, "PROP_Act4_Server_1x1.glb"))

    # 18. Terminal 1x1（旧终端台）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.72, 0.62, 0.58), (0.0, 0.0, 0.29), tag=0)
    add_box(bm, tl, (0.58, 0.44, 0.38), (0.0, -0.06, 0.74), (0.28, 0.0, 0.0), tag=1)
    add_box(bm, tl, (0.46, 0.06, 0.26), (0.0, 0.14, 0.76), (0.28, 0.0, 0.0), tag=2)
    finish("PROP_Act4_Terminal_1x1", bm, tl, {0: "#5C6770", 1: "#7B868E", 2: "#6F8A92"},
           os.path.join(OUT_ACT4, "PROP_Act4_Terminal_1x1.glb"))

    # 19. Crate 1x1（洁净室封存箱）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_box(bm, tl, (0.74, 0.72, 0.62), (0.0, 0.0, 0.31), (0.0, 0.0, 0.08), tag=0)
    add_box(bm, tl, (0.78, 0.76, 0.10), (0.0, 0.0, 0.64), (0.0, 0.0, 0.08), tag=1)
    finish("PROP_Act4_Crate_1x1", bm, tl, {0: "#68727B", 1: "#8B959C"},
           os.path.join(OUT_ACT4, "PROP_Act4_Crate_1x1.glb"))


def build_mech_a1_and_c():
    # 20. FLORA_MechA1_Pad_01（扁平同心感应菌垫，高光中心中性白供程序染色）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 12, 0.44, 0.40, 0.04, (0.0, 0.0, 0.02), tag=0)
    add_cone(bm, tl, 12, 0.30, 0.28, 0.055, (0.0, 0.0, 0.035), tag=1)
    add_cone(bm, tl, 10, 0.16, 0.14, 0.075, (0.0, 0.0, 0.05), tag=2)
    finish("FLORA_MechA1_Pad_01", bm, tl, {0: "#4A5248", 1: "#9DA49A", 2: "#F4F6F4"},
           os.path.join(OUT_FLORA, "FLORA_MechA1_Pad_01.glb"), mode="flora", hemi_z=0.0)

    # 21. FLORA_MechA1_Bud_01（紧闭脉动孢子苞）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 8, 0.12, 0.08, 0.24, (0.0, 0.0, 0.12), tag=0)
    add_ico(bm, tl, 1, 0.22, (0.0, 0.0, 0.32), (0.95, 0.95, 1.15), tag=2)
    for k in range(4):
        ang = k * (math.tau / 4.0) + 0.3
        add_ico(bm, tl, 1, 0.11, (math.cos(ang) * 0.16, math.sin(ang) * 0.16, 0.20), (1.0, 1.0, 0.9), tag=1)
    finish("FLORA_MechA1_Bud_01", bm, tl, {0: "#4A4E44", 1: "#8E948C", 2: "#F6F8F6"},
           os.path.join(OUT_FLORA, "FLORA_MechA1_Bud_01.glb"), mode="flora", hemi_z=0.08)

    # 22. FLORA_MechA1_Bloom_01（伞菌 × 孢子花簇子实体，波浪菌伞为中性白供荧光染色）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 8, 0.13, 0.08, 0.36, (0.0, 0.0, 0.18), tag=0)
    add_cone(bm, tl, 12, 0.42, 0.18, 0.18, (0.0, 0.0, 0.40), tag=2)
    for k in range(5):
        ang = k * (math.tau / 5.0)
        add_ico(bm, tl, 1, 0.16, (math.cos(ang) * 0.26, math.sin(ang) * 0.26, 0.36), (1.1, 0.9, 0.55), tag=2)
    for (sx, sy, sh, sr) in [(-0.26, -0.20, 0.24, 0.18), (0.28, 0.18, 0.26, 0.19)]:
        add_cone(bm, tl, 6, 0.07, 0.05, sh, (sx, sy, sh * 0.5), tag=0)
        add_cone(bm, tl, 9, sr, sr * 0.4, 0.12, (sx, sy, sh + 0.05), tag=1)
    finish("FLORA_MechA1_Bloom_01", bm, tl, {0: "#474D42", 1: "#D0D4D0", 2: "#F8FAF8"},
           os.path.join(OUT_FLORA, "FLORA_MechA1_Bloom_01.glb"), mode="flora", hemi_z=0.10)

    # 23. FLORA_MechC_MotherClosed_01（巨型深翠隐头无花果母囊，浑圆带纵向棱纹）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    # 浑圆厚实果囊主体
    add_ico(bm, tl, 2, 0.46, (0.0, 0.0, 0.42), (1.06, 1.06, 0.94), tag=0)
    # 8 道柔和纵向棱纹
    for k in range(8):
        ang = k * (math.tau / 8.0)
        add_ico(bm, tl, 1, 0.18, (math.cos(ang) * 0.34, math.sin(ang) * 0.34, 0.40), (0.65, 0.65, 1.45), (0.0, 0.0, ang), tag=1)
    # 基部深青托叶
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.2
        add_box(bm, tl, (0.34, 0.16, 0.07), (math.cos(ang) * 0.36, math.sin(ang) * 0.36, 0.06), (0.0, -0.18, ang), tag=2)
    # 顶孔微光冠口
    add_cone(bm, tl, 10, 0.18, 0.13, 0.10, (0.0, 0.0, 0.84), tag=3)
    finish("FLORA_MechC_MotherClosed_01", bm, tl, {0: "#245C4E", 1: "#2E6F5E", 2: "#1D493E", 3: "#E8D598"},
           os.path.join(OUT_FLORA, "FLORA_MechC_MotherClosed_01.glb"), mode="flora", hemi_z=0.18)

    # 24. FLORA_MechC_MotherOpen_01（5 瓣裂开摊平，露出柔和发光内花盘通行区）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    # 中心柔和发光内花盘（低平可走）
    add_cone(bm, tl, 12, 0.30, 0.28, 0.04, (0.0, 0.0, 0.02), tag=2)
    # 5 瓣厚实摊平果壳瓣
    for k in range(5):
        ang = k * (math.tau / 5.0)
        add_ico(bm, tl, 1, 0.20, (math.cos(ang) * 0.34, math.sin(ang) * 0.34, 0.06), (1.25, 0.85, 0.32), (0.0, 0.12, ang), tag=0)
        add_ico(bm, tl, 1, 0.14, (math.cos(ang) * 0.28, math.sin(ang) * 0.28, 0.085), (1.1, 0.75, 0.22), (0.0, 0.08, ang), tag=1)
    finish("FLORA_MechC_MotherOpen_01", bm, tl, {0: "#275E50", 1: "#D9C48A", 2: "#F2E6BE"},
           os.path.join(OUT_FLORA, "FLORA_MechC_MotherOpen_01.glb"), mode="flora", hemi_z=0.0)

    # 25. FLORA_MechC_Pod4_01（四棱裂果花粉小果，中性白果囊供按 key_id 染色）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 6, 0.05, 0.04, 0.18, (0.0, 0.0, 0.09), tag=0)
    add_ico(bm, tl, 1, 0.22, (0.0, 0.0, 0.30), (0.95, 0.95, 1.15), tag=1)
    for k in range(4):
        ang = k * (math.tau / 4.0)
        add_box(bm, tl, (0.14, 0.14, 0.34), (math.cos(ang) * 0.14, math.sin(ang) * 0.14, 0.30), (0.0, 0.0, ang), tag=2)
    finish("FLORA_MechC_Pod4_01", bm, tl, {0: "#355E4E", 1: "#EAECE8", 2: "#FFFFFF"},
           os.path.join(OUT_FLORA, "FLORA_MechC_Pod4_01.glb"), mode="flora", hemi_z=0.14)

    # 26. FLORA_MechC_Pod3_01（三瓣垂果花粉小果）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 6, 0.05, 0.04, 0.20, (0.0, 0.0, 0.10), tag=0)
    for k in range(3):
        ang = k * (math.tau / 3.0)
        add_ico(bm, tl, 1, 0.18, (math.cos(ang) * 0.14, math.sin(ang) * 0.14, 0.30), (0.95, 0.85, 1.25), (0.0, 0.16, ang), tag=2)
    add_ico(bm, tl, 1, 0.14, (0.0, 0.0, 0.42), (0.9, 0.9, 0.8), tag=1)
    finish("FLORA_MechC_Pod3_01", bm, tl, {0: "#355E4E", 1: "#DCE2DC", 2: "#FFFFFF"},
           os.path.join(OUT_FLORA, "FLORA_MechC_Pod3_01.glb"), mode="flora", hemi_z=0.14)

    # 27. FLORA_MechC_Pod5_01（五角星囊花粉小果）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_cone(bm, tl, 6, 0.05, 0.04, 0.18, (0.0, 0.0, 0.09), tag=0)
    add_ico(bm, tl, 1, 0.20, (0.0, 0.0, 0.32), (1.0, 1.0, 0.95), tag=1)
    for k in range(5):
        ang = k * (math.tau / 5.0)
        add_cone(bm, tl, 4, 0.11, 0.02, 0.24, (math.cos(ang) * 0.18, math.sin(ang) * 0.18, 0.32), (0.0, math.pi * 0.42, ang), tag=2)
    finish("FLORA_MechC_Pod5_01", bm, tl, {0: "#355E4E", 1: "#E4E8E4", 2: "#FFFFFF"},
           os.path.join(OUT_FLORA, "FLORA_MechC_Pod5_01.glb"), mode="flora", hemi_z=0.14)


if __name__ == "__main__":
    build_act1_forest()
    build_act3_metro()
    build_act4_archive()
    build_mech_a1_and_c()
    print("[V3 Export] Done: 27 Phase 2 GLB assets generated.")
