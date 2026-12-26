"""
gen_act2_models.py — 使用 Blender 5.3.1 批量生成 V3 Phase 1 全部 13 件风格化低模 .glb

用法：
  blender --background --python tools/art3d/gen_act2_models.py

产出清单（全部严守零动物生态、静态障碍禁大朵粉花、轻薄本低面预算）：
  Art3D/Act2_Overpass/ (8 件硬边无机障碍，带 UV2 平滑描边法线)：
    1. PROP_Act2_Barrier_1x1.glb      梯形水泥防撞隔离墩
    2. PROP_Act2_Barrier_2x1.glb      双联防撞隔离墩
    3. PROP_Act2_Guardrail_2x1.glb    弯曲锈蚀波形钢护栏
    4. PROP_Act2_RuinWall_2x1.glb     碎裂砖混断墙 + 裸露锈钢筋
    5. PROP_Act2_Ruin_2x2.glb         2x2 倾塌桥面残骸混凝土块 + 钢筋束
    6. PROP_Act2_Lamp_1x1.glb         高耸微歪城市路灯柱（触发 Dither 遮挡透视）
    7. PROP_Act2_Pillar_1x1.glb       风化混凝土柱墩
    8. PROP_Act2_EBox_1x1.glb         倾斜旧配电箱 / 路牌墩
  Art3D/Flora/ (5 件活体植物，半球自定义顶点法线)：
    9.  FLORA_Pink_Range_01.glb       疯长粉花 row 0（贴地微芽）
    10. FLORA_Pink_Bud_01.glb         疯长粉花 row 1（深绿藤须 + 闭合粉苞）
    11. FLORA_Pink_Bloom_01.glb       疯长粉花 row 2（珊瑚粉 5 瓣花簇 + 电光品红花蕊 + 深墨绿叶）
    12. FLORA_MechB_Intact_01.glb     机关 B 绒冠惊羞花完整态（锯齿叶 + 淡鹅黄护瓣 + 暖乳白蓬松绒冠）
    13. FLORA_MechB_Wilted_01.glb     机关 B 失效态（低对比灰绿扁平空花萼）
"""

import math
import os
import sys
import bmesh
from mathutils import Euler, Matrix, Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, "..", ".."))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)

import blender_export_v3 as v3

OUT_ACT2 = os.path.join(REPO_ROOT, "Art3D", "Act2_Overpass")
OUT_FLORA = os.path.join(REPO_ROOT, "Art3D", "Flora")


def add_tagged_box(bm, tag_layer, size, center, rot_euler=(0.0, 0.0, 0.0), tag=0):
    mat = Matrix.Translation(center) @ Euler(rot_euler, "XYZ").to_matrix().to_4x4()
    mat = mat @ Matrix.Diagonal((size[0], size[1], size[2], 1.0))
    res = bmesh.ops.create_cube(bm, size=1.0, matrix=mat)
    verts = set(res["verts"])
    for f in bm.faces:
        if all(v in verts for v in f.verts):
            f[tag_layer] = tag
    return res["verts"]


def add_tagged_cone(bm, tag_layer, segs, r1, r2, depth, center, rot_euler=(0.0, 0.0, 0.0), tag=0):
    mat = Matrix.Translation(center) @ Euler(rot_euler, "XYZ").to_matrix().to_4x4()
    res = bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=segs,
        radius1=r1,
        radius2=r2,
        depth=depth,
        matrix=mat,
    )
    verts = set(res["verts"])
    for f in bm.faces:
        if all(v in verts for v in f.verts):
            f[tag_layer] = tag
    return res["verts"]


def add_tagged_ico(bm, tag_layer, subdiv, radius, center, scale=(1.0, 1.0, 1.0), tag=0):
    mat = Matrix.Translation(center) @ Matrix.Diagonal((scale[0], scale[1], scale[2], 1.0))
    res = bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=radius, matrix=mat)
    verts = set(res["verts"])
    for f in bm.faces:
        if all(v in verts for v in f.verts):
            f[tag_layer] = tag
    return res["verts"]


def add_jersey_barrier(bm, tag_layer, length, center=(0.0, 0.0, 0.0), yaw=0.0, tag_body=0, tag_stripe=1):
    """梯形截面防撞水泥隔离墩（带下斜脚与上收脊）。"""
    hl = length * 0.5
    profile = [
        (-0.28, 0.00),
        (0.28, 0.00),
        (0.25, 0.14),
        (0.14, 0.30),
        (0.09, 0.62),
        (-0.09, 0.62),
        (-0.14, 0.30),
        (-0.25, 0.14),
    ]
    rot = Matrix.Rotation(yaw, 4, "Z")
    trans = Matrix.Translation(center)
    xf = trans @ rot
    v_left = [bm.verts.new(xf @ Vector((-hl, py, pz))) for (py, pz) in profile]
    v_right = [bm.verts.new(xf @ Vector((hl, py, pz))) for (py, pz) in profile]
    n = len(profile)
    for i in range(n):
        j = (i + 1) % n
        f = bm.faces.new((v_left[i], v_right[i], v_right[j], v_left[j]))
        f[tag_layer] = tag_stripe if i == 4 else tag_body
    f1 = bm.faces.new(list(reversed(v_left)))
    f2 = bm.faces.new(v_right)
    f1[tag_layer] = tag_body
    f2[tag_layer] = tag_body


def finish_and_export(name, bm, tag_layer, palette, out_path, mode="hard", hemi_center_z=0.05):
    # 在 to_mesh 前把每个面的 tag 记录在 bmesh 自定义整数层上，三角化会保留面层
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    face_tags = [f[tag_layer] for f in bm.faces]

    import bpy
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)

    max_z = max((v.co.z for v in mesh.vertices), default=1.0)
    min_z = min((v.co.z for v in mesh.vertices), default=0.0)
    dz = max(max_z - min_z, 0.01)

    def color_fn(poly, m):
        t = face_tags[poly.index] if poly.index < len(face_tags) else 0
        hex_c = palette.get(t, "#7E8482")
        h_ratio = (poly.center.z - min_z) / dz
        shade = 0.88 + 0.16 * h_ratio
        return v3.hex_to_linear_rgba(hex_c, shade)

    v3.assign_face_colors(obj, color_fn)
    v3.export_glb(obj, out_path, mode=mode, hemi_center_z=hemi_center_z)


def build_act2_props():
    # 1. Barrier 1x1
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_jersey_barrier(bm, tl, 0.82, center=(0.0, 0.0, 0.0), yaw=0.05, tag_body=0, tag_stripe=1)
    finish_and_export(
        "PROP_Act2_Barrier_1x1", bm, tl,
        {0: "#7A8284", 1: "#A89E82"},
        os.path.join(OUT_ACT2, "PROP_Act2_Barrier_1x1.glb"),
    )

    # 2. Barrier 2x1（双联略微错缝）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_jersey_barrier(bm, tl, 0.88, center=(-0.47, 0.02, 0.0), yaw=0.04, tag_body=0, tag_stripe=1)
    add_jersey_barrier(bm, tl, 0.88, center=(0.47, -0.03, 0.0), yaw=-0.06, tag_body=0, tag_stripe=1)
    finish_and_export(
        "PROP_Act2_Barrier_2x1", bm, tl,
        {0: "#788082", 1: "#B0A07C"},
        os.path.join(OUT_ACT2, "PROP_Act2_Barrier_2x1.glb"),
    )

    # 3. Guardrail 2x1（弯曲锈蚀钢护栏 + 双立柱）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_box(bm, tl, (0.12, 0.12, 0.68), (-0.64, 0.0, 0.34), (0.05, 0.06, 0.0), tag=1)
    add_tagged_box(bm, tl, (0.12, 0.12, 0.65), (0.64, 0.04, 0.32), (-0.06, -0.04, 0.0), tag=1)
    add_tagged_box(bm, tl, (0.95, 0.08, 0.22), (-0.42, 0.05, 0.50), (0.0, 0.04, 0.09), tag=0)
    add_tagged_box(bm, tl, (0.95, 0.08, 0.22), (0.44, 0.07, 0.47), (0.0, -0.07, -0.11), tag=0)
    add_tagged_box(bm, tl, (0.28, 0.22, 0.14), (-0.64, 0.0, 0.07), tag=2)
    add_tagged_box(bm, tl, (0.28, 0.22, 0.14), (0.64, 0.04, 0.07), tag=2)
    finish_and_export(
        "PROP_Act2_Guardrail_2x1", bm, tl,
        {0: "#8A8E8C", 1: "#7B5B4A", 2: "#636B6D"},
        os.path.join(OUT_ACT2, "PROP_Act2_Guardrail_2x1.glb"),
    )

    # 4. RuinWall 2x1（碎裂砖混断墙 + 裸露锈钢筋）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_box(bm, tl, (1.76, 0.48, 0.48), (0.0, 0.0, 0.24), tag=0)
    add_tagged_box(bm, tl, (1.10, 0.42, 0.56), (-0.28, 0.01, 0.72), (0.0, 0.03, 0.02), tag=0)
    add_tagged_box(bm, tl, (0.52, 0.36, 0.30), (0.50, -0.02, 0.58), (0.04, -0.08, 0.05), tag=0)
    # 局部外露弯曲锈钢筋
    for rx, rz, ry in [(-0.45, 1.12, 0.12), (-0.12, 1.15, -0.18), (0.35, 0.84, 0.28), (0.62, 0.80, -0.22)]:
        add_tagged_cone(bm, tl, 6, 0.022, 0.018, 0.34, (rx, 0.0, rz), (0.12, ry, 0.0), tag=1)
    # 脚边少量碎石块（不画大朵粉花）
    add_tagged_box(bm, tl, (0.26, 0.22, 0.14), (0.68, 0.24, 0.07), (0.1, 0.2, 0.4), tag=2)
    add_tagged_box(bm, tl, (0.20, 0.18, 0.12), (-0.70, -0.22, 0.06), (-0.1, 0.1, -0.3), tag=2)
    finish_and_export(
        "PROP_Act2_RuinWall_2x1", bm, tl,
        {0: "#6C7376", 1: "#7A523E", 2: "#586062"},
        os.path.join(OUT_ACT2, "PROP_Act2_RuinWall_2x1.glb"),
    )

    # 5. Ruin 2x2（倾塌桥面大块混凝土残骸 + 钢筋束）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_box(bm, tl, (1.72, 1.62, 0.34), (0.0, 0.0, 0.17), (0.0, 0.0, 0.04), tag=2)
    add_tagged_box(bm, tl, (1.35, 0.92, 0.58), (-0.16, 0.22, 0.58), (0.14, -0.16, 0.12), tag=0)
    add_tagged_box(bm, tl, (0.96, 0.84, 0.72), (0.32, -0.24, 0.62), (-0.12, 0.18, -0.22), tag=0)
    add_tagged_box(bm, tl, (0.64, 0.58, 0.44), (-0.38, -0.36, 0.44), (0.08, 0.12, 0.35), tag=0)
    for rx, ry, rz, ax, ay in [
        (-0.55, 0.45, 0.98, 0.25, -0.35),
        (-0.35, 0.35, 1.04, 0.18, -0.15),
        (0.45, -0.35, 1.08, -0.22, 0.32),
        (0.62, -0.15, 0.95, -0.15, 0.40),
    ]:
        add_tagged_cone(bm, tl, 6, 0.026, 0.020, 0.46, (rx, ry, rz), (ax, ay, 0.0), tag=1)
    finish_and_export(
        "PROP_Act2_Ruin_2x2", bm, tl,
        {0: "#687074", 1: "#7E533E", 2: "#555D60"},
        os.path.join(OUT_ACT2, "PROP_Act2_Ruin_2x2.glb"),
    )

    # 6. Lamp 1x1（高耸微歪城市路灯柱，高 2.15 格，测试北侧 Dither 遮挡透视）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_cone(bm, tl, 8, 0.30, 0.24, 0.30, (0.0, 0.0, 0.15), tag=2)
    add_tagged_cone(bm, tl, 8, 0.08, 0.055, 1.85, (0.02, 0.0, 1.15), (0.04, 0.07, 0.0), tag=0)
    # 悬臂与灯罩
    add_tagged_box(bm, tl, (0.52, 0.07, 0.07), (0.24, 0.02, 2.02), (0.0, -0.18, 0.0), tag=0)
    add_tagged_box(bm, tl, (0.30, 0.16, 0.10), (0.46, 0.02, 2.06), (0.0, -0.08, 0.0), tag=1)
    finish_and_export(
        "PROP_Act2_Lamp_1x1", bm, tl,
        {0: "#5A6468", 1: "#8A8F8A", 2: "#6F7678"},
        os.path.join(OUT_ACT2, "PROP_Act2_Lamp_1x1.glb"),
    )

    # 7. Pillar 1x1（风化混凝土柱墩）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_box(bm, tl, (0.76, 0.76, 0.24), (0.0, 0.0, 0.12), (0.0, 0.0, 0.04), tag=2)
    add_tagged_box(bm, tl, (0.58, 0.58, 0.72), (0.0, 0.0, 0.58), (0.02, -0.02, 0.04), tag=0)
    add_tagged_cone(bm, tl, 6, 0.022, 0.018, 0.28, (-0.14, 0.12, 1.04), (0.15, -0.2, 0.0), tag=1)
    add_tagged_cone(bm, tl, 6, 0.022, 0.018, 0.24, (0.12, -0.10, 1.02), (-0.12, 0.18, 0.0), tag=1)
    finish_and_export(
        "PROP_Act2_Pillar_1x1", bm, tl,
        {0: "#6C7477", 1: "#7E5640", 2: "#575F62"},
        os.path.join(OUT_ACT2, "PROP_Act2_Pillar_1x1.glb"),
    )

    # 8. EBox 1x1（路边旧配电箱）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_box(bm, tl, (0.70, 0.56, 0.18), (0.0, 0.0, 0.09), tag=2)
    add_tagged_box(bm, tl, (0.58, 0.42, 0.76), (0.0, 0.0, 0.54), (0.03, -0.05, 0.06), tag=0)
    add_tagged_box(bm, tl, (0.64, 0.48, 0.09), (0.0, 0.0, 0.95), (0.03, -0.05, 0.06), tag=1)
    finish_and_export(
        "PROP_Act2_EBox_1x1", bm, tl,
        {0: "#667472", 1: "#85654D", 2: "#5B6366"},
        os.path.join(OUT_ACT2, "PROP_Act2_EBox_1x1.glb"),
    )


def build_flora_models():
    # 9. FLORA_Pink_Range_01 (row 0: 贴地极克制裂纹与微芽)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_cone(bm, tl, 8, 0.24, 0.18, 0.03, (0.0, 0.0, 0.015), tag=0)
    for ang in (0.3, 2.2, 4.4):
        cx, cy = math.cos(ang) * 0.14, math.sin(ang) * 0.14
        add_tagged_ico(bm, tl, 1, 0.055, (cx, cy, 0.04), (1.0, 1.0, 0.75), tag=1)
    finish_and_export(
        "FLORA_Pink_Range_01", bm, tl,
        {0: "#4A6B54", 1: "#B67378"},
        os.path.join(OUT_FLORA, "FLORA_Pink_Range_01.glb"),
        mode="flora", hemi_center_z=0.0,
    )

    # 10. FLORA_Pink_Bud_01 (row 1: 深墨绿藤须 + 闭合珊瑚粉苞)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.2
        cx, cy = math.cos(ang) * 0.20, math.sin(ang) * 0.20
        add_tagged_box(bm, tl, (0.28, 0.10, 0.05), (cx, cy, 0.05), (0.0, -0.25, ang), tag=0)
    add_tagged_ico(bm, tl, 1, 0.17, (0.0, 0.0, 0.18), (0.92, 0.92, 1.20), tag=1)
    add_tagged_ico(bm, tl, 1, 0.11, (0.14, -0.10, 0.12), (0.95, 0.95, 1.10), tag=1)
    add_tagged_ico(bm, tl, 1, 0.09, (-0.15, 0.11, 0.10), (0.95, 0.95, 1.10), tag=1)
    finish_and_export(
        "FLORA_Pink_Bud_01", bm, tl,
        {0: "#4A6B54", 1: "#E48386"},
        os.path.join(OUT_FLORA, "FLORA_Pink_Bud_01.glb"),
        mode="flora", hemi_center_z=0.04,
    )

    # 11. FLORA_Pink_Bloom_01 (row 2: 饱满 5 瓣珊瑚粉花簇 + 电光品红花蕊 + 深墨绿叶)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    # 底层深墨绿舒展尖叶
    for k in range(6):
        ang = k * (math.tau / 6.0) + 0.35
        cx, cy = math.cos(ang) * 0.34, math.sin(ang) * 0.34
        add_tagged_box(bm, tl, (0.34, 0.16, 0.08), (cx, cy, 0.09), (0.0, -0.22, ang), tag=0)
    # 主珊瑚粉 5 瓣花冠
    for k in range(5):
        ang = k * (math.tau / 5.0)
        cx, cy = math.cos(ang) * 0.24, math.sin(ang) * 0.24
        add_tagged_ico(bm, tl, 1, 0.21, (cx, cy, 0.24), (1.10, 0.92, 0.78), tag=1)
    # 侧伴小花苞饱满填格
    for (bx, by, br) in [(-0.26, -0.22, 0.15), (0.28, 0.20, 0.14), (0.24, -0.25, 0.13)]:
        add_tagged_ico(bm, tl, 1, br, (bx, by, 0.20), (1.05, 1.05, 0.85), tag=1)
    # 中心电光品红花蕊
    add_tagged_ico(bm, tl, 1, 0.12, (0.0, 0.0, 0.34), (1.0, 1.0, 0.9), tag=2)
    for k in range(3):
        ang = k * (math.tau / 3.0) + 0.4
        add_tagged_cone(bm, tl, 5, 0.032, 0.018, 0.18, (math.cos(ang) * 0.07, math.sin(ang) * 0.07, 0.42), (0.18, 0.18, ang), tag=2)
    finish_and_export(
        "FLORA_Pink_Bloom_01", bm, tl,
        {0: "#4A6B54", 1: "#F0928E", 2: "#D93BD2"},
        os.path.join(OUT_FLORA, "FLORA_Pink_Bloom_01.glb"),
        mode="flora", hemi_center_z=0.06,
    )

    # 12. FLORA_MechB_Intact_01 (机关 B · 绒冠惊羞花完整态，对齐 SHEET_06)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    # 基部嫩灰绿锯齿叶座
    for k in range(6):
        ang = k * (math.tau / 6.0)
        cx, cy = math.cos(ang) * 0.30, math.sin(ang) * 0.30
        add_tagged_box(bm, tl, (0.34, 0.14, 0.06), (cx, cy, 0.06), (0.0, -0.18, ang), tag=0)
    # 中层微向上兜起的淡鹅黄护瓣 (#F7E8B5)
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.3
        cx, cy = math.cos(ang) * 0.22, math.sin(ang) * 0.22
        add_tagged_ico(bm, tl, 1, 0.16, (cx, cy, 0.19), (1.05, 0.72, 0.92), tag=1)
    # 顶冠饱满暖乳白蓬松蒲公英绒冠 (#F5E6D0)
    add_tagged_ico(bm, tl, 2, 0.29, (0.0, 0.0, 0.36), (1.05, 1.05, 0.88), tag=2)
    for k in range(4):
        ang = k * (math.tau / 4.0) + 0.5
        add_tagged_ico(bm, tl, 1, 0.15, (math.cos(ang) * 0.16, math.sin(ang) * 0.16, 0.34), (1.0, 1.0, 0.85), tag=2)
    finish_and_export(
        "FLORA_MechB_Intact_01", bm, tl,
        {0: "#7DA37E", 1: "#F7E8B5", 2: "#F5E6D0"},
        os.path.join(OUT_FLORA, "FLORA_MechB_Intact_01.glb"),
        mode="flora", hemi_center_z=0.10,
    )

    # 13. FLORA_MechB_Wilted_01 (机关 B 失效态：低对比灰绿扁平空花萼贴地)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_cone(bm, tl, 8, 0.22, 0.16, 0.035, (0.0, 0.0, 0.018), tag=0)
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.15
        cx, cy = math.cos(ang) * 0.22, math.sin(ang) * 0.22
        add_tagged_box(bm, tl, (0.24, 0.09, 0.03), (cx, cy, 0.025), (0.0, 0.04, ang), tag=1)
    finish_and_export(
        "FLORA_MechB_Wilted_01", bm, tl,
        {0: "#637268", 1: "#748377"},
        os.path.join(OUT_FLORA, "FLORA_MechB_Wilted_01.glb"),
        mode="flora", hemi_center_z=0.0,
    )


if __name__ == "__main__":
    build_act2_props()
    build_flora_models()
    print("[V3 Export] Done: 13 GLB assets generated.")
