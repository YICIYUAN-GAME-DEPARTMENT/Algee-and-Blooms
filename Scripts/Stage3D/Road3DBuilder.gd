class_name Road3DBuilder
extends RefCounted
## ============================================================================
## Road3DBuilder — 第 2 幕高架连续 SDF 光顺柏油路面与立体路沿石生成器
## ----------------------------------------------------------------------------
## 职责：
##   · 复用 DecorRoad 的中心线倒圆角与弧长算法，在 3D 逻辑格坐标系生成 2/4 车道折线；
##   · 烘焙整盘连续 SDF LUT（8px/格，R=距中心线距离 / G=弧长 / B=距坑洞与断崖破损退化），
##     用单一贪心地板网格渲染丝滑抗锯齿弯道虚线与洞口柏油龟裂剥落（仅 1 DrawCall）；
##   · 沿道路两侧生成立体路沿石（避开内部坑洞边缘自然断口），输出 surface_zones 供障碍分区。
## 不负责：
##   · 任何玩法规则判定或障碍摆放。
## 对外入口：compute_road_layout / build / get_shared_materials / dispose
## ============================================================================

const ROAD_SDF_SHADER := preload("res://Resources/Shaders/V3/RoadSurface3D.gdshader")

const ROAD_Y := 0.008
const CURB_HEIGHT := 0.048
const CURB_WIDTH := 0.16
const SDF_SUB := 8

var _asphalt_mat: ShaderMaterial = null
var _curb_mat: ShaderMaterial = null


## 纯数据计算 3D 道路中心线（逻辑格单位）与逐格地表分区。
static func compute_road_layout(
	floor_cells: Array[Vector2i],
	board_origin: Vector2i,
	board_size: Vector2i,
	seed_salt: int,
	special_rules: Dictionary = {}
) -> Dictionary:
	if floor_cells.is_empty():
		return {"enabled": false, "surface_zones": {}}

	var lane_count: int = 2
	if special_rules.has("road_lane_count"):
		lane_count = 4 if int(special_rules["road_lane_count"]) >= 4 else 2
	elif mini(board_size.x, board_size.y) >= 6:
		var r_lane := DecorPreset.hash_01(board_origin.x + 17, board_origin.y + 31, seed_salt ^ 0x4A2E7109)
		lane_count = 4 if r_lane < 0.42 else 2

	var lane_width: float = 1.45 if lane_count <= 2 else 1.24
	var half_width: float = float(lane_count) * 0.5 * lane_width
	var min_radius: float = 1.45 * (half_width + CURB_WIDTH)

	var shape_mode: String = str(special_rules.get("road_shape", ""))
	if shape_mode.is_empty():
		var r_shape := DecorPreset.hash_01(board_origin.x, board_origin.y, seed_salt ^ 0x51A7E201)
		if r_shape < 0.40:
			shape_mode = "straight"
		elif r_shape < 0.74:
			shape_mode = "gentle_curve"
		else:
			shape_mode = "fillet_bend"

	var ctrl_pts := _generate_control_points(board_origin, board_size, seed_salt, shape_mode, lane_count)
	var pts := DecorRoad.fillet_polyline(ctrl_pts, min_radius, 6)
	if pts.size() < 2:
		return {"enabled": false, "surface_zones": {}}
	var arc_s := DecorRoad.compute_arc_lengths(pts)

	var zones: Dictionary = {}
	for c: Vector2i in floor_cells:
		var q := _query_polyline(Vector2(float(c.x), float(c.y)), pts, arc_s)
		var d: float = float(q.x)
		if d <= half_width:
			zones[c] = "asphalt"
		elif d <= half_width + CURB_WIDTH + 0.14:
			zones[c] = "curb"
		else:
			zones[c] = "sidewalk"

	return {
		"enabled": true,
		"points": pts,
		"arc_lengths": arc_s,
		"lane_count": lane_count,
		"half_width": half_width,
		"curb_width": CURB_WIDTH,
		"shape": shape_mode,
		"surface_zones": zones,
	}


## 在 root 下挂载连续 SDF 光顺 3D 柏油路面与立体路沿石（严格裁剪在 floor_cells 内，不伸出洞口）。
func build(root: Node3D, config: Dictionary) -> Dictionary:
	dispose(root)
	if root == null:
		return {"enabled": false, "surface_zones": {}, "road_tris": 0}

	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(config.get("floor_cells", []))
	var origin: Vector2i = config.get("board_origin", Vector2i.ZERO)
	var board_size: Vector2i = config.get("board_size", Vector2i(8, 8))
	var seed_salt: int = int(config.get("seed_salt", 1))
	var special_rules: Dictionary = config.get("special_rules", {})
	var shadow_tint: Color = config.get("shadow_tint", Color("#1F2D3A"))
	var theme: Dictionary = config.get("theme", {})

	var layout := compute_road_layout(floor_cells, origin, board_size, seed_salt, special_rules)
	if not bool(layout.get("enabled", false)):
		return layout

	_ensure_materials(shadow_tint, theme)
	var pts: PackedVector2Array = layout["points"]
	var arc_s: PackedFloat32Array = layout["arc_lengths"]
	var half_w: float = float(layout["half_width"])
	var curb_w: float = float(layout["curb_width"])
	var lane_count: int = int(layout["lane_count"])

	var floor_set: Dictionary = {}
	for c: Vector2i in floor_cells:
		floor_set[c] = true

	var max_d := half_w + curb_w + 1.0
	var sdf_info := _bake_road_sdf(origin, board_size, floor_set, pts, arc_s, max_d)
	_asphalt_mat.set_shader_parameter("road_sdf_tex", sdf_info["tex"])
	_asphalt_mat.set_shader_parameter("sdf_origin_world", sdf_info["origin"])
	_asphalt_mat.set_shader_parameter("sdf_size_world", sdf_info["size"])
	_asphalt_mat.set_shader_parameter("road_max_dist", max_d)
	_asphalt_mat.set_shader_parameter("road_half_width", half_w)
	_asphalt_mat.set_shader_parameter("lane_count", lane_count)

	# 1 DrawCall 贪心地板网格承接整条连续 SDF 光顺路面
	var rects := Board3DAssembler.greedy_merge_rects(floor_cells)
	var st_road := SurfaceTool.new()
	st_road.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r: Rect2i in rects:
		_add_flat_quad(st_road, float(r.position.x) - 0.5, float(r.position.y) - 0.5,
				float(r.end.x) - 0.5, float(r.end.y) - 0.5, ROAD_Y, Color.WHITE)
	var road_tri_count := rects.size() * 2

	var road_node := MeshInstance3D.new()
	road_node.name = "RoadAsphaltMesh"
	road_node.mesh = st_road.commit()
	road_node.material_override = _asphalt_mat
	road_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(road_node)

	# 沿折线左右两侧按步长落连续分段立体路沿石（仅落在 floor_cells 内部，遇洞口自然断开）
	var curb_tri_count := _build_smooth_curbs(root, pts, arc_s, half_w, curb_w, floor_set)

	layout["road_tris"] = road_tri_count + curb_tri_count
	return layout


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_asphalt_mat, _curb_mat]:
		if m != null:
			out.append(m)
	return out


func dispose(root: Node3D) -> void:
	if root == null:
		return
	for node_name: String in ["RoadAsphaltMesh", "RoadCurbMesh"]:
		var ch := root.get_node_or_null(node_name)
		if ch != null:
			root.remove_child(ch)
			ch.queue_free()


func _ensure_materials(shadow_tint: Color, theme: Dictionary = {}) -> void:
	var noise_tex := Stage3DTextures.get_seamless_noise_texture()
	if _asphalt_mat == null:
		_asphalt_mat = ShaderMaterial.new()
		_asphalt_mat.shader = ROAD_SDF_SHADER
		_asphalt_mat.set_shader_parameter("noise_tex", noise_tex)
	_asphalt_mat.set_shader_parameter("shadow_tint", shadow_tint)
	var road_style: String = str(theme.get("road_style", "overpass"))
	var is_street := (road_style == "city_street")
	_asphalt_mat.set_shader_parameter("enable_crosswalks", is_street)
	_asphalt_mat.set_shader_parameter(
		"asphalt_color",
		Color(0.38, 0.41, 0.43, 1.0) if is_street else Color(0.35, 0.38, 0.41, 1.0)
	)
	var ext_road := Stage3DTextures.load_optional_texture(str(theme.get("road_albedo_tex_path", "")))
	_asphalt_mat.set_shader_parameter("use_albedo_tex", ext_road != null)
	if ext_road != null:
		_asphalt_mat.set_shader_parameter("albedo_tex", ext_road)
		_asphalt_mat.set_shader_parameter("uv_scale", 0.22)
		_asphalt_mat.set_shader_parameter("albedo_tex_strength", 0.78)

	if _curb_mat == null:
		_curb_mat = Stage3DMToon.make_material({
			"shadow_tint": shadow_tint,
			"receive_shadow_rate": 1.0,
			"shading_grade_rate": 0.35,
			"outline_width": Stage3DMToon.OUTLINE_SUBTLE * 0.72,
			"use_uv2_normal": false,
			"use_vertex_color": true,
		})
	else:
		Stage3DMToon.set_shade_tint(_curb_mat, shadow_tint)


func _build_smooth_curbs(
	root: Node3D,
	pts: PackedVector2Array,
	arc_s: PackedFloat32Array,
	half_w: float,
	curb_w: float,
	floor_set: Dictionary
) -> int:
	if pts.size() < 2:
		return 0
	var total_s := arc_s[arc_s.size() - 1]
	var step_s := 0.34
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tris := 0
	var curb_col := Color(0.64, 0.67, 0.66, 1.0)
	var s := 0.0
	var seg_idx := 0
	while s + step_s <= total_s:
		var sample_a := _sample_polyline_at_s(pts, arc_s, s)
		var sample_b := _sample_polyline_at_s(pts, arc_s, s + step_s * 0.94)
		var p_a: Vector2 = sample_a["pos"]
		var p_b: Vector2 = sample_b["pos"]
		var n_a: Vector2 = sample_a["right"]
		var n_b: Vector2 = sample_b["right"]
		var tint := 0.95 + float(seg_idx % 3) * 0.03
		var col := Color(curb_col.r * tint, curb_col.g * tint, curb_col.b * tint, 1.0)
		for side_sign: float in [-1.0, 1.0]:
			var in_a := p_a + n_a * (side_sign * half_w)
			var out_a := p_a + n_a * (side_sign * (half_w + curb_w))
			var in_b := p_b + n_b * (side_sign * half_w)
			var out_b := p_b + n_b * (side_sign * (half_w + curb_w))
			var mid := (in_a + out_a + in_b + out_b) * 0.25
			var cell := Vector2i(int(floor(mid.x + 0.5)), int(floor(mid.y + 0.5)))
			if not floor_set.has(cell):
				continue
			# 若路沿端点伸出洞口，直接跳过让断口利落干净
			var c_a := Vector2i(int(floor(out_a.x + 0.5)), int(floor(out_a.y + 0.5)))
			var c_b := Vector2i(int(floor(out_b.x + 0.5)), int(floor(out_b.y + 0.5)))
			if not floor_set.has(c_a) or not floor_set.has(c_b):
				continue
			_add_curb_prism(st, in_a, out_a, out_b, in_b, ROAD_Y, CURB_HEIGHT, col)
			tris += 10
		s += step_s
		seg_idx += 1

	if tris > 0:
		var mi := MeshInstance3D.new()
		mi.name = "RoadCurbMesh"
		mi.mesh = st.commit()
		mi.material_override = _curb_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		root.add_child(mi)
	return tris


static func _sample_polyline_at_s(pts: PackedVector2Array, arc_s: PackedFloat32Array, target_s: float) -> Dictionary:
	for i in range(pts.size() - 1):
		if target_s <= arc_s[i + 1] or i == pts.size() - 2:
			var span := maxf(arc_s[i + 1] - arc_s[i], 0.0001)
			var t := clampf((target_s - arc_s[i]) / span, 0.0, 1.0)
			var pos := pts[i].lerp(pts[i + 1], t)
			var dir := (pts[i + 1] - pts[i]).normalized()
			var right := Vector2(-dir.y, dir.x)
			return {"pos": pos, "right": right}
	return {"pos": pts[0], "right": Vector2.DOWN}


static func _bake_road_sdf(
	origin: Vector2i,
	board_size: Vector2i,
	floor_set: Dictionary,
	pts: PackedVector2Array,
	arc_s: PackedFloat32Array,
	max_d: float
) -> Dictionary:
	var gw := maxi(3, board_size.x + 2)
	var gh := maxi(3, board_size.y + 2)
	var ox := origin.x - 1
	var oy := origin.y - 1
	var tw := mini(gw * SDF_SUB, 176)
	var th := mini(gh * SDF_SUB, 176)
	var scale_x := float(gw) / float(tw)
	var scale_y := float(gh) / float(th)

	# 预收集非地板空洞格中心用于计算连续洞口接近度
	var void_buf := PackedFloat32Array()
	void_buf.resize(tw * th)
	for py in range(th):
		var wy := float(oy) + (float(py) + 0.5) * scale_y - 0.5
		var cy := int(floor(wy + 0.5))
		for px in range(tw):
			var wx := float(ox) + (float(px) + 0.5) * scale_x - 0.5
			var cx := int(floor(wx + 0.5))
			void_buf[py * tw + px] = 0.0 if floor_set.has(Vector2i(cx, cy)) else 1.0
	WaterTopology3D._blur_separable(void_buf, tw, th, 3)

	var img := Image.create(tw, th, false, Image.FORMAT_RGB8)
	for py in range(th):
		var wy := float(oy) + (float(py) + 0.5) * scale_y - 0.5
		for px in range(tw):
			var wx := float(ox) + (float(px) + 0.5) * scale_x - 0.5
			var q := _query_polyline(Vector2(wx, wy), pts, arc_s)
			var norm_d := clampf(q.x / maxf(max_d, 0.01), 0.0, 1.0)
			var norm_s := clampf(fposmod(q.y, 24.0) / 24.0, 0.0, 1.0)
			var hole_near := clampf(void_buf[py * tw + px] * 1.65, 0.0, 1.0)
			img.set_pixel(px, py, Color(norm_d, norm_s, hole_near, 1.0))

	return {
		"tex": ImageTexture.create_from_image(img),
		"origin": Vector2(float(ox) - 0.5, float(oy) - 0.5),
		"size": Vector2(float(gw), float(gh)),
	}


static func _generate_control_points(
	origin: Vector2i,
	board_size: Vector2i,
	seed_salt: int,
	shape_mode: String,
	lane_count: int
) -> Array[Vector2]:
	var center := Vector2(origin) + Vector2(maxi(board_size.x, 1), maxi(board_size.y, 1)) * 0.5 - Vector2(0.5, 0.5)
	var horiz: bool = board_size.x >= board_size.y
	var major_len := float(board_size.x if horiz else board_size.y)
	var minor_len := float(board_size.y if horiz else board_size.x)
	var dir := Vector2.RIGHT if horiz else Vector2.DOWN
	var perp := Vector2.DOWN if horiz else Vector2.RIGHT
	var pad := 3.5

	var lat_sign := 1.0 if DecorPreset.hash_01(board_size.x, board_size.y, seed_salt ^ 0x10293847) > 0.5 else -1.0
	var max_shift := maxf(0.45, minf(minor_len * 0.18, 1.2 if lane_count <= 2 else 0.7))
	var lat_mag := lerpf(0.35, max_shift, DecorPreset.hash_01(origin.x, board_size.y, seed_salt ^ 0x71E2D3C4))
	var lat_off := lat_sign * lat_mag

	var p_start := center - dir * (major_len * 0.5 + pad) + perp * lat_off
	var p_end := center + dir * (major_len * 0.5 + pad) + perp * lat_off
	if shape_mode == "straight":
		return [p_start, p_end]
	if shape_mode == "gentle_curve":
		var mid := center - perp * (lat_off * 0.85)
		return [p_start, mid, p_end]
	var bend := minf(minor_len * 0.22, 2.2) * (-lat_sign)
	var p1 := center - dir * (major_len * 0.18) + perp * lat_off
	var p2 := center + dir * (major_len * 0.18) + perp * bend
	var p_end_b := center + dir * (major_len * 0.5 + pad) + perp * bend
	return [p_start, p1, p2, p_end_b]


static func _query_polyline(p: Vector2, pts: PackedVector2Array, arc_s: PackedFloat32Array) -> Vector2:
	var best_d2 := 1e12
	var best_s := 0.0
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var len2 := ab.length_squared()
		var t := clampf((p - a).dot(ab) / maxf(len2, 0.00001), 0.0, 1.0)
		var proj := a + ab * t
		var d2 := p.distance_squared_to(proj)
		if d2 < best_d2:
			best_d2 = d2
			best_s = lerpf(arc_s[i], arc_s[i + 1], t)
	return Vector2(sqrt(best_d2), best_s)


static func _add_flat_quad(st: SurfaceTool, x0: float, z0: float, x1: float, z1: float, y: float, col: Color) -> void:
	var n := Vector3.UP
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(x0, z0)); st.add_vertex(Vector3(x0, y, z0))
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(x1, z0)); st.add_vertex(Vector3(x1, y, z0))
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(x1, z1)); st.add_vertex(Vector3(x1, y, z1))
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(x0, z0)); st.add_vertex(Vector3(x0, y, z0))
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(x1, z1)); st.add_vertex(Vector3(x1, y, z1))
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(x0, z1)); st.add_vertex(Vector3(x0, y, z1))


static func _add_curb_prism(
	st: SurfaceTool,
	p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2,
	y0: float, y1: float, col: Color
) -> void:
	var t0 := Vector3(p0.x, y1, p0.y)
	var t1 := Vector3(p1.x, y1, p1.y)
	var t2 := Vector3(p2.x, y1, p2.y)
	var t3 := Vector3(p3.x, y1, p3.y)
	var b0 := Vector3(p0.x, y0, p0.y)
	var b1 := Vector3(p1.x, y0, p1.y)
	var b2 := Vector3(p2.x, y0, p2.y)
	var b3 := Vector3(p3.x, y0, p3.y)
	_add_side(st, t0, t1, t2, t3, Vector3.UP, col)
	var side := col.darkened(0.14)
	var edges := [[t0, t1, b1, b0], [t1, t2, b2, b1], [t2, t3, b3, b2], [t3, t0, b0, b3]]
	for e: Array in edges:
		var ea: Vector3 = e[0]; var eb: Vector3 = e[1]; var ec: Vector3 = e[2]; var ed: Vector3 = e[3]
		var dir := eb - ea
		var out_n := Vector3(dir.z, 0.0, -dir.x)
		if out_n.length_squared() < 0.0001:
			continue
		out_n = out_n.normalized()
		# 保证外法线朝向棱柱中心外侧
		var mid := (t0 + t1 + t2 + t3) * 0.25
		var face_mid := (ea + eb) * 0.5
		if (face_mid - mid).dot(out_n) < 0.0:
			out_n = -out_n
		_add_side(st, ea, eb, ec, ed, out_n, side)


static func _add_side(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color) -> void:
	var pb := b
	var pd := d
	if (c - a).cross(pb - a).dot(n) < 0.0:
		pb = d
		pd = b
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(0, 0)); st.add_vertex(a)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(1, 0)); st.add_vertex(pb)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(1, 1)); st.add_vertex(c)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(0, 0)); st.add_vertex(a)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(1, 1)); st.add_vertex(c)
	st.set_color(col); st.set_normal(n); st.set_uv(Vector2(0, 1)); st.add_vertex(pd)
