"""
blender_export_v3.py — 《阿吉与花海》V3 低模标准化处理与 .glb 导出工具（适配 Blender 4.2+ / 5.3+）

功能：
  1. 统一度量与接地：底座严格 Z=0（导出 glTF Y-Up 后为 Y=0），1 单位 = 1 游戏逻辑格；
  2. 植物类（mode="flora"）：重算圆润半球自定义顶点法线，实现绘本整团饱满明暗；
  3. 硬边无机类（mode="hard"）：计算按顶点平均平滑法线并八面体编码写入 UV2（与 MToonOutline.gdshader 对称），
     消除 90° 硬棱角描边断线裂口；
  4. 自动生成盒状 UV0（供 MToonProp 三通道结构图采样）与线性顶点色 COLOR_0；
  5. 导出精简 .glb（不嵌冗余灯光、相机与外部材质）。
"""

import math
import os
import bpy
import bmesh
from mathutils import Vector


def srgb_to_linear(c: float) -> float:
    c = max(0.0, min(1.0, float(c)))
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4


def hex_to_linear_rgba(hex_str: str, shade: float = 1.0) -> tuple:
    h = hex_str.lstrip("#")
    r = int(h[0:2], 16) / 255.0 * shade
    g = int(h[2:4], 16) / 255.0 * shade
    b = int(h[4:6], 16) / 255.0 * shade
    return (srgb_to_linear(r), srgb_to_linear(g), srgb_to_linear(b), 1.0)


def reset_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def create_object_from_bmesh(name: str, bm: bmesh.types.BMesh):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    return obj


def ground_object_z0(obj) -> None:
    mesh = obj.data
    if not mesh.vertices:
        return
    min_z = min(v.co.z for v in mesh.vertices)
    if abs(min_z) > 1e-6:
        for v in mesh.vertices:
            v.co.z -= min_z
        mesh.update()


def generate_box_uv0(obj, scale: float = 1.0) -> None:
    mesh = obj.data
    while len(mesh.uv_layers) > 0:
        mesh.uv_layers.remove(mesh.uv_layers[0])
    uv_layer = mesh.uv_layers.new(name="UVMap")
    mesh.uv_layers.active = uv_layer
    if not mesh.vertices:
        return
    min_x = min(v.co.x for v in mesh.vertices)
    max_x = max(v.co.x for v in mesh.vertices)
    min_y = min(v.co.y for v in mesh.vertices)
    max_y = max(v.co.y for v in mesh.vertices)
    min_z = min(v.co.z for v in mesh.vertices)
    max_z = max(v.co.z for v in mesh.vertices)
    dx = max(max_x - min_x, 0.01)
    dy = max(max_y - min_y, 0.01)
    dz = max(max_z - min_z, 0.01)

    for poly in mesh.polygons:
        n = poly.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for li in poly.loop_indices:
            co = mesh.vertices[mesh.loops[li].vertex_index].co
            if az >= ax and az >= ay:
                u = (co.x - min_x) / dx
                v = (co.y - min_y) / dy
            elif ax >= ay:
                u = (co.y - min_y) / dy
                v = (co.z - min_z) / dz
            else:
                u = (co.x - min_x) / dx
                v = (co.z - min_z) / dz
            # glTF 导出会翻转 V，保持底部 V 较小对应接地渐变 B 通道
            uv_layer.data[li].uv = (max(0.0, min(1.0, u * scale)), max(0.0, min(1.0, v * scale)))


def _encode_oct_normal_gltf(n_blender: Vector) -> tuple:
    # Blender Z-up (x, y, z) -> glTF/Godot Y-up (x, z, -y)
    gx, gy, gz = n_blender.x, n_blender.z, -n_blender.y
    s = abs(gx) + abs(gy) + abs(gz)
    if s < 1e-6:
        return (0.5, 0.5)
    ox, oy = gx / s, gy / s
    if gz < 0.0:
        nx = (1.0 - abs(oy)) * (1.0 if ox >= 0.0 else -1.0)
        ny = (1.0 - abs(ox)) * (1.0 if oy >= 0.0 else -1.0)
        ox, oy = nx, ny
    u = ox * 0.5 + 0.5
    v_godot = oy * 0.5 + 0.5
    # glTF 导出器将 Blender UV.y 翻转为 1 - v，故此处写 1 - v_godot 以在 Godot 端精确还原 v_godot
    return (max(0.0, min(1.0, u)), max(0.0, min(1.0, 1.0 - v_godot)))


def bake_smooth_normals_to_uv2(obj) -> None:
    mesh = obj.data
    if not mesh.uv_layers:
        generate_box_uv0(obj)
    uv2 = mesh.uv_layers.new(name="UV2")

    # 按空间坐标聚类累加面法线，处理硬边拆点顶点以获得完全连续的描边外扩方向
    accum = {}
    for poly in mesh.polygons:
        area = max(poly.area, 1e-6)
        wn = poly.normal * area
        for li in poly.loop_indices:
            co = mesh.vertices[mesh.loops[li].vertex_index].co
            key = (round(co.x, 4), round(co.y, 4), round(co.z, 4))
            if key in accum:
                accum[key] += wn
            else:
                accum[key] = wn.copy()

    for poly in mesh.polygons:
        for li in poly.loop_indices:
            co = mesh.vertices[mesh.loops[li].vertex_index].co
            key = (round(co.x, 4), round(co.y, 4), round(co.z, 4))
            n = accum.get(key, Vector((0.0, 0.0, 1.0)))
            if n.length < 1e-6:
                n = Vector((0.0, 0.0, 1.0))
            else:
                n = n.normalized()
            uv2.data[li].uv = _encode_oct_normal_gltf(n)


def apply_hemisphere_normals(obj, center_z: float = 0.05, up_bias: float = 0.35) -> None:
    mesh = obj.data
    v_normals = []
    center = Vector((0.0, 0.0, center_z))
    for v in mesh.vertices:
        d = v.co - center
        if d.length < 1e-5:
            d = Vector((0.0, 0.0, 1.0))
        else:
            d.normalize()
        d = (d + Vector((0.0, 0.0, up_bias))).normalized()
        v_normals.append(d)
    mesh.normals_split_custom_set_from_vertices(v_normals)


def assign_face_colors(obj, face_color_fn) -> None:
    mesh = obj.data
    if "Color" in mesh.color_attributes:
        mesh.color_attributes.remove(mesh.color_attributes["Color"])
    col_attr = mesh.color_attributes.new(name="Color", type="FLOAT_COLOR", domain="CORNER")
    for poly in mesh.polygons:
        rgba = face_color_fn(poly, mesh)
        for li in poly.loop_indices:
            col_attr.data[li].color = rgba


def bake_geometric_ao_and_edge_wear(obj, mode: str = "hard") -> None:
    """在顶点色 COLOR_0 上烘焙接地接触 AO、凸棱干扫高光与凹缝压暗，让纯色模型具备手绘体积感。"""
    mesh = obj.data
    if "Color" not in mesh.color_attributes or not mesh.vertices:
        return
    col_attr = mesh.color_attributes["Color"]

    bm = bmesh.new()
    bm.from_mesh(mesh)
    bm.verts.ensure_lookup_table()
    bm.edges.ensure_lookup_table()

    # 统计每个顶点的平均凸/凹二面角，模拟手绘干扫高光与凹槽 AO
    v_curv = [0.0] * len(bm.verts)
    for v in bm.verts:
        acc = 0.0
        cnt = 0
        for e in v.link_edges:
            if len(e.link_faces) == 2:
                try:
                    ang = e.calc_face_angle_signed(0.0)
                    acc += ang
                    cnt += 1
                except ValueError:
                    pass
        if cnt > 0:
            v_curv[v.index] = acc / cnt
    bm.free()

    contact_h = 0.18 if mode == "hard" else 0.12
    contact_str = 0.22 if mode == "hard" else 0.12

    for poly in mesh.polygons:
        nz = poly.normal.z
        sky_mul = 1.0 + max(-0.10, min(0.06, nz * 0.08))
        for li in poly.loop_indices:
            vi = mesh.loops[li].vertex_index
            co = mesh.vertices[vi].co
            # 1. 接地接触阴影（z 贴近 0 柔和压暗，消除飘浮感；负 Z 垂藤安全钳制）
            g_ratio = max(0.0, min(1.0, max(0.0, co.z) / max(contact_h, 0.01)))
            contact_mul = (1.0 - contact_str) + contact_str * (g_ratio ** 0.75)

            # 2. 凸棱微提亮 + 凹缝微压暗（仅对硬边建筑/石块施加较强干扫）
            curv = v_curv[vi] if vi < len(v_curv) else 0.0
            wear_mul = 1.0
            if mode == "hard":
                if curv > 0.35:
                    wear_mul = 1.0 + min(0.08, (curv - 0.35) * 0.08)
                elif curv < -0.20:
                    wear_mul = 1.0 - min(0.14, (-curv - 0.20) * 0.14)

            mul = max(0.68, min(1.14, contact_mul * wear_mul * sky_mul))
            c = col_attr.data[li].color
            col_attr.data[li].color = (
                max(0.0, min(1.0, c[0] * mul)),
                max(0.0, min(1.0, c[1] * mul)),
                max(0.0, min(1.0, c[2] * mul)),
                c[3],
            )


def export_glb(obj, out_path: str, mode: str = "hard", hemi_center_z: float = 0.05, ground_z0: bool = True) -> None:
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    if ground_z0:
        ground_object_z0(obj)
    bake_geometric_ao_and_edge_wear(obj, mode=mode)
    generate_box_uv0(obj)
    if mode == "flora":
        apply_hemisphere_normals(obj, center_z=hemi_center_z)
        bake_smooth_normals_to_uv2(obj)
    else:
        bake_smooth_normals_to_uv2(obj)

    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj

    rna_props = bpy.ops.export_scene.gltf.get_rna_type().properties
    kwargs = {
        "filepath": out_path,
        "export_format": "GLB",
        "use_selection": True,
        "export_yup": True,
        "export_normals": True,
        "export_materials": "NONE",
    }
    if "export_vertex_color" in rna_props:
        kwargs["export_vertex_color"] = "ACTIVE"
    if "export_attributes" in rna_props:
        kwargs["export_attributes"] = True
    if "export_texcoords" in rna_props:
        kwargs["export_texcoords"] = True

    bpy.ops.export_scene.gltf(**kwargs)
    tri_count = len(obj.data.polygons)
    warn = " [WARN > 650!]" if tri_count > 650 else ""
    print(f"[V3 Export] {os.path.basename(out_path)} | mode={mode} | tris={tri_count}{warn}")
