"""
gen_flora_v2.py — 《阿吉与花海》V3 植物与四大机关精致有机低模批量生成脚本

用法：
  blender --background --python-exit-code 1 --python tools/art3d/gen_flora_v2.py

设计目标：
  告别方块/圆锥/圆球拼贴感，使用参数化曲面 bmesh（弯弧花瓣、锯齿叶片、放样藤蔓、
  杯状盘菌窝、波浪喇叭伞菌、瓜棱梨形无花果、弯茎灯笼花粉囊）产出 17 件手绘绘本风 .glb：
  - 粉花 (7): Range / Bud / Bloom / CoreFloor / CoreObstacle / CoreDormant / CoreObstacleDormant
  - 机关 B (2): MechB_Intact (1大2小绒冠花簇) / MechB_Wilted
  - 机关 A1 (3): MechA1_Pad (微型盘菌窝子实体环) / MechA1_Bud / MechA1_Bloom
  - 机关 C (5): MotherClosed (梨形瓜棱) / MotherOpen (5瓣反卷) / Pod3 / Pod4 / Pod5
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

OUT_FLORA = os.path.join(REPO_ROOT, "Art3D", "Flora")


# ── 基础有机曲面构建器 ──────────────────────────────────────────────────────

def _tag_new_faces(bm, tl, old_face_set, tag):
    for f in bm.faces:
        if f not in old_face_set:
            f[tl] = tag


def add_lofted_tube(bm, tl, pts, radii, segs=6, tag=0, cap_start=True, cap_end=True):
    """沿三维折线放样渐细有机茎秆/藤蔓（自动平行传输法线防止扭折）。"""
    if len(pts) < 2:
        return
    old_faces = set(bm.faces)
    rings = []
    prev_up = Vector((0.0, 0.0, 1.0))
    for i, p in enumerate(pts):
        if i == 0:
            tangent = (pts[1] - pts[0]).normalized()
        elif i == len(pts) - 1:
            tangent = (pts[-1] - pts[-2]).normalized()
        else:
            tangent = (pts[i + 1] - pts[i - 1]).normalized()
        if tangent.length < 1e-6:
            tangent = Vector((0.0, 0.0, 1.0))
        if abs(tangent.dot(prev_up)) > 0.92:
            prev_up = Vector((1.0, 0.0, 0.0))
        side = tangent.cross(prev_up).normalized()
        up = side.cross(tangent).normalized()
        prev_up = up
        r = radii[i]
        ring = []
        for s in range(segs):
            ang = s * math.tau / segs
            offset = (side * math.cos(ang) + up * math.sin(ang)) * r
            ring.append(bm.verts.new(p + offset))
        rings.append(ring)

    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for s in range(segs):
            sn = (s + 1) % segs
            try:
                f = bm.faces.new((r0[s], r0[sn], r1[sn], r1[s]))
                f[tl] = tag
            except ValueError:
                pass
    if cap_start and len(rings[0]) >= 3:
        try:
            bm.faces.new(list(reversed(rings[0])))[tl] = tag
        except ValueError:
            pass
    if cap_end and len(rings[-1]) >= 3:
        try:
            bm.faces.new(rings[-1])[tl] = tag
        except ValueError:
            pass
    _tag_new_faces(bm, tl, old_faces, tag)


def add_curved_petal(bm, tl, base_mat, length=0.26, width=0.16, arch=0.06,
                     cup=0.035, tip_sharpness=0.55, thick=0.022, segs_u=3, segs_v=1, tag=1):
    """生成带弧度与内卷杯弧的轻量化绘本花瓣（+X 为生长方向，+Z 为正面朝上）。"""
    old_faces = set(bm.faces)
    top_grid = []
    bot_grid = []
    for iu in range(segs_u + 1):
        u = iu / segs_u
        w_env = math.sin(math.pi * (u ** 0.72)) * (1.0 - (u ** 2.8) * tip_sharpness * 0.45)
        w_half = width * 0.5 * max(0.08, w_env)
        z_arch = math.sin(u * math.pi * 0.85) * arch - (u ** 2.2) * arch * 0.45
        th = thick * (0.45 + 0.55 * math.sin(u * math.pi))
        row_t = []
        row_b = []
        for iv in range(segs_v + 1):
            v = (iv / segs_v) * 2.0 - 1.0
            y = v * w_half
            z_cup = (v * v) * cup * (0.4 + 0.6 * math.sin(u * math.pi))
            row_t.append(bm.verts.new(base_mat @ Vector((u * length, y, z_arch + z_cup + th * 0.5))))
            row_b.append(bm.verts.new(base_mat @ Vector((u * length, y, z_arch + z_cup - th * 0.5))))
        top_grid.append(row_t)
        bot_grid.append(row_b)

    for iu in range(segs_u):
        for iv in range(segs_v):
            bm.faces.new((top_grid[iu][iv], top_grid[iu + 1][iv], top_grid[iu + 1][iv + 1], top_grid[iu][iv + 1]))[tl] = tag
            bm.faces.new((bot_grid[iu][iv], bot_grid[iu][iv + 1], bot_grid[iu + 1][iv + 1], bot_grid[iu + 1][iv]))[tl] = tag
        bm.faces.new((top_grid[iu][0], bot_grid[iu][0], bot_grid[iu + 1][0], top_grid[iu + 1][0]))[tl] = tag
        bm.faces.new((top_grid[iu][segs_v], top_grid[iu + 1][segs_v], bot_grid[iu + 1][segs_v], bot_grid[iu][segs_v]))[tl] = tag
    for iv in range(segs_v):
        bm.faces.new((top_grid[0][iv], top_grid[0][iv + 1], bot_grid[0][iv + 1], bot_grid[0][iv]))[tl] = tag
        bm.faces.new((top_grid[segs_u][iv], bot_grid[segs_u][iv], bot_grid[segs_u][iv + 1], top_grid[segs_u][iv + 1]))[tl] = tag
    _tag_new_faces(bm, tl, old_faces, tag)


def add_serrated_leaf(bm, tl, base_mat, length=0.32, width=0.15, arch=0.07, teeth=2, thick=0.020, tag=0):
    """生成带轻微锯齿边缘与中脉V折的闭合薄片叶片（零开放边界，保证法线 100% 朝外不被剔除）。"""
    old_faces = set(bm.faces)
    segs_u = max(3, teeth * 2)
    edge_l, edge_r, top_c, bot_c = [], [], [], []
    for iu in range(segs_u + 1):
        u = iu / segs_u
        env = math.sin(math.pi * (u ** 0.78))
        tooth = 1.0 + (0.24 if (0 < iu < segs_u and iu % 2 == 1) else -0.06)
        w = width * 0.5 * max(0.06, env * tooth)
        z_a = math.sin(u * math.pi * 0.9) * arch
        v_fold = width * 0.14 * env
        half_th = max(0.005, thick * 0.55 * (0.45 + 0.55 * env))
        x = u * length
        if iu == 0 or iu == segs_u:
            tip = bm.verts.new(base_mat @ Vector((x, 0.0, z_a)))
            edge_l.append(tip)
            edge_r.append(tip)
            top_c.append(tip)
            bot_c.append(tip)
        else:
            edge_l.append(bm.verts.new(base_mat @ Vector((x, -w, z_a + v_fold))))
            edge_r.append(bm.verts.new(base_mat @ Vector((x, w, z_a + v_fold))))
            top_c.append(bm.verts.new(base_mat @ Vector((x, 0.0, z_a + half_th))))
            bot_c.append(bm.verts.new(base_mat @ Vector((x, 0.0, z_a - half_th))))

    for iu in range(segs_u):
        if iu == 0:
            bm.faces.new((edge_l[0], edge_l[1], top_c[1]))[tl] = tag
            bm.faces.new((edge_l[0], top_c[1], edge_r[1]))[tl] = tag
            bm.faces.new((edge_l[0], bot_c[1], edge_l[1]))[tl] = tag
            bm.faces.new((edge_l[0], edge_r[1], bot_c[1]))[tl] = tag
        elif iu == segs_u - 1:
            bm.faces.new((edge_l[iu], edge_l[iu + 1], top_c[iu]))[tl] = tag
            bm.faces.new((top_c[iu], edge_l[iu + 1], edge_r[iu]))[tl] = tag
            bm.faces.new((edge_l[iu], bot_c[iu], edge_l[iu + 1]))[tl] = tag
            bm.faces.new((bot_c[iu], edge_r[iu], edge_l[iu + 1]))[tl] = tag
        else:
            bm.faces.new((edge_l[iu], edge_l[iu + 1], top_c[iu + 1], top_c[iu]))[tl] = tag
            bm.faces.new((top_c[iu], top_c[iu + 1], edge_r[iu + 1], edge_r[iu]))[tl] = tag
            bm.faces.new((edge_l[iu], bot_c[iu], bot_c[iu + 1], edge_l[iu + 1]))[tl] = tag
            bm.faces.new((bot_c[iu], edge_r[iu], edge_r[iu + 1], bot_c[iu + 1]))[tl] = tag
    _tag_new_faces(bm, tl, old_faces, tag)


def add_ico(bm, tl, subdiv, radius, center, scale=(1.0, 1.0, 1.0), rot=(0.0, 0.0, 0.0), tag=0):
    mat = Matrix.Translation(center) @ Euler(rot, "XYZ").to_matrix().to_4x4()
    mat = mat @ Matrix.Diagonal((scale[0], scale[1], scale[2], 1.0))
    old_faces = set(bm.faces)
    bmesh.ops.create_icosphere(bm, subdivisions=subdiv, radius=radius, matrix=mat)
    _tag_new_faces(bm, tl, old_faces, tag)


def add_pink_blossom(bm, tl, center, yaw=0.0, tilt=(0.0, 0.0), scale=1.0,
                     outer_tag=1, inner_tag=3, center_tag=2, double_layer=False, stamens=4):
    """生成一朵五瓣弧面珊瑚粉花朵（可双层叠瓣 + 翘起品红花丝，轻量化拓扑）。"""
    xf = Matrix.Translation(center) @ Euler((tilt[0], tilt[1], yaw), "XYZ").to_matrix().to_4x4()
    for k in range(5):
        ang = k * (math.tau / 5.0)
        p_mat = xf @ Euler((0.0, -0.30, ang), "XYZ").to_matrix().to_4x4()
        add_curved_petal(
            bm, tl, p_mat,
            length=0.22 * scale, width=0.145 * scale,
            arch=0.055 * scale, cup=0.032 * scale,
            tip_sharpness=0.25, thick=0.018 * scale,
            segs_u=2, segs_v=1, tag=outer_tag,
        )
    if double_layer:
        for k in range(5):
            ang = k * (math.tau / 5.0) + math.pi / 5.0
            p_mat = xf @ Matrix.Translation((0.0, 0.0, 0.026 * scale)) @ Euler((0.0, -0.58, ang), "XYZ").to_matrix().to_4x4()
            add_curved_petal(
                bm, tl, p_mat,
                length=0.155 * scale, width=0.115 * scale,
                arch=0.045 * scale, cup=0.030 * scale,
                tip_sharpness=0.30, thick=0.016 * scale,
                segs_u=2, segs_v=1, tag=inner_tag,
            )
    add_ico(bm, tl, 0, 0.062 * scale, xf @ Vector((0.0, 0.0, 0.034 * scale)), (1.0, 1.0, 0.72), tag=center_tag)
    for k in range(stamens):
        ang = k * (math.tau / max(stamens, 1)) + 0.2
        r0 = 0.022 * scale
        r1 = 0.072 * scale
        p0 = xf @ Vector((math.cos(ang) * r0, math.sin(ang) * r0, 0.035 * scale))
        p2 = xf @ Vector((math.cos(ang) * r1, math.sin(ang) * r1, 0.130 * scale))
        add_lofted_tube(bm, tl, [p0, p2], [0.012 * scale, 0.008 * scale], segs=3, tag=center_tag, cap_start=False, cap_end=False)
        add_ico(bm, tl, 0, 0.018 * scale, p2, tag=center_tag)


def add_furled_bud(bm, tl, center, yaw=0.0, tilt=(0.0, 0.0), scale=1.0,
                   petal_tag=1, tip_tag=2, sepal_tag=0, sepals=4):
    """生成紧卷含苞花蕾（弯弧花萼托举收口花苞）。"""
    xf = Matrix.Translation(center) @ Euler((tilt[0], tilt[1], yaw), "XYZ").to_matrix().to_4x4()
    for k in range(sepals):
        ang = k * (math.tau / sepals)
        s_mat = xf @ Euler((0.0, -0.78, ang), "XYZ").to_matrix().to_4x4()
        add_curved_petal(
            bm, tl, s_mat,
            length=0.14 * scale, width=0.075 * scale,
            arch=0.022 * scale, cup=0.024 * scale,
            tip_sharpness=0.90, thick=0.014 * scale,
            segs_u=2, segs_v=1, tag=sepal_tag,
        )
    for k in range(3):
        ang = k * (math.tau / 3.0) + 0.4
        p_mat = xf @ Matrix.Translation((0.0, 0.0, 0.018 * scale)) @ Euler((0.0, -1.12, ang), "XYZ").to_matrix().to_4x4()
        add_curved_petal(
            bm, tl, p_mat,
            length=0.18 * scale, width=0.125 * scale,
            arch=0.042 * scale, cup=0.045 * scale,
            tip_sharpness=0.80, thick=0.016 * scale,
            segs_u=2, segs_v=1, tag=petal_tag,
        )
    add_ico(bm, tl, 0, 0.062 * scale, xf @ Vector((0.0, 0.0, 0.165 * scale)), (0.78, 0.78, 1.35), tag=tip_tag)


def add_lathed_profile(bm, tl, profile, segs=14, tag=0, wobble_amp=0.0, wobble_freq=0, wobble_phase=0.0,
                       cap_bottom=False, cap_top=False, matrix=None):
    """按 (radius, z) 轮廓线旋转放样形成有机曲面（支持瓜棱/波浪褶边）。"""
    old_faces = set(bm.faces)
    rings = []
    xf = matrix if matrix is not None else Matrix.Identity(4)
    for r, z in profile:
        ring = []
        for s in range(segs):
            ang = s * math.tau / segs
            wob = 1.0 + wobble_amp * math.sin(ang * wobble_freq + wobble_phase) if wobble_freq > 0 else 1.0
            p = xf @ Vector((math.cos(ang) * r * wob, math.sin(ang) * r * wob, z))
            ring.append(bm.verts.new(p))
        rings.append(ring)

    for i in range(len(rings) - 1):
        r0, r1 = rings[i], rings[i + 1]
        for s in range(segs):
            sn = (s + 1) % segs
            bm.faces.new((r0[s], r0[sn], r1[sn], r1[s]))[tl] = tag
    if cap_bottom and len(rings[0]) >= 3:
        bm.faces.new(list(reversed(rings[0])))[tl] = tag
    if cap_top and len(rings[-1]) >= 3:
        bm.faces.new(rings[-1])[tl] = tag
    _tag_new_faces(bm, tl, old_faces, tag)


def add_trumpet_cap(bm, tl, base_pos, yaw=0.0, tilt=(0.0, 0.0), stem_h=0.28, cap_r=0.25,
                    stem_tag=0, outer_tag=1, inner_tag=2, ruffles=6, wobble=0.14):
    """生成弯曲细茎 + 波浪褶边漏斗形伞菌花朵（机关 A1 专属高辨识剪影）。"""
    xf = Matrix.Translation(base_pos) @ Euler((tilt[0], tilt[1], yaw), "XYZ").to_matrix().to_4x4()
    stem_pts = [
        xf @ Vector((0.0, 0.0, 0.0)),
        xf @ Vector((0.025, 0.0, stem_h * 0.42)),
        xf @ Vector((-0.012, 0.01, stem_h * 0.78)),
        xf @ Vector((0.0, 0.0, stem_h)),
    ]
    add_lofted_tube(bm, tl, stem_pts, [0.052, 0.042, 0.036, 0.048], segs=6, tag=stem_tag, cap_end=False)

    cap_xf = xf @ Matrix.Translation((0.0, 0.0, stem_h))
    segs = max(12, ruffles * 2)
    outer_prof = [
        (0.045, 0.0),
        (cap_r * 0.36, 0.055),
        (cap_r * 0.76, 0.115),
        (cap_r * 1.02, 0.145),
    ]
    inner_prof = [
        (cap_r * 0.96, 0.155),
        (cap_r * 0.66, 0.130),
        (cap_r * 0.30, 0.072),
        (0.05, 0.035),
    ]
    rings_o = []
    for i, (r, z) in enumerate(outer_prof):
        w_a = wobble * (i / (len(outer_prof) - 1))
        ring = []
        for s in range(segs):
            ang = s * math.tau / segs
            rr = r * (1.0 + w_a * math.sin(ang * ruffles))
            dz = (0.032 * (i / (len(outer_prof) - 1))) * math.cos(ang * ruffles)
            ring.append(bm.verts.new(cap_xf @ Vector((math.cos(ang) * rr, math.sin(ang) * rr, z + dz))))
        rings_o.append(ring)
    for i in range(len(rings_o) - 1):
        for s in range(segs):
            sn = (s + 1) % segs
            bm.faces.new((rings_o[i][s], rings_o[i][sn], rings_o[i + 1][sn], rings_o[i + 1][s]))[tl] = outer_tag

    rings_i = []
    for i, (r, z) in enumerate(inner_prof):
        w_a = wobble * (1.0 - i / (len(inner_prof) - 1))
        ring = []
        for s in range(segs):
            ang = s * math.tau / segs
            rr = r * (1.0 + w_a * math.sin(ang * ruffles))
            dz = (0.030 * (1.0 - i / (len(inner_prof) - 1))) * math.cos(ang * ruffles)
            ring.append(bm.verts.new(cap_xf @ Vector((math.cos(ang) * rr, math.sin(ang) * rr, z + dz))))
        rings_i.append(ring)
    # 衔接外壁唇口到内壁杯口
    for s in range(segs):
        sn = (s + 1) % segs
        bm.faces.new((rings_o[-1][s], rings_o[-1][sn], rings_i[0][sn], rings_i[0][s]))[tl] = inner_tag
    for i in range(len(rings_i) - 1):
        for s in range(segs):
            sn = (s + 1) % segs
            bm.faces.new((rings_i[i][s], rings_i[i][sn], rings_i[i + 1][sn], rings_i[i + 1][s]))[tl] = inner_tag
    bm.faces.new(rings_i[-1])[tl] = inner_tag


def add_clinging_vine_skirt(bm, tl, count=6, radius=0.39, drop=0.56, vine_tag=0, leaf_tag=1):
    """围绕障碍顶面边缘垂落扎地的有机藤蔓裙摆（用于障碍寄生版主花序）。"""
    for k in range(count):
        ang = k * (math.tau / count) + (0.18 if k % 2 == 0 else -0.14)
        len_k = drop * (0.78 + 0.34 * ((k * 7) % 5) / 4.0)
        pts = []
        rads = []
        steps = 6
        for i in range(steps):
            t = i / (steps - 1)
            r = (0.18 + (radius - 0.18) * min(1.0, t * 2.4)) + 0.035 * math.sin(t * math.pi * 2.0 + k)
            sway = ang + 0.14 * math.sin(t * math.pi * 1.6 + k * 1.3)
            z = 0.055 * (1.0 - min(1.0, t * 3.0)) - len_k * (max(0.0, t - 0.14) / 0.86)
            pts.append(Vector((math.cos(sway) * r, math.sin(sway) * r, z)))
            rads.append(0.034 * (1.0 - 0.58 * t))
        add_lofted_tube(bm, tl, pts, rads, segs=5, tag=vine_tag)
        # 在藤蔓肩部与中段长出小叶贴石垂挂
        for idx in (2, 4):
            p = pts[idx]
            l_ang = ang + (0.65 if idx == 2 else -0.60)
            l_mat = Matrix.Translation(p) @ Euler((0.25, 0.72, l_ang), "XYZ").to_matrix().to_4x4()
            add_serrated_leaf(bm, tl, l_mat, length=0.14, width=0.075, arch=0.025, teeth=1, thick=0.012, tag=leaf_tag)


def finish(name, bm, tl, palette, out_path, mode="flora", hemi_z=0.06, ground_z0=True):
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
        shade = 0.89 + 0.14 * h_ratio
        return v3.hex_to_linear_rgba(hex_c, shade)

    v3.assign_face_colors(obj, color_fn)
    v3.export_glb(obj, out_path, mode=mode, hemi_center_z=hemi_z, ground_z0=ground_z0)


# ── 1. 粉花套件（主花序 / 障碍寄生主花序 / 休眠 / 三阶段花丛）────────────────

def build_pink_flora():
    pal_pink = {0: "#3E624A", 1: "#F08E8A", 2: "#D93BD2", 3: "#F9B6AE", 4: "#527B5C"}
    pal_dorm = {0: "#3E624A", 1: "#F2F4F2", 2: "#DFE5EA", 3: "#4E7458"}

    # FLORA_Pink_Range_01: 贴地藤节封闭锯齿碎叶 + 2 小卷芽 + 2 微粉蕾（严格 <=0.07m，搭配程序化 3D 藤蔓网）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for k in range(4):
        ang = k * (math.tau / 4.0) + 0.35
        l_mat = Matrix.Translation((math.cos(ang) * 0.025, math.sin(ang) * 0.025, 0.020)) @ Euler((0.0, -0.08, ang), "XYZ").to_matrix().to_4x4()
        add_serrated_leaf(bm, tl, l_mat, length=0.23, width=0.115, arch=0.028, teeth=1, thick=0.016, tag=0)
    for k in range(2):
        ang = k * math.pi + 0.85
        pts = [Vector((0.0, 0.0, 0.018)), Vector((math.cos(ang) * 0.09, math.sin(ang) * 0.09, 0.036)),
               Vector((math.cos(ang + 0.25) * 0.14, math.sin(ang + 0.25) * 0.14, 0.048))]
        add_lofted_tube(bm, tl, pts, [0.022, 0.016, 0.011], segs=4, tag=0)
        add_ico(bm, tl, 0, 0.030, pts[-1], (1.0, 1.0, 0.82), tag=1)
    add_ico(bm, tl, 1, 0.042, (0.0, 0.0, 0.032), (1.0, 1.0, 0.78), tag=1)
    finish("FLORA_Pink_Range_01", bm, tl, {0: "#406A4E", 1: "#D9868A"},
           os.path.join(OUT_FLORA, "FLORA_Pink_Range_01.glb"), hemi_z=0.0)

    # FLORA_Pink_Bud_01: 下次预警格（舒展锯齿托叶 + 4 枚饱满尖蕾含苞簇）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for k in range(6):
        ang = k * (math.tau / 6.0) + 0.15
        l_mat = Matrix.Translation((math.cos(ang) * 0.06, math.sin(ang) * 0.06, 0.025)) @ Euler((0.0, -0.22, ang), "XYZ").to_matrix().to_4x4()
        add_serrated_leaf(bm, tl, l_mat, length=0.31, width=0.135, arch=0.055, teeth=2, thick=0.018, tag=0)
    add_furled_bud(bm, tl, (0.0, 0.0, 0.04), yaw=0.2, tilt=(0.0, 0.0), scale=1.08, petal_tag=1, tip_tag=2, sepal_tag=4)
    for bx, by, ang, tx, ty, sc in [
        (0.18, 0.08, 0.4, 0.25, -0.35, 0.80),
        (-0.17, 0.11, 2.2, 0.20, 0.34, 0.76),
        (-0.04, -0.19, -1.4, -0.34, 0.08, 0.72),
    ]:
        add_lofted_tube(bm, tl, [Vector((0.0, 0.0, 0.02)), Vector((bx * 0.6, by * 0.6, 0.04)), Vector((bx, by, 0.06))],
                        [0.024, 0.020, 0.016], segs=5, tag=0)
        add_furled_bud(bm, tl, (bx, by, 0.05), yaw=ang, tilt=(tx, ty), scale=sc, petal_tag=1, tip_tag=2, sepal_tag=4)
    finish("FLORA_Pink_Bud_01", bm, tl, pal_pink,
           os.path.join(OUT_FLORA, "FLORA_Pink_Bud_01.glb"), hemi_z=0.05)

    # FLORA_Pink_Bloom_01: 已占格盛放花丛（6 朵错落弯弧 5 瓣花 + 2 侧蕾 + 9 片锯齿叶垫底，微出格融合）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for k in range(9):
        ang = k * (math.tau / 9.0) + 0.12
        ln = 0.40 + (0.08 if k % 2 == 0 else 0.0)
        l_mat = Matrix.Translation((math.cos(ang) * 0.08, math.sin(ang) * 0.08, 0.032)) @ Euler((0.0, -0.16, ang), "XYZ").to_matrix().to_4x4()
        add_serrated_leaf(bm, tl, l_mat, length=ln, width=0.175, arch=0.068, teeth=2, thick=0.022, tag=0 if k % 3 != 0 else 4)
    # 主花 + 5 朵高低倾角各异的伴生花形成饱满花丛
    add_pink_blossom(bm, tl, (0.02, -0.02, 0.24), yaw=0.3, tilt=(0.06, -0.05), scale=1.08, double_layer=True, stamens=5)
    for (fx, fy, fz, yaw, tx, ty, sc) in [
        (0.28, 0.20, 0.17, 0.9, -0.18, 0.28, 0.80),
        (-0.29, 0.19, 0.18, 2.4, -0.20, -0.26, 0.82),
        (-0.27, -0.23, 0.15, 4.1, 0.24, -0.22, 0.76),
        (0.26, -0.24, 0.16, 5.2, 0.22, 0.24, 0.78),
        (0.01, 0.31, 0.16, 1.5, -0.32, 0.04, 0.70),
    ]:
        add_lofted_tube(bm, tl, [Vector((0.0, 0.0, 0.03)), Vector((fx * 0.55, fy * 0.55, fz * 0.55)), Vector((fx, fy, fz))],
                        [0.032, 0.024, 0.018], segs=5, tag=0)
        add_pink_blossom(bm, tl, (fx, fy, fz), yaw=yaw, tilt=(tx, ty), scale=sc, double_layer=False, stamens=4)
    for (bx, by, yaw) in [(0.34, -0.03, 0.2), (-0.34, -0.04, 3.0)]:
        add_furled_bud(bm, tl, (bx, by, 0.11), yaw=yaw, tilt=(0.0, 0.42 if bx > 0 else -0.42), scale=0.66, petal_tag=1, tip_tag=2, sepal_tag=4)
    finish("FLORA_Pink_Bloom_01", bm, tl, pal_pink,
           os.path.join(OUT_FLORA, "FLORA_Pink_Bloom_01.glb"), hemi_z=0.08)

    # FLORA_Pink_CoreFloor_01: 地面主花序（盘踞粗根 + 更高更饱满的双层花冠 + 5 卫星花簇）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for k in range(6):
        ang = k * (math.tau / 6.0)
        pts = [Vector((0.0, 0.0, 0.12)), Vector((math.cos(ang) * 0.20, math.sin(ang) * 0.20, 0.06)),
               Vector((math.cos(ang + 0.15) * 0.44, math.sin(ang + 0.15) * 0.44, 0.02))]
        add_lofted_tube(bm, tl, pts, [0.055, 0.040, 0.022], segs=5, tag=0)
    for k in range(8):
        ang = k * (math.tau / 8.0) + 0.25
        l_mat = Matrix.Translation((math.cos(ang) * 0.10, math.sin(ang) * 0.10, 0.06)) @ Euler((0.0, -0.22, ang), "XYZ").to_matrix().to_4x4()
        add_serrated_leaf(bm, tl, l_mat, length=0.40, width=0.175, arch=0.08, teeth=2, thick=0.024, tag=4 if k % 2 == 0 else 0)
    add_pink_blossom(bm, tl, (0.0, 0.0, 0.36), yaw=0.1, tilt=(0.0, 0.0), scale=1.34, double_layer=True, stamens=7)
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.4
        px, py = math.cos(ang) * 0.28, math.sin(ang) * 0.28
        add_lofted_tube(bm, tl, [Vector((0.0, 0.0, 0.08)), Vector((px, py, 0.21))], [0.030, 0.020], segs=5, tag=0)
        add_pink_blossom(bm, tl, (px, py, 0.22), yaw=ang, tilt=(math.sin(ang) * 0.28, -math.cos(ang) * 0.28), scale=0.72, stamens=4)
    finish("FLORA_Pink_CoreFloor_01", bm, tl, pal_pink,
           os.path.join(OUT_FLORA, "FLORA_Pink_CoreFloor_01.glb"), hemi_z=0.16)

    # FLORA_Pink_CoreObstacle_01: 障碍寄生主花序（z>=0 花冠 + z<0 抱石垂藤裙摆，ground_z0=False）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_clinging_vine_skirt(bm, tl, count=6, radius=0.41, drop=0.58, vine_tag=0, leaf_tag=4)
    for k in range(7):
        ang = k * (math.tau / 7.0)
        l_mat = Matrix.Translation((math.cos(ang) * 0.09, math.sin(ang) * 0.09, 0.04)) @ Euler((0.0, -0.14, ang), "XYZ").to_matrix().to_4x4()
        add_serrated_leaf(bm, tl, l_mat, length=0.35, width=0.155, arch=0.06, teeth=2, thick=0.022, tag=4 if k % 2 == 0 else 0)
    add_pink_blossom(bm, tl, (0.0, 0.0, 0.24), yaw=0.25, tilt=(0.0, 0.0), scale=1.24, double_layer=True, stamens=6)
    for k in range(4):
        ang = k * (math.tau / 4.0) + 0.55
        px, py = math.cos(ang) * 0.25, math.sin(ang) * 0.25
        add_pink_blossom(bm, tl, (px, py, 0.13), yaw=ang, tilt=(math.sin(ang) * 0.34, -math.cos(ang) * 0.34), scale=0.68, stamens=4)
    finish("FLORA_Pink_CoreObstacle_01", bm, tl, pal_pink,
           os.path.join(OUT_FLORA, "FLORA_Pink_CoreObstacle_01.glb"), hemi_z=0.12, ground_z0=False)

    # FLORA_Pink_CoreDormant_01: 地面休眠主花序（浅中性花瓣供冷蓝染色 + 粗壮根茎）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for k in range(5):
        ang = k * (math.tau / 5.0)
        pts = [Vector((0.0, 0.0, 0.09)), Vector((math.cos(ang) * 0.22, math.sin(ang) * 0.22, 0.04)),
               Vector((math.cos(ang) * 0.38, math.sin(ang) * 0.38, 0.015))]
        add_lofted_tube(bm, tl, pts, [0.045, 0.032, 0.018], segs=5, tag=0)
    add_furled_bud(bm, tl, (0.0, 0.0, 0.05), yaw=0.2, tilt=(0.0, 0.0), scale=1.52, petal_tag=1, tip_tag=2, sepal_tag=3, sepals=6)
    for k in range(3):
        ang = k * (math.tau / 3.0) + 0.6
        add_furled_bud(bm, tl, (math.cos(ang) * 0.21, math.sin(ang) * 0.21, 0.04),
                       yaw=ang, tilt=(math.sin(ang) * 0.32, -math.cos(ang) * 0.32), scale=0.72, petal_tag=1, tip_tag=2, sepal_tag=0, sepals=4)
    finish("FLORA_Pink_CoreDormant_01", bm, tl, pal_dorm,
           os.path.join(OUT_FLORA, "FLORA_Pink_CoreDormant_01.glb"), hemi_z=0.10)

    # FLORA_Pink_CoreObstacleDormant_01: 障碍寄生休眠主花序（ground_z0=False）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_clinging_vine_skirt(bm, tl, count=6, radius=0.41, drop=0.58, vine_tag=0, leaf_tag=3)
    add_furled_bud(bm, tl, (0.0, 0.0, 0.04), yaw=0.2, tilt=(0.0, 0.0), scale=1.38, petal_tag=1, tip_tag=2, sepal_tag=3, sepals=6)
    for k in range(2):
        ang = k * math.pi + 0.5
        add_furled_bud(bm, tl, (math.cos(ang) * 0.20, math.sin(ang) * 0.20, 0.03),
                       yaw=ang, tilt=(math.sin(ang) * 0.35, -math.cos(ang) * 0.35), scale=0.66, petal_tag=1, tip_tag=2, sepal_tag=0, sepals=4)
    finish("FLORA_Pink_CoreObstacleDormant_01", bm, tl, pal_dorm,
           os.path.join(OUT_FLORA, "FLORA_Pink_CoreObstacleDormant_01.glb"), hemi_z=0.08, ground_z0=False)


# ── 2. 机关 B · 绒冠惊羞花（1 大 2 小蓬松蒲公英花簇 + 失效干萼）──────────────

def _add_fluff_head(bm, tl, center, radius=0.24, stem_base=None, stem_tag=0, cup_tag=1, fluff_tag=2, highlight_tag=3):
    if stem_base is not None:
        mid = stem_base.lerp(center, 0.5) + Vector((0.02, -0.02, 0.0))
        add_lofted_tube(bm, tl, [stem_base, mid, center - Vector((0.0, 0.0, radius * 0.5))], [0.030, 0.024, 0.020], segs=4, tag=stem_tag)
    cup_z = center.z - radius * 0.45
    for k in range(6):
        ang = k * (math.tau / 6.0) + 0.2
        c_mat = Matrix.Translation((center.x, center.y, cup_z)) @ Euler((0.0, -0.52, ang), "XYZ").to_matrix().to_4x4()
        add_curved_petal(bm, tl, c_mat, length=radius * 0.96, width=radius * 0.56,
                         arch=radius * 0.22, cup=radius * 0.14, tip_sharpness=0.55, thick=0.014, segs_u=2, segs_v=1, tag=cup_tag)
    add_ico(bm, tl, 1, radius * 0.78, center, (1.02, 1.02, 0.88), tag=fluff_tag)
    for k in range(6):
        ang = k * (math.tau / 6.0)
        p = center + Vector((math.cos(ang) * radius * 0.60, math.sin(ang) * radius * 0.60, -radius * 0.08))
        add_ico(bm, tl, 0, radius * 0.44, p, (1.0, 1.0, 0.86), tag=fluff_tag)
    for k in range(4):
        ang = k * (math.tau / 4.0) + 0.35
        p = center + Vector((math.cos(ang) * radius * 0.36, math.sin(ang) * radius * 0.36, radius * 0.44))
        add_ico(bm, tl, 0, radius * 0.36, p, (1.0, 1.0, 0.78), tag=highlight_tag)


def build_mech_b():
    pal_b = {0: "#6C9770", 1: "#F6E4A8", 2: "#F7EBDA", 3: "#FFF9F0"}
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for k in range(7):
        ang = k * (math.tau / 7.0) + 0.1
        l_mat = Matrix.Translation((math.cos(ang) * 0.08, math.sin(ang) * 0.08, 0.025)) @ Euler((0.0, -0.18, ang), "XYZ").to_matrix().to_4x4()
        add_serrated_leaf(bm, tl, l_mat, length=0.38, width=0.145, arch=0.055, teeth=3, thick=0.018, tag=0)
    _add_fluff_head(bm, tl, Vector((-0.02, 0.02, 0.36)), radius=0.25, stem_base=Vector((0.0, 0.0, 0.02)))
    _add_fluff_head(bm, tl, Vector((0.26, -0.16, 0.23)), radius=0.145, stem_base=Vector((0.05, -0.04, 0.02)))
    _add_fluff_head(bm, tl, Vector((-0.24, -0.18, 0.21)), radius=0.125, stem_base=Vector((-0.04, -0.05, 0.02)))
    finish("FLORA_MechB_Intact_01", bm, tl, pal_b,
           os.path.join(OUT_FLORA, "FLORA_MechB_Intact_01.glb"), hemi_z=0.10)

    # 失效态：扁平枯卷灰绿空萼星 + 2 枚散落枯瓣
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_ico(bm, tl, 1, 0.09, (0.0, 0.0, 0.022), (1.0, 1.0, 0.38), tag=0)
    for k in range(6):
        ang = k * (math.tau / 6.0) + 0.15
        l_mat = Matrix.Translation((math.cos(ang) * 0.06, math.sin(ang) * 0.06, 0.016)) @ Euler((0.0, 0.04, ang), "XYZ").to_matrix().to_4x4()
        add_serrated_leaf(bm, tl, l_mat, length=0.25, width=0.085, arch=0.018, teeth=2, thick=0.010, tag=1)
    for px, py, ang in [(0.24, 0.19, 0.8), (-0.22, -0.20, 2.3)]:
        p_mat = Matrix.Translation((px, py, 0.012)) @ Euler((0.0, 0.0, ang), "XYZ").to_matrix().to_4x4()
        add_curved_petal(bm, tl, p_mat, length=0.11, width=0.05, arch=0.01, cup=0.01, thick=0.008, segs_u=2, segs_v=1, tag=2)
    finish("FLORA_MechB_Wilted_01", bm, tl, {0: "#58685E", 1: "#708074", 2: "#A59E88"},
           os.path.join(OUT_FLORA, "FLORA_MechB_Wilted_01.glb"), hemi_z=0.0)


# ── 3. 机关 A1 · 菌丝孢子花（盘菌窝子实体触发环 + 菌苞 + 波浪喇叭伞菌丛）────

def build_mech_a1():
    # 中性白/浅灰肉质便于运行时按每组荧光色（橙/紫/酸橙/暖金）精准染色
    pal_a1 = {0: "#4A5248", 1: "#DCE2DC", 2: "#FFFFFF"}

    # FLORA_MechA1_Pad_01: 微型盘菌窝 · 环形子实体花环（中央低凹留给叠放花瓣/钥匙，外圈 5 枚小伞菌）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    cup_prof = [(0.14, 0.005), (0.28, 0.018), (0.37, 0.058), (0.39, 0.082), (0.33, 0.072), (0.23, 0.026), (0.04, 0.016)]
    add_lathed_profile(bm, tl, cup_prof, segs=16, tag=2, wobble_amp=0.06, wobble_freq=5, cap_bottom=True, cap_top=True)
    # 6 条有机弯曲根状菌丝向外抓进砖缝
    for k in range(6):
        ang = k * (math.tau / 6.0) + 0.25
        pts = [
            Vector((math.cos(ang) * 0.30, math.sin(ang) * 0.30, 0.024)),
            Vector((math.cos(ang + 0.14) * 0.42, math.sin(ang + 0.14) * 0.42, 0.016)),
            Vector((math.cos(ang - 0.08) * 0.51, math.sin(ang - 0.08) * 0.51, 0.010)),
        ]
        add_lofted_tube(bm, tl, pts, [0.026, 0.018, 0.010], segs=4, tag=0)
    # 5 枚环绕杯缘的低矮斜倾小伞菌子实体（高度 <= 0.21m，清晰体现活体菌窝）
    for k in range(5):
        ang = k * (math.tau / 5.0) + 0.18
        r = 0.34
        sh = 0.10 + (0.04 if k % 2 == 0 else 0.0)
        cr = 0.095 + (0.025 if k % 2 == 0 else 0.0)
        add_trumpet_cap(
            bm, tl, Vector((math.cos(ang) * r, math.sin(ang) * r, 0.025)),
            yaw=ang, tilt=(math.sin(ang) * 0.38, -math.cos(ang) * 0.38),
            stem_h=sh, cap_r=cr, stem_tag=0, outer_tag=1, inner_tag=2, ruffles=5, wobble=0.14,
        )
    finish("FLORA_MechA1_Pad_01", bm, tl, pal_a1,
           os.path.join(OUT_FLORA, "FLORA_MechA1_Pad_01.glb"), hemi_z=0.02)

    # FLORA_MechA1_Bud_01: 1 主 2 副紧卷菌苞 + 细根
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for k in range(4):
        ang = k * (math.tau / 4.0) + 0.4
        pts = [Vector((0.0, 0.0, 0.02)), Vector((math.cos(ang) * 0.20, math.sin(ang) * 0.20, 0.016)),
               Vector((math.cos(ang + 0.2) * 0.34, math.sin(ang + 0.2) * 0.34, 0.010))]
        add_lofted_tube(bm, tl, pts, [0.026, 0.018, 0.010], segs=4, tag=0)
    add_furled_bud(bm, tl, (0.0, 0.0, 0.05), yaw=0.2, tilt=(0.0, 0.0), scale=1.22, petal_tag=2, tip_tag=1, sepal_tag=0, sepals=5)
    for bx, by, ang, sc in [(0.18, -0.10, -0.5, 0.72), (-0.16, 0.14, 2.3, 0.68)]:
        add_lofted_tube(bm, tl, [Vector((0.0, 0.0, 0.03)), Vector((bx, by, 0.07))], [0.024, 0.018], segs=5, tag=0)
        add_furled_bud(bm, tl, (bx, by, 0.06), yaw=ang, tilt=(0.25, 0.30 if bx > 0 else -0.30), scale=sc, petal_tag=2, tip_tag=1, sepal_tag=0, sepals=4)
    finish("FLORA_MechA1_Bud_01", bm, tl, pal_a1,
           os.path.join(OUT_FLORA, "FLORA_MechA1_Bud_01.glb"), hemi_z=0.08)

    # FLORA_MechA1_Bloom_01: 波浪褶边喇叭形伞菌花簇（1 主高伞 + 3 中倾伞 + 2 侧蕾）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    for k in range(5):
        ang = k * (math.tau / 5.0)
        add_lofted_tube(bm, tl, [Vector((0.0, 0.0, 0.03)), Vector((math.cos(ang) * 0.24, math.sin(ang) * 0.24, 0.016)),
                                 Vector((math.cos(ang + 0.15) * 0.40, math.sin(ang + 0.15) * 0.40, 0.010))],
                        [0.032, 0.020, 0.010], segs=4, tag=0)
    add_trumpet_cap(bm, tl, Vector((0.0, 0.0, 0.02)), yaw=0.2, tilt=(0.04, -0.04),
                    stem_h=0.40, cap_r=0.27, stem_tag=0, outer_tag=1, inner_tag=2, ruffles=6, wobble=0.16)
    for px, py, ang, tx, ty, sh, cr in [
        (0.24, 0.16, 0.7, -0.24, 0.28, 0.28, 0.19),
        (-0.25, 0.14, 2.5, -0.20, -0.30, 0.26, 0.18),
        (-0.04, -0.25, -1.5, 0.34, -0.04, 0.24, 0.175),
    ]:
        add_trumpet_cap(bm, tl, Vector((px * 0.42, py * 0.42, 0.02)), yaw=ang, tilt=(tx, ty),
                        stem_h=sh, cap_r=cr, stem_tag=0, outer_tag=1, inner_tag=2, ruffles=5, wobble=0.15)
    for bx, by, ang in [(0.26, -0.20, -0.6), (-0.28, -0.16, 3.6)]:
        add_furled_bud(bm, tl, (bx * 0.85, by * 0.85, 0.03), yaw=ang, tilt=(0.24, 0.34 if bx > 0 else -0.34),
                       scale=0.64, petal_tag=2, tip_tag=1, sepal_tag=0, sepals=4)
    finish("FLORA_MechA1_Bloom_01", bm, tl, pal_a1,
           os.path.join(OUT_FLORA, "FLORA_MechA1_Bloom_01.glb"), hemi_z=0.12)


# ── 4. 机关 C · 共生无花果（梨形瓜棱母囊 + 5 瓣反卷花盘 + 3/4/5 瓣灯笼花粉囊）──

def build_mech_c():
    # MotherClosed: 优雅梨形/洋葱形深翠瓜棱无花果母囊（不整体染色，保持天然深翠果皮）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    fig_prof = [
        (0.24, 0.00), (0.37, 0.08), (0.45, 0.22), (0.46, 0.36),
        (0.42, 0.50), (0.31, 0.63), (0.17, 0.73), (0.10, 0.81), (0.12, 0.84),
    ]
    add_lathed_profile(bm, tl, fig_prof, segs=16, tag=0, wobble_amp=0.075, wobble_freq=8, cap_bottom=True, cap_top=True)
    # 顶冠金边星口花瓣环
    add_lathed_profile(bm, tl, [(0.11, 0.81), (0.14, 0.85), (0.07, 0.87), (0.04, 0.83)],
                       segs=10, tag=3, wobble_amp=0.12, wobble_freq=5, cap_top=True)
    # 6 条贴地盘踞抓砖根系
    for k in range(6):
        ang = k * (math.tau / 6.0) + 0.3
        pts = [
            Vector((math.cos(ang) * 0.28, math.sin(ang) * 0.28, 0.12)),
            Vector((math.cos(ang + 0.10) * 0.43, math.sin(ang + 0.10) * 0.43, 0.045)),
            Vector((math.cos(ang - 0.12) * 0.54, math.sin(ang - 0.12) * 0.54, 0.012)),
        ]
        add_lofted_tube(bm, tl, pts, [0.052, 0.036, 0.018], segs=5, tag=2)
    finish("FLORA_MechC_MotherClosed_01", bm, tl,
           {0: "#245B4C", 1: "#2E725E", 2: "#1C4439", 3: "#EBD594"},
           os.path.join(OUT_FLORA, "FLORA_MechC_MotherClosed_01.glb"), hemi_z=0.18)

    # MotherOpen: 5 片厚实反卷果皮 + 暖金发光肉质内花盘（中央平展让出通行路）
    v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
    add_lathed_profile(bm, tl, [(0.02, 0.025), (0.20, 0.032), (0.31, 0.048), (0.34, 0.030), (0.28, 0.005)],
                       segs=15, tag=2, cap_bottom=True, cap_top=True)
    for k in range(5):
        ang = k * (math.tau / 5.0)
        o_mat = Matrix.Translation((math.cos(ang) * 0.14, math.sin(ang) * 0.14, 0.028)) @ Euler((0.0, 0.08, ang), "XYZ").to_matrix().to_4x4()
        add_curved_petal(bm, tl, o_mat, length=0.36, width=0.26, arch=0.05, cup=-0.03, tip_sharpness=0.35, thick=0.048, segs_u=3, segs_v=1, tag=0)
        i_mat = Matrix.Translation((math.cos(ang) * 0.12, math.sin(ang) * 0.12, 0.052)) @ Euler((0.0, 0.06, ang), "XYZ").to_matrix().to_4x4()
        add_curved_petal(bm, tl, i_mat, length=0.29, width=0.20, arch=0.04, cup=-0.02, tip_sharpness=0.40, thick=0.024, segs_u=2, segs_v=1, tag=1)
    finish("FLORA_MechC_MotherOpen_01", bm, tl,
           {0: "#245C4D", 1: "#DFB874", 2: "#FBEEC2"},
           os.path.join(OUT_FLORA, "FLORA_MechC_MotherOpen_01.glb"), hemi_z=0.0)

    # 3/4/5 瓣弯曲茎托举饱满有机发光花粉灯笼囊（中性白供 key_id 着色）
    pal_pod = {0: "#2F5B4B", 1: "#E4ECE8", 2: "#FFFFFF"}
    for name, lobes, wobble, flare, top_h in [
        ("FLORA_MechC_Pod3_01", 3, 0.18, 1.04, 0.56),
        ("FLORA_MechC_Pod4_01", 4, 0.15, 0.98, 0.58),
        ("FLORA_MechC_Pod5_01", 5, 0.20, 1.08, 0.54),
    ]:
        v3.reset_scene(); bm = bmesh.new(); tl = bm.faces.layers.int.new("tag")
        stem_pts = [Vector((0.0, 0.0, 0.0)), Vector((0.04, -0.02, 0.12)), Vector((0.0, 0.0, 0.24))]
        add_lofted_tube(bm, tl, stem_pts, [0.036, 0.028, 0.034], segs=6, tag=0, cap_end=False)
        for k in range(3):
            ang = k * (math.tau / 3.0) + 0.3
            add_lofted_tube(bm, tl, [Vector((0.0, 0.0, 0.02)), Vector((math.cos(ang) * 0.18, math.sin(ang) * 0.18, 0.012))],
                            [0.024, 0.012], segs=4, tag=0)
        for k in range(lobes):
            ang = k * (math.tau / lobes)
            c_mat = Matrix.Translation((0.0, 0.0, 0.22)) @ Euler((0.0, -0.58, ang), "XYZ").to_matrix().to_4x4()
            add_curved_petal(bm, tl, c_mat, length=0.19, width=0.10, arch=0.035, cup=0.025,
                             tip_sharpness=0.82, thick=0.016, segs_u=2, segs_v=1, tag=0)
        pod_prof = [
            (0.05, 0.22), (0.17 * flare, 0.28), (0.24 * flare, 0.38),
            (0.20 * flare, 0.48), (0.10, top_h - 0.03), (0.03, top_h),
        ]
        add_lathed_profile(bm, tl, pod_prof, segs=max(12, lobes * 4), tag=2,
                           wobble_amp=wobble, wobble_freq=lobes, cap_bottom=True, cap_top=True)
        # 顶冠尖瓣装饰强化多瓣剪影辨识度
        for k in range(lobes):
            ang = k * (math.tau / lobes) + math.pi / lobes
            p_mat = Matrix.Translation((math.cos(ang) * 0.13, math.sin(ang) * 0.13, 0.41)) @ Euler((0.0, -0.92, ang), "XYZ").to_matrix().to_4x4()
            add_curved_petal(bm, tl, p_mat, length=0.15, width=0.095, arch=0.032, cup=0.030,
                             tip_sharpness=0.75, thick=0.016, segs_u=2, segs_v=1, tag=1)
        finish(name, bm, tl, pal_pod, os.path.join(OUT_FLORA, f"{name}.glb"), hemi_z=0.16)


if __name__ == "__main__":
    build_pink_flora()
    build_mech_b()
    build_mech_a1()
    build_mech_c()
    print("[V3 Flora v2] Done: 17 sculpted botanical/mechanic GLB assets exported.")
