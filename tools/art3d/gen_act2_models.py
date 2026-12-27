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
    # 1. Barrier 1x1（梯形防撞隔离墩 + 警示条带 + 脚部碎石苔藓）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_jersey_barrier(bm, tl, 0.84, center=(0.0, 0.0, 0.0), yaw=0.05, tag_body=0, tag_stripe=1)
    # 顶部警示漆分段块 + 接地混凝土碎屑与微苔
    add_tagged_box(bm, tl, (0.22, 0.21, 0.14), (-0.22, 0.0, 0.54), (0.0, 0.0, 0.05), tag=1)
    add_tagged_box(bm, tl, (0.22, 0.21, 0.14), (0.22, 0.0, 0.54), (0.0, 0.0, 0.05), tag=1)
    add_tagged_box(bm, tl, (0.16, 0.14, 0.08), (-0.36, 0.26, 0.04), (0.1, -0.1, 0.4), tag=2)
    add_tagged_ico(bm, tl, 1, 0.10, (0.34, -0.25, 0.05), (1.3, 0.9, 0.55), tag=3)
    finish_and_export(
        "PROP_Act2_Barrier_1x1", bm, tl,
        {0: "#7A8284", 1: "#B6A172", 2: "#5C6466", 3: "#4A664E"},
        os.path.join(OUT_ACT2, "PROP_Act2_Barrier_1x1.glb"),
    )

    # 2. Barrier 2x1（双联微错缝隔离墩 + 金属连接扣 + 警示条）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_jersey_barrier(bm, tl, 0.88, center=(-0.47, 0.02, 0.0), yaw=0.04, tag_body=0, tag_stripe=1)
    add_jersey_barrier(bm, tl, 0.88, center=(0.47, -0.03, 0.0), yaw=-0.06, tag_body=0, tag_stripe=1)
    for cx in (-0.68, -0.26, 0.26, 0.68):
        add_tagged_box(bm, tl, (0.20, 0.21, 0.13), (cx, 0.0, 0.54), (0.0, 0.0, 0.02), tag=1)
    add_tagged_box(bm, tl, (0.16, 0.14, 0.09), (0.0, 0.0, 0.42), (0.0, 0.0, 0.0), tag=2)
    add_tagged_box(bm, tl, (0.18, 0.15, 0.09), (0.78, 0.26, 0.045), (0.08, 0.12, 0.5), tag=3)
    add_tagged_ico(bm, tl, 1, 0.11, (-0.72, -0.24, 0.05), (1.2, 1.0, 0.5), tag=4)
    finish_and_export(
        "PROP_Act2_Barrier_2x1", bm, tl,
        {0: "#788082", 1: "#B6A072", 2: "#6B5242", 3: "#5C6366", 4: "#48644D"},
        os.path.join(OUT_ACT2, "PROP_Act2_Barrier_2x1.glb"),
    )

    # 3. Guardrail 2x1（双波纹高架波形护栏 + 螺栓立柱 + 混凝土底座 + 锈蚀弯折）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    for px, py, rz in [(-0.68, 0.0, 0.06), (0.0, 0.03, -0.02), (0.68, 0.04, -0.05)]:
        add_tagged_box(bm, tl, (0.26, 0.22, 0.12), (px, py, 0.06), tag=2)
        add_tagged_box(bm, tl, (0.10, 0.10, 0.68), (px, py, 0.36), (0.04, rz, 0.0), tag=1)
        add_tagged_box(bm, tl, (0.14, 0.16, 0.16), (px, py + 0.04, 0.50), (0.0, rz, 0.0), tag=1)
    # 双肋 W 型波形护栏板（上肋+下肋）
    for z_off in (0.44, 0.58):
        add_tagged_box(bm, tl, (0.96, 0.07, 0.11), (-0.43, 0.08, z_off), (0.0, 0.04, 0.07), tag=0)
        add_tagged_box(bm, tl, (0.96, 0.07, 0.11), (0.44, 0.09, z_off - 0.03), (0.0, -0.08, -0.09), tag=0)
    # 末端反光警示牌小片
    add_tagged_box(bm, tl, (0.08, 0.11, 0.16), (-0.86, 0.10, 0.62), (0.0, 0.06, 0.08), tag=3)
    finish_and_export(
        "PROP_Act2_Guardrail_2x1", bm, tl,
        {0: "#8E9390", 1: "#7B5946", 2: "#60686A", 3: "#BCA468"},
        os.path.join(OUT_ACT2, "PROP_Act2_Guardrail_2x1.glb"),
    )

    # 4. RuinWall 2x1（分层碎裂砖混断墙 + 内部骨料阶梯 + 6 根弯曲锈钢筋 + 碎石与匍匐绿蔓）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_box(bm, tl, (1.78, 0.50, 0.44), (0.0, 0.0, 0.22), tag=0)
    add_tagged_box(bm, tl, (1.16, 0.42, 0.54), (-0.28, 0.01, 0.68), (0.0, 0.03, 0.02), tag=0)
    add_tagged_box(bm, tl, (0.56, 0.36, 0.30), (0.50, -0.02, 0.54), (0.04, -0.08, 0.05), tag=0)
    add_tagged_box(bm, tl, (0.48, 0.30, 0.22), (-0.54, 0.02, 1.02), (-0.05, 0.08, 0.03), tag=2)
    # 外露弯曲锈钢筋
    for rx, rz, ry in [(-0.52, 1.24, 0.18), (-0.26, 1.12, -0.14), (0.02, 1.08, 0.24),
                       (0.32, 0.80, 0.30), (0.54, 0.78, -0.22), (0.72, 0.72, 0.16)]:
        add_tagged_cone(bm, tl, 5, 0.022, 0.016, 0.34, (rx, 0.0, rz), (0.14, ry, 0.0), tag=1)
    # 脚边碎石堆 + 低饱和匍匐绿叶（严禁大朵粉花）
    for (sx, sy, sz, ss) in [(0.68, 0.26, 0.08, (0.26, 0.22, 0.16)), (-0.70, -0.24, 0.06, (0.22, 0.18, 0.12)),
                              (0.24, 0.28, 0.05, (0.18, 0.14, 0.10))]:
        add_tagged_box(bm, tl, ss, (sx, sy, sz), (0.12, 0.18, 0.45), tag=2)
    add_tagged_ico(bm, tl, 1, 0.15, (-0.18, 0.24, 0.12), (1.3, 0.9, 0.55), tag=3)
    finish_and_export(
        "PROP_Act2_RuinWall_2x1", bm, tl,
        {0: "#6C7376", 1: "#7D513C", 2: "#575F62", 3: "#48654C"},
        os.path.join(OUT_ACT2, "PROP_Act2_RuinWall_2x1.glb"),
    )

    # 5. Ruin 2x2（倾塌桥面大块混凝土残骸 + 折断箱梁 + 钢筋束 + 苔藓簇）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_box(bm, tl, (1.76, 1.66, 0.30), (0.0, 0.0, 0.15), (0.0, 0.0, 0.04), tag=2)
    # 倾斜断裂桥面板主块
    add_tagged_box(bm, tl, (1.42, 0.96, 0.48), (-0.14, 0.20, 0.56), (0.18, -0.22, 0.10), tag=0)
    add_tagged_box(bm, tl, (1.02, 0.86, 0.68), (0.32, -0.24, 0.58), (-0.12, 0.18, -0.22), tag=0)
    add_tagged_box(bm, tl, (0.68, 0.56, 0.42), (-0.42, -0.36, 0.42), (0.08, 0.12, 0.35), tag=0)
    # 折断护栏残片
    add_tagged_box(bm, tl, (0.94, 0.12, 0.22), (-0.18, 0.58, 0.84), (0.18, -0.22, 0.10), tag=4)
    for rx, ry, rz, ax, ay in [
        (-0.58, 0.46, 0.96, 0.28, -0.35), (-0.34, 0.36, 1.02, 0.18, -0.15),
        (-0.10, 0.42, 0.92, 0.22, 0.12), (0.45, -0.35, 1.06, -0.22, 0.32),
        (0.64, -0.15, 0.95, -0.15, 0.42), (0.22, -0.52, 0.88, -0.30, -0.15),
    ]:
        add_tagged_cone(bm, tl, 5, 0.024, 0.018, 0.48, (rx, ry, rz), (ax, ay, 0.0), tag=1)
    # 缝隙暗绿苔簇（零大型粉花）
    add_tagged_ico(bm, tl, 1, 0.20, (-0.54, -0.10, 0.36), (1.3, 1.0, 0.55), tag=3)
    add_tagged_ico(bm, tl, 1, 0.16, (0.46, 0.38, 0.32), (1.1, 1.1, 0.55), tag=3)
    finish_and_export(
        "PROP_Act2_Ruin_2x2", bm, tl,
        {0: "#687074", 1: "#7E533E", 2: "#545C60", 3: "#46634B", 4: "#8D928E"},
        os.path.join(OUT_ACT2, "PROP_Act2_Ruin_2x2.glb"),
    )

    # 6. Lamp 1x1（高耸微歪城市路灯柱 + 八角基座 + 折臂灯罩 + 垂落断线 + 攀藤）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_cone(bm, tl, 8, 0.32, 0.25, 0.26, (0.0, 0.0, 0.13), tag=2)
    add_tagged_cone(bm, tl, 8, 0.20, 0.14, 0.18, (0.0, 0.0, 0.32), tag=2)
    add_tagged_cone(bm, tl, 8, 0.082, 0.052, 1.82, (0.03, 0.0, 1.20), (0.04, 0.07, 0.0), tag=0)
    # 弧形双段悬臂 + 肋条灯罩 + 微裂灯玻璃
    add_tagged_box(bm, tl, (0.34, 0.065, 0.065), (0.18, 0.01, 2.02), (0.0, -0.34, 0.0), tag=0)
    add_tagged_box(bm, tl, (0.30, 0.065, 0.065), (0.42, 0.02, 2.10), (0.0, -0.06, 0.0), tag=0)
    add_tagged_box(bm, tl, (0.34, 0.18, 0.09), (0.54, 0.02, 2.12), (0.0, -0.06, 0.0), tag=1)
    add_tagged_box(bm, tl, (0.26, 0.13, 0.05), (0.54, 0.02, 2.05), (0.0, -0.06, 0.0), tag=3)
    # 柱身缠绕爬藤暗绿叶簇
    add_tagged_ico(bm, tl, 1, 0.13, (-0.04, 0.06, 0.58), (1.0, 1.0, 1.3), tag=4)
    add_tagged_ico(bm, tl, 1, 0.11, (0.06, -0.05, 0.96), (0.9, 1.1, 1.2), tag=4)
    finish_and_export(
        "PROP_Act2_Lamp_1x1", bm, tl,
        {0: "#586368", 1: "#7B827E", 2: "#6F7678", 3: "#B4BEC0", 4: "#446249"},
        os.path.join(OUT_ACT2, "PROP_Act2_Lamp_1x1.glb"),
    )

    # 7. Pillar 1x1（台阶基座 + 倒角风化混凝土柱墩 + 碎裂柱头 + 3 根外露钢筋）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_box(bm, tl, (0.80, 0.80, 0.20), (0.0, 0.0, 0.10), (0.0, 0.0, 0.04), tag=2)
    add_tagged_box(bm, tl, (0.64, 0.64, 0.14), (0.0, 0.0, 0.26), (0.0, 0.0, 0.04), tag=2)
    add_tagged_box(bm, tl, (0.54, 0.54, 0.68), (0.0, 0.0, 0.64), (0.02, -0.02, 0.04), tag=0)
    add_tagged_box(bm, tl, (0.44, 0.34, 0.14), (-0.06, 0.08, 1.02), (0.08, -0.10, 0.06), tag=0)
    for rx, ry, rz, ax, ay in [(-0.14, 0.12, 1.16, 0.15, -0.20), (0.14, -0.10, 1.12, -0.12, 0.18), (0.02, 0.16, 1.14, 0.22, 0.08)]:
        add_tagged_cone(bm, tl, 5, 0.020, 0.016, 0.30, (rx, ry, rz), (ax, ay, 0.0), tag=1)
    finish_and_export(
        "PROP_Act2_Pillar_1x1", bm, tl,
        {0: "#6C7477", 1: "#7E553F", 2: "#575F62"},
        os.path.join(OUT_ACT2, "PROP_Act2_Pillar_1x1.glb"),
    )

    # 8. EBox 1x1（百叶旧配电箱 + 半开柜门 + 内部仪表模块 + 斜防雨顶盖）
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_box(bm, tl, (0.74, 0.60, 0.16), (0.0, 0.0, 0.08), tag=2)
    add_tagged_box(bm, tl, (0.58, 0.42, 0.78), (0.0, 0.0, 0.54), (0.03, -0.04, 0.06), tag=0)
    # 微开的前柜门（右铰链向外张开）+ 警示小铭牌
    add_tagged_box(bm, tl, (0.48, 0.05, 0.66), (0.10, 0.28, 0.54), (0.03, -0.04, -0.32), tag=3)
    add_tagged_box(bm, tl, (0.16, 0.04, 0.14), (0.12, 0.31, 0.68), (0.03, -0.04, -0.32), tag=4)
    # 侧面百叶散热条 + 斜顶盖
    for lz in (0.36, 0.48, 0.60):
        add_tagged_box(bm, tl, (0.06, 0.28, 0.05), (-0.30, 0.0, lz), (0.03, -0.04, 0.06), tag=2)
    add_tagged_box(bm, tl, (0.66, 0.50, 0.10), (0.0, 0.0, 0.97), (0.06, -0.05, 0.06), tag=1)
    finish_and_export(
        "PROP_Act2_EBox_1x1", bm, tl,
        {0: "#637270", 1: "#856248", 2: "#555E62", 3: "#738280", 4: "#C2A662"},
        os.path.join(OUT_ACT2, "PROP_Act2_EBox_1x1.glb"),
    )


def build_flora_models():
    # 9. FLORA_Pink_Range_01 (row 0: 贴地深绿藤须环 + 4 枚含蓄微芽)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_cone(bm, tl, 10, 0.26, 0.18, 0.028, (0.0, 0.0, 0.014), tag=0)
    for k in range(4):
        ang = k * (math.tau / 4.0) + 0.35
        cx, cy = math.cos(ang) * 0.18, math.sin(ang) * 0.18
        add_tagged_box(bm, tl, (0.18, 0.055, 0.024), (cx * 0.72, cy * 0.72, 0.018), (0.0, -0.10, ang), tag=0)
        add_tagged_ico(bm, tl, 1, 0.056, (cx, cy, 0.044), (1.0, 1.0, 0.85), tag=1)
    finish_and_export(
        "FLORA_Pink_Range_01", bm, tl,
        {0: "#476952", 1: "#BC747A"},
        os.path.join(OUT_FLORA, "FLORA_Pink_Range_01.glb"),
        mode="flora", hemi_center_z=0.0,
    )

    # 10. FLORA_Pink_Bud_01 (row 1: 6 片舒展暗墨绿托叶 + 饱满珊瑚粉紧闭花苞 + 2 伴生侧苞)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    for k in range(6):
        ang = k * (math.tau / 6.0) + 0.2
        cx, cy = math.cos(ang) * 0.23, math.sin(ang) * 0.23
        add_tagged_box(bm, tl, (0.30, 0.11, 0.045), (cx, cy, 0.055), (0.0, -0.28, ang), tag=0)
    add_tagged_ico(bm, tl, 1, 0.18, (0.0, 0.0, 0.20), (0.94, 0.94, 1.24), tag=1)
    # 外包半开小花瓣层
    for k in range(3):
        ang = k * (math.tau / 3.0) + 0.5
        add_tagged_ico(bm, tl, 1, 0.11, (math.cos(ang) * 0.12, math.sin(ang) * 0.12, 0.18), (0.95, 0.85, 1.15), tag=2)
    add_tagged_ico(bm, tl, 1, 0.11, (0.16, -0.12, 0.12), (0.95, 0.95, 1.10), tag=1)
    add_tagged_ico(bm, tl, 1, 0.095, (-0.17, 0.12, 0.11), (0.95, 0.95, 1.10), tag=1)
    finish_and_export(
        "FLORA_Pink_Bud_01", bm, tl,
        {0: "#466852", 1: "#E68488", 2: "#F29C98"},
        os.path.join(OUT_FLORA, "FLORA_Pink_Bud_01.glb"),
        mode="flora", hemi_center_z=0.04,
    )

    # 11. FLORA_Pink_Bloom_01 (row 2: 7 片深墨绿托叶 + 双层 5 瓣珊瑚粉主花 + 3 伴生小花 + 电光品红花蕊冠)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    for k in range(7):
        ang = k * (math.tau / 7.0) + 0.35
        cx, cy = math.cos(ang) * 0.35, math.sin(ang) * 0.35
        add_tagged_box(bm, tl, (0.36, 0.16, 0.075), (cx, cy, 0.085), (0.0, -0.22, ang), tag=0)
    # 外层 5 瓣舒展珊瑚粉大花瓣
    for k in range(5):
        ang = k * (math.tau / 5.0)
        cx, cy = math.cos(ang) * 0.25, math.sin(ang) * 0.25
        add_tagged_ico(bm, tl, 1, 0.21, (cx, cy, 0.23), (1.14, 0.94, 0.74), tag=1)
    # 内层 5 瓣错位上翘淡珊瑚嫩瓣（增加绘本层叠立体感）
    for k in range(5):
        ang = k * (math.tau / 5.0) + math.pi / 5.0
        cx, cy = math.cos(ang) * 0.15, math.sin(ang) * 0.15
        add_tagged_ico(bm, tl, 1, 0.14, (cx, cy, 0.30), (1.05, 0.88, 0.82), tag=3)
    # 侧伴饱满小花苞填格
    for (bx, by, br) in [(-0.28, -0.22, 0.15), (0.29, 0.20, 0.14), (0.24, -0.26, 0.13)]:
        add_tagged_ico(bm, tl, 1, br, (bx, by, 0.19), (1.05, 1.05, 0.84), tag=1)
    # 中心电光品红花蕊 + 5 根翘起花丝
    add_tagged_ico(bm, tl, 1, 0.12, (0.0, 0.0, 0.35), (1.0, 1.0, 0.9), tag=2)
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.2
        add_tagged_cone(bm, tl, 5, 0.026, 0.015, 0.18, (math.cos(ang) * 0.075, math.sin(ang) * 0.075, 0.43), (0.22, 0.22, ang), tag=2)
    finish_and_export(
        "FLORA_Pink_Bloom_01", bm, tl,
        {0: "#466852", 1: "#F08E8A", 2: "#D93BD2", 3: "#F7ABA4"},
        os.path.join(OUT_FLORA, "FLORA_Pink_Bloom_01.glb"),
        mode="flora", hemi_center_z=0.06,
    )

    # 12. FLORA_MechB_Intact_01 (机关 B · 绒冠惊羞花完整态：锯齿叶座 + 5 淡鹅黄护瓣 + 蓬松多簇暖乳白绒球)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    for k in range(6):
        ang = k * (math.tau / 6.0)
        cx, cy = math.cos(ang) * 0.31, math.sin(ang) * 0.31
        add_tagged_box(bm, tl, (0.36, 0.14, 0.055), (cx, cy, 0.055), (0.0, -0.20, ang), tag=0)
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.3
        cx, cy = math.cos(ang) * 0.23, math.sin(ang) * 0.23
        add_tagged_ico(bm, tl, 1, 0.16, (cx, cy, 0.19), (1.08, 0.74, 0.94), tag=1)
    # 核心大绒球 + 6 圈蓬松外簇，营造手绘蒲公英云团轮廓
    add_tagged_ico(bm, tl, 2, 0.28, (0.0, 0.0, 0.37), (1.05, 1.05, 0.88), tag=2)
    for k in range(6):
        ang = k * (math.tau / 6.0) + 0.4
        add_tagged_ico(bm, tl, 1, 0.145, (math.cos(ang) * 0.18, math.sin(ang) * 0.18, 0.34), (1.0, 1.0, 0.88), tag=2)
    add_tagged_ico(bm, tl, 1, 0.15, (0.0, 0.0, 0.50), (1.05, 1.05, 0.72), tag=3)
    finish_and_export(
        "FLORA_MechB_Intact_01", bm, tl,
        {0: "#7BA27C", 1: "#F7E8B5", 2: "#F5E6D0", 3: "#FFF5E6"},
        os.path.join(OUT_FLORA, "FLORA_MechB_Intact_01.glb"),
        mode="flora", hemi_center_z=0.10,
    )

    # 13. FLORA_MechB_Wilted_01 (机关 B 失效态：低对比灰绿扁平空花萼 + 残茎)
    v3.reset_scene()
    bm = bmesh.new()
    tl = bm.faces.layers.int.new("tag")
    add_tagged_cone(bm, tl, 10, 0.23, 0.16, 0.036, (0.0, 0.0, 0.018), tag=0)
    add_tagged_cone(bm, tl, 6, 0.055, 0.035, 0.07, (0.0, 0.0, 0.05), tag=0)
    for k in range(6):
        ang = k * (math.tau / 6.0) + 0.15
        cx, cy = math.cos(ang) * 0.23, math.sin(ang) * 0.23
        add_tagged_box(bm, tl, (0.25, 0.09, 0.028), (cx, cy, 0.024), (0.0, 0.05, ang), tag=1)
    finish_and_export(
        "FLORA_MechB_Wilted_01", bm, tl,
        {0: "#5F6F64", 1: "#748478"},
        os.path.join(OUT_FLORA, "FLORA_MechB_Wilted_01.glb"),
        mode="flora", hemi_center_z=0.0,
    )


if __name__ == "__main__":
    build_act2_props()
    build_flora_models()
    print("[V3 Export] Done: 13 GLB assets generated.")
