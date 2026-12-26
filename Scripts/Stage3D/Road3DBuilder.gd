class_name Road3DBuilder
extends RefCounted
## ============================================================================
## Road3DBuilder — 第 2 幕高架静态 3D 柏油路面与立体路沿石生成器
## ----------------------------------------------------------------------------
## 职责：
##   · 复用 DecorRoad 的中心线倒圆角与弧长算法，在 3D 逻辑格坐标系生成 2/4 车道折线；
##   · 严格按 floor_cells 裁剪生成静态贴面 3D 柏油网格（含褪色中心虚线）与立体路沿石，
##     仅占 1-2 次 DrawCall，彻底替代 V2 每像素 23 段道路循环；
##   · 输出地表分区 surface_zones（asphalt / curb / sidewalk）供 Props3DView 障碍分区。
## 不负责：
##   · 任何玩法规则判定或障碍摆放。
## 对外入口：compute_road_layout / build / get_shared_materials / dispose
## ============================================================================

const TERRAIN_SHADER := preload("res://Resources/Shaders/V3/MToonTerrain.gdshader")
const PROP_SHADER := preload("res://Resources/Shaders/V3/MToonProp.gdshader")

const ROAD_Y := 0.008
const CURB_HEIGHT := 0.044
const CURB_WIDTH := 0.16
const SUBDIV := 4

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


## 在 root 下挂载静态 3D 柏油路面与立体路沿石（严格裁剪在 floor_cells 内，不伸出洞口）。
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

	var layout := compute_road_layout(floor_cells, origin, board_size, seed_salt, special_rules)
	if not bool(layout.get("enabled", false)):
		return layout

	_ensure_materials(shadow_tint)
	var pts: PackedVector2Array = layout["points"]
	var arc_s: PackedFloat32Array = layout["arc_lengths"]
	var half_w: float = float(layout["half_width"])
	var curb_w: float = float(layout["curb_width"])
	var lane_count: int = int(layout["lane_count"])

	var st_road := SurfaceTool.new()
	st_road.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_curb := SurfaceTool.new()
	st_curb.begin(Mesh.PRIMITIVE_TRIANGLES)

	var asphalt_col := Color(0.36, 0.39, 0.42, 1.0)
	var dash_col := Color(0.76, 0.72, 0.56, 1.0)
	var edge_line_col := Color(0.68, 0.69, 0.68, 1.0)
	var curb_col := Color(0.62, 0.65, 0.65, 1.0)

	var road_tri_count := 0
	var curb_tri_count := 0
	var outer_margin := half_w + curb_w + 0.78
	var inner_safe := half_w - 0.76

	for c: Vector2i in floor_cells:
		var cx := float(c.x)
		var cz := float(c.y)
		var qc := _query_polyline(Vector2(cx, cz), pts, arc_s)
		var dc := qc.x
		if dc > outer_margin:
			continue
		# 完全在沥青内部且远离中心虚线的整格直接 1 矩形合并，压低面数
		if dc < inner_safe and dc > 0.78 and lane_count <= 2:
			_add_flat_quad(st_road, cx - 0.5, cz - 0.5, cx + 0.5, cz + 0.5, ROAD_Y, asphalt_col)
			road_tri_count += 2
			continue

		var step := 1.0 / float(SUBDIV)
		for sy in range(SUBDIV):
			var z0 := cz - 0.5 + float(sy) * step
			var z1 := z0 + step
			var zm := (z0 + z1) * 0.5
			for sx in range(SUBDIV):
				var x0 := cx - 0.5 + float(sx) * step
				var x1 := x0 + step
				var xm := (x0 + x1) * 0.5
				var q := _query_polyline(Vector2(xm, zm), pts, arc_s)
				var d := q.x
				var s := q.y
				if d <= half_w:
					var col := asphalt_col
					var in_dash := fposmod(s, 1.40) < 0.72
					if d <= 0.085 and in_dash:
						col = dash_col
					elif lane_count >= 4 and absf(d - half_w * 0.5) <= 0.06 and in_dash:
						col = edge_line_col
					elif d >= half_w - 0.08:
						col = edge_line_col
					_add_flat_quad(st_road, x0, z0, x1, z1, ROAD_Y, col)
					road_tri_count += 2
				elif d <= half_w + curb_w:
					_add_curb_box(st_curb, x0, z0, x1, z1, ROAD_Y, CURB_HEIGHT, curb_col)
					curb_tri_count += 10

	if road_tri_count > 0:
		var road_mesh := st_road.commit()
		var road_node := MeshInstance3D.new()
		road_node.name = "RoadAsphaltMesh"
		road_node.mesh = road_mesh
		road_node.material_override = _asphalt_mat
		road_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(road_node)

	if curb_tri_count > 0:
		var curb_mesh := st_curb.commit()
		var curb_node := MeshInstance3D.new()
		curb_node.name = "RoadCurbMesh"
		curb_node.mesh = curb_mesh
		curb_node.material_override = _curb_mat
		curb_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		root.add_child(curb_node)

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


func _ensure_materials(shadow_tint: Color) -> void:
	var noise_tex := Stage3DTextures.get_seamless_noise_texture()
	if _asphalt_mat == null:
		_asphalt_mat = ShaderMaterial.new()
		_asphalt_mat.shader = TERRAIN_SHADER
		_asphalt_mat.set_shader_parameter("noise_tex", noise_tex)
		_asphalt_mat.set_shader_parameter("base_color", Color.WHITE)
		_asphalt_mat.set_shader_parameter("use_vertex_color", true)
		_asphalt_mat.set_shader_parameter("grid_line_strength", 0.05)
		_asphalt_mat.set_shader_parameter("grid_line_color", Color(0.20, 0.23, 0.25))
		_asphalt_mat.set_shader_parameter("wash_strength", 0.06)
	_asphalt_mat.set_shader_parameter("shadow_tint", shadow_tint)

	if _curb_mat == null:
		_curb_mat = ShaderMaterial.new()
		_curb_mat.shader = PROP_SHADER
		_curb_mat.set_shader_parameter("base_color", Color.WHITE)
		_curb_mat.set_shader_parameter("struct_tex", Stage3DTextures.get_default_prop_struct_texture())
		_curb_mat.set_shader_parameter("noise_tex", noise_tex)
		_curb_mat.set_shader_parameter("use_vertex_color", true)
	_curb_mat.set_shader_parameter("shadow_tint", shadow_tint)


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


## 返回 Vector2(到折线最短距离, 对应累计弧长)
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


static func _add_curb_box(st: SurfaceTool, x0: float, z0: float, x1: float, z1: float, y0: float, y1: float, col: Color) -> void:
	_add_flat_quad(st, x0, z0, x1, z1, y1, col)
	var side := col.darkened(0.14)
	# 四个立面（朝外 CW）
	_add_side(st, Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3.BACK, side)
	_add_side(st, Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3.FORWARD, side)
	_add_side(st, Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x0, y0, z1), Vector3(x0, y0, z0), Vector3.LEFT, side)
	_add_side(st, Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3.RIGHT, side)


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
