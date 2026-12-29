class_name Board3DAssembler
extends RefCounted
## ============================================================================
## Board3DAssembler — V3 轻量化 3D 棋盘组装器（贪心合并 + 暴露边界 + MultiMesh）
## ----------------------------------------------------------------------------
## 职责：
##   · 提供逻辑格 (cx, cy) ↔ 3D 世界坐标 (cx, y, cy) 的唯一映射；
##   · 地板顶面 2D 贪心矩形合并（Greedy Meshing）生成单一 ArrayMesh（1 DrawCall）；
##   · 仅对暴露边缘与内部镂空洞口生成 3D 立面（recessed 下沉凹坑 / elevated 高架凸台）；
##   · 静态障碍与远景剪影按品类走 MultiMeshInstance3D，并挂载贴图化光雾平面；
##   · 管理相机 48° 正交 / 窄 FOV 透视自适应框景与显式资源释放。
## 不负责：
##   · 任何玩法规则判定（由 C# RuleState 唯一决定）；
##   · 2.5D 希望阵营与供氧管道（Standee25DView / UmbilicalRibbon3D）。
## 对外入口：cell_to_world / board_center_world / greedy_merge_rects / collect_exposed_edges
##           build_floor_mesh / build_shell_mesh / assemble / fit_camera / dispose
## ============================================================================

const TERRAIN_SHADER := preload("res://Resources/Shaders/V3/MToonTerrain.gdshader")
const MIST_SHADER := preload("res://Resources/Shaders/V3/AtmosMistLight.gdshader")

const RECESSED_WALL_HEIGHT := 1.35
const RECESSED_WALL_FLARE := 0.52
const RECESSED_LIP_HEIGHT := 0.14
const RECESSED_HOLE_DEPTH := 1.10
const ELEVATED_DECK_DEPTH := 0.72
const ELEVATED_PIER_BOTTOM := -4.4
const ELEVATED_PIER_STEP := 3

var _floor_mat: ShaderMaterial = null
var _prop_mat: ShaderMaterial = null
var _mist_mat: ShaderMaterial = null
var _outer_terrain := OuterTerrain3D.new()


static func cell_to_world(cell: Vector2i, y: float = 0.0) -> Vector3:
	return Vector3(float(cell.x), y, float(cell.y))


static func board_center_world(origin: Vector2i, size: Vector2i) -> Vector3:
	return Vector3(
		float(origin.x) + float(maxi(size.x, 1)) * 0.5 - 0.5,
		0.0,
		float(origin.y) + float(maxi(size.y, 1)) * 0.5 - 0.5
	)


## 2D 贪心矩形合并：把相邻共面地板格合并为尽量少的极大矩形（零底面、零内部隔墙）。
static func greedy_merge_rects(floor_cells: Array[Vector2i]) -> Array[Rect2i]:
	var rects: Array[Rect2i] = []
	if floor_cells.is_empty():
		return rects
	var cell_set: Dictionary = {}
	var min_x: int = floor_cells[0].x
	var max_x: int = floor_cells[0].x
	var min_y: int = floor_cells[0].y
	var max_y: int = floor_cells[0].y
	for c: Vector2i in floor_cells:
		cell_set[c] = true
		if c.x < min_x: min_x = c.x
		if c.x > max_x: max_x = c.x
		if c.y < min_y: min_y = c.y
		if c.y > max_y: max_y = c.y

	var visited: Dictionary = {}
	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var start := Vector2i(x, y)
			if not cell_set.has(start) or visited.has(start):
				continue
			var w := 1
			while x + w <= max_x:
				var probe := Vector2i(x + w, y)
				if not cell_set.has(probe) or visited.has(probe):
					break
				w += 1
			var h := 1
			var can_expand := true
			while y + h <= max_y and can_expand:
				for dx in range(w):
					var probe := Vector2i(x + dx, y + h)
					if not cell_set.has(probe) or visited.has(probe):
						can_expand = false
						break
				if can_expand:
					h += 1
			for dy in range(h):
				for dx in range(w):
					visited[Vector2i(x + dx, y + dy)] = true
			rects.append(Rect2i(x, y, w, h))
	return rects


## 收集并 1D 合并四方向暴露边界（自动涵盖外缘与内部镂空洞口四壁；兼容旧返回格式）。
static func collect_exposed_edges(floor_cells: Array[Vector2i]) -> Dictionary:
	var classified := classify_exposed_edges(floor_cells)
	var outer: Dictionary = classified["outer"]
	var holes: Dictionary = classified["holes"]
	return {
		"north": _merge_runs_pair(outer["north"], holes["north"]),
		"south": _merge_runs_pair(outer["south"], holes["south"]),
		"west": _merge_runs_pair(outer["west"], holes["west"]),
		"east": _merge_runs_pair(outer["east"], holes["east"]),
	}


## 按包围盒泛洪（BFS）将暴露边界精确分为 outer（棋盘外缘）与 holes（内部镂空洞口）。
static func classify_exposed_edges(floor_cells: Array[Vector2i]) -> Dictionary:
	var empty_dir := {"north": [], "south": [], "west": [], "east": []}
	if floor_cells.is_empty():
		return {"outer": empty_dir.duplicate(true), "holes": empty_dir.duplicate(true)}

	var cell_set: Dictionary = {}
	var min_x: int = floor_cells[0].x
	var max_x: int = floor_cells[0].x
	var min_y: int = floor_cells[0].y
	var max_y: int = floor_cells[0].y
	for c: Vector2i in floor_cells:
		cell_set[c] = true
		if c.x < min_x: min_x = c.x
		if c.x > max_x: max_x = c.x
		if c.y < min_y: min_y = c.y
		if c.y > max_y: max_y = c.y

	var bx0 := min_x - 1
	var bx1 := max_x + 1
	var by0 := min_y - 1
	var by1 := max_y + 1
	var outer_void: Dictionary = {}
	var queue: Array[Vector2i] = [Vector2i(bx0, by0)]
	outer_void[Vector2i(bx0, by0)] = true
	var q_head := 0
	var dirs: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
	while q_head < queue.size():
		var cur: Vector2i = queue[q_head]
		q_head += 1
		for d: Vector2i in dirs:
			var nxt: Vector2i = cur + d
			if nxt.x < bx0 or nxt.x > bx1 or nxt.y < by0 or nxt.y > by1:
				continue
			if outer_void.has(nxt) or cell_set.has(nxt):
				continue
			outer_void[nxt] = true
			queue.append(nxt)

	var o_n: Dictionary = {}
	var o_s: Dictionary = {}
	var o_w: Dictionary = {}
	var o_e: Dictionary = {}
	var h_n: Dictionary = {}
	var h_s: Dictionary = {}
	var h_w: Dictionary = {}
	var h_e: Dictionary = {}

	for c: Vector2i in floor_cells:
		var n_c := c + Vector2i.UP
		if not cell_set.has(n_c):
			_append_coord(o_n if outer_void.has(n_c) else h_n, c.y, c.x)
		var s_c := c + Vector2i.DOWN
		if not cell_set.has(s_c):
			_append_coord(o_s if outer_void.has(s_c) else h_s, c.y + 1, c.x)
		var w_c := c + Vector2i.LEFT
		if not cell_set.has(w_c):
			_append_coord(o_w if outer_void.has(w_c) else h_w, c.x, c.y)
		var e_c := c + Vector2i.RIGHT
		if not cell_set.has(e_c):
			_append_coord(o_e if outer_void.has(e_c) else h_e, c.x + 1, c.y)

	return {
		"outer": {
			"north": _merge_1d_runs(o_n),
			"south": _merge_1d_runs(o_s),
			"west": _merge_1d_runs(o_w),
			"east": _merge_1d_runs(o_e),
		},
		"holes": {
			"north": _merge_1d_runs(h_n),
			"south": _merge_1d_runs(h_s),
			"west": _merge_1d_runs(h_w),
			"east": _merge_1d_runs(h_e),
		},
	}


static func _merge_runs_pair(a: Array, b: Array) -> Array[Dictionary]:
	var bucket: Dictionary = {}
	for seg: Dictionary in a:
		var line := int(seg["line"])
		for p in range(int(seg["start"]), int(seg["end"])):
			_append_coord(bucket, line, p)
	for seg: Dictionary in b:
		var line := int(seg["line"])
		for p in range(int(seg["start"]), int(seg["end"])):
			_append_coord(bucket, line, p)
	return _merge_1d_runs(bucket)


static func _append_coord(bucket: Dictionary, line: int, pos: int) -> void:
	if not bucket.has(line):
		var arr: Array[int] = [pos]
		bucket[line] = arr
	else:
		(bucket[line] as Array[int]).append(pos)


static func _merge_1d_runs(bucket: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var lines: Array = bucket.keys()
	lines.sort()
	for line_v: Variant in lines:
		var line: int = int(line_v)
		var coords: Array[int] = bucket[line]
		coords.sort()
		var run_start: int = coords[0]
		var run_end: int = coords[0] + 1
		for i in range(1, coords.size()):
			var p: int = coords[i]
			if p == run_end:
				run_end += 1
			elif p > run_end:
				out.append({"line": line, "start": run_start, "end": run_end})
				run_start = p
				run_end = p + 1
		out.append({"line": line, "start": run_start, "end": run_end})
	return out


## 根据贪心合并后的矩形列表生成单一地板顶面 ArrayMesh（朝 +Y，共面 y=0.0）。
static func build_floor_mesh(rects: Array[Rect2i]) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var up := Vector3.UP
	for r: Rect2i in rects:
		var x0: float = float(r.position.x) - 0.5
		var x1: float = float(r.end.x) - 0.5
		var z0: float = float(r.position.y) - 0.5
		var z1: float = float(r.end.y) - 0.5
		_add_quad(
			st,
			Vector3(x0, 0.0, z0),
			Vector3(x1, 0.0, z0),
			Vector3(x1, 0.0, z1),
			Vector3(x0, 0.0, z1),
			up,
			Vector2(x0, z0),
			Vector2(x1, z1)
		)
	var mesh := st.commit()
	return mesh if mesh != null else ArrayMesh.new()


## 根据暴露边界生成 3D 立面壳体 ArrayMesh（支持 classify_exposed_edges 与旧 collect_exposed_edges）。
static func build_shell_mesh(edges: Dictionary, perspective_mode: String, massing_cells: Dictionary = {}, is_sanctuary: bool = false) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var outer: Dictionary = edges["outer"] if edges.has("outer") else edges
	var holes: Dictionary = edges["holes"] if edges.has("holes") else {"north": [], "south": [], "west": [], "east": []}

	if perspective_mode == "elevated":
		_build_elevated_shell(st, outer, holes, is_sanctuary)
		for c_v: Variant in massing_cells.keys():
			var c: Vector2i = c_v as Vector2i
			var mh: float = float(massing_cells[c])
			_add_box(st, Vector3(float(c.x), mh * 0.5, float(c.y)), Vector3(0.98, mh, 0.98))
	else:
		_build_recessed_shell(st, outer, holes)

	var mesh := st.commit()
	if mesh == null:
		return ArrayMesh.new()
	return _bake_mesh_uv2_smooth_normals(mesh, perspective_mode == "elevated")


static func _build_recessed_shell(st: SurfaceTool, _outer: Dictionary, holes: Dictionary) -> void:
	# 外缘凹坑立面与外围连续高地已交由 OuterTerrain3D 水密高度场统一生成（彻底根治异形拐角穿透与空心背面）；
	# 此处仅保留内部镂空洞口向下内嵌四壁（y <= 0.0），绝不向上凸起遮挡视野。
	_build_drop_walls(st, holes, RECESSED_HOLE_DEPTH)


static func _build_elevated_shell(st: SurfaceTool, outer: Dictionary, holes: Dictionary, is_sanctuary: bool = false) -> void:
	var d := ELEVATED_DECK_DEPTH
	_build_drop_walls(st, outer, d)
	_build_drop_walls(st, holes, d)
	var south_runs: Array = outer.get("south", [])
	for seg: Dictionary in south_runs:
		var z: float = float(seg["line"]) - 0.5
		var x0: float = float(seg["start"]) - 0.5
		var x1: float = float(seg["end"]) - 0.5
		# 顶部混凝土/石雕挑檐厚唇
		_add_box(st, Vector3((x0 + x1) * 0.5, -0.07, z + 0.04), Vector3(x1 - x0, 0.14 if not is_sanctuary else 0.18, 0.10 if not is_sanctuary else 0.14))
		var span: int = int(seg["end"]) - int(seg["start"])
		if not is_sanctuary:
			# 高架模式保留间歇裸露细钢筋条；圣殿悬桥洁净石雕无钢筋
			for k in range(span):
				if ((int(seg["start"]) + k) * 7 + int(seg["line"]) * 13) % 3 == 0:
					var rx: float = float(seg["start"]) + float(k) + 0.18
					_add_box(st, Vector3(rx, -0.44, z + 0.12), Vector3(0.035, 0.035, 0.26))
		if span == 1:
			var cx: float = float(seg["start"])
			_add_tapered_pier(st, Vector3(cx, -d, z - 0.36), 0.46, 0.30, d - ELEVATED_PIER_BOTTOM)
			_add_box(st, Vector3(cx, -d - 0.12, z - 0.36), Vector3(0.68, 0.24, 0.64))
			_add_box(st, Vector3(cx, ELEVATED_PIER_BOTTOM + 0.18, z - 0.36), Vector3(0.92, 0.36, 0.88) if not is_sanctuary else Vector3(1.04, 0.40, 0.98))
		elif span >= 2:
			var offset: int = 0
			while offset < span:
				var cx: float = float(seg["start"]) + float(offset)
				if cx + 0.35 <= x1:
					_add_tapered_pier(st, Vector3(cx, -d, z - 0.38), 0.56, 0.34, d - ELEVATED_PIER_BOTTOM)
					_add_box(st, Vector3(cx, -d - 0.14, z - 0.38), Vector3(0.84, 0.28, 0.76))
					_add_box(st, Vector3(cx, -d - 1.55, z - 0.38), Vector3(0.62, 0.18, 0.60))
					_add_box(st, Vector3(cx, ELEVATED_PIER_BOTTOM + 0.18, z - 0.38), Vector3(0.96, 0.36, 0.92) if not is_sanctuary else Vector3(1.08, 0.40, 1.02))
				offset += ELEVATED_PIER_STEP


static func _build_drop_walls(st: SurfaceTool, edge_group: Dictionary, depth: float) -> void:
	for seg: Dictionary in edge_group.get("south", []):
		var z: float = float(seg["line"]) - 0.5
		var x0: float = float(seg["start"]) - 0.5
		var x1: float = float(seg["end"]) - 0.5
		_add_quad(st, Vector3(x0, 0.0, z), Vector3(x1, 0.0, z), Vector3(x1, -depth, z), Vector3(x0, -depth, z), Vector3.BACK, Vector2(x0, 0.0), Vector2(x1, depth))
	for seg: Dictionary in edge_group.get("north", []):
		var z: float = float(seg["line"]) - 0.5
		var x0: float = float(seg["start"]) - 0.5
		var x1: float = float(seg["end"]) - 0.5
		_add_quad(st, Vector3(x1, 0.0, z), Vector3(x0, 0.0, z), Vector3(x0, -depth, z), Vector3(x1, -depth, z), Vector3.FORWARD, Vector2(x0, 0.0), Vector2(x1, depth))
	for seg: Dictionary in edge_group.get("west", []):
		var x: float = float(seg["line"]) - 0.5
		var z0: float = float(seg["start"]) - 0.5
		var z1: float = float(seg["end"]) - 0.5
		_add_quad(st, Vector3(x, 0.0, z0), Vector3(x, 0.0, z1), Vector3(x, -depth, z1), Vector3(x, -depth, z0), Vector3.LEFT, Vector2(z0, 0.0), Vector2(z1, depth))
	for seg: Dictionary in edge_group.get("east", []):
		var x: float = float(seg["line"]) - 0.5
		var z0: float = float(seg["start"]) - 0.5
		var z1: float = float(seg["end"]) - 0.5
		_add_quad(st, Vector3(x, 0.0, z1), Vector3(x, 0.0, z0), Vector3(x, -depth, z0), Vector3(x, -depth, z1), Vector3.RIGHT, Vector2(z0, 0.0), Vector2(z1, depth))


static func _add_tapered_pier(st: SurfaceTool, top_center: Vector3, top_w: float, bot_w: float, height: float) -> void:
	var ht := top_w * 0.5
	var hb := bot_w * 0.5
	var y1 := top_center.y
	var y0 := top_center.y - height
	var cx := top_center.x
	var cz := top_center.z
	var t_nw := Vector3(cx - ht, y1, cz - ht); var t_ne := Vector3(cx + ht, y1, cz - ht)
	var t_se := Vector3(cx + ht, y1, cz + ht); var t_sw := Vector3(cx - ht, y1, cz + ht)
	var b_nw := Vector3(cx - hb, y0, cz - hb); var b_ne := Vector3(cx + hb, y0, cz - hb)
	var b_se := Vector3(cx + hb, y0, cz + hb); var b_sw := Vector3(cx - hb, y0, cz + hb)
	_add_quad(st, t_sw, t_se, b_se, b_sw, Vector3.BACK, Vector2(0, 0), Vector2(1, 1))
	_add_quad(st, t_ne, t_nw, b_nw, b_ne, Vector3.FORWARD, Vector2(0, 0), Vector2(1, 1))
	_add_quad(st, t_nw, t_sw, b_sw, b_nw, Vector3.LEFT, Vector2(0, 0), Vector2(1, 1))
	_add_quad(st, t_se, t_ne, b_ne, b_se, Vector3.RIGHT, Vector2(0, 0), Vector2(1, 1))


static func _add_box(st: SurfaceTool, center: Vector3, size: Vector3) -> void:
	var h := size * 0.5
	var x0 := center.x - h.x
	var x1 := center.x + h.x
	var y0 := center.y - h.y
	var y1 := center.y + h.y
	var z0 := center.z - h.z
	var z1 := center.z + h.z
	_add_quad(st, Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3.BACK, Vector2(0, 0), Vector2(1, 1))
	_add_quad(st, Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3.FORWARD, Vector2(0, 0), Vector2(1, 1))
	_add_quad(st, Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x0, y0, z1), Vector3(x0, y0, z0), Vector3.LEFT, Vector2(0, 0), Vector2(1, 1))
	_add_quad(st, Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3.RIGHT, Vector2(0, 0), Vector2(1, 1))


static func _add_quad(
	st: SurfaceTool,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	d: Vector3,
	outward_normal: Vector3,
	uv_min: Vector2,
	uv_max: Vector2
) -> void:
	var n := outward_normal.normalized()
	var pb := b
	var pd := d
	# Godot 4 默认顺时针（CW）为正面：(c-a) × (b-a) 与外法线同向
	if (c - a).cross(pb - a).dot(n) < 0.0:
		pb = d
		pd = b
	var ua := Vector2(uv_min.x, uv_min.y)
	var ub := Vector2(uv_max.x, uv_min.y)
	var uc := Vector2(uv_max.x, uv_max.y)
	var ud := Vector2(uv_min.x, uv_max.y)
	if pb == d:
		ub = Vector2(uv_min.x, uv_max.y)
		ud = Vector2(uv_max.x, uv_min.y)

	st.set_normal(n); st.set_uv(ua); st.add_vertex(a)
	st.set_normal(n); st.set_uv(ub); st.add_vertex(pb)
	st.set_normal(n); st.set_uv(uc); st.add_vertex(c)

	st.set_normal(n); st.set_uv(ua); st.add_vertex(a)
	st.set_normal(n); st.set_uv(uc); st.add_vertex(c)
	st.set_normal(n); st.set_uv(ud); st.add_vertex(pd)


## 装配完整 3D 棋盘舞台（地板 + 暴露立面 + 障碍 MultiMesh + 深渊背景 + 光雾平面）。
func assemble(root: Node3D, config: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	dispose(root)
	if root == null:
		return {}

	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(config.get("floor_cells", []))
	var obstacle_cells: Array[Vector2i] = []
	obstacle_cells.assign(config.get("obstacle_cells", []))
	var origin: Vector2i = config.get("board_origin", Vector2i.ZERO)
	var board_size: Vector2i = config.get("board_size", Vector2i(8, 8))
	var perspective: String = str(config.get("perspective", "recessed"))
	var act_id: int = clampi(int(config.get("act_id", 2 if perspective == "elevated" else 1)), 1, 4)
	var theme: Dictionary = config.get("theme", {})
	var theme_id: String = str(theme.get("id", SceneTheme3D.default_theme_for_act(act_id)))
	var massing_cells: Dictionary = config.get("massing_cells", {})
	var seed_salt: int = int(config.get("seed_salt", 1))
	var shadow_tint: Color = config.get("shadow_tint", Color("#2A3328"))
	var floor_color: Color = config.get("floor_color", Color(0.68, 0.72, 0.62) if perspective == "recessed" else Color(0.70, 0.72, 0.73))
	var wall_color: Color = config.get("wall_color", floor_color.darkened(0.22))
	var prop_color: Color = config.get("prop_color", Color(0.42, 0.45, 0.44))
	var reduced_motion: bool = bool(config.get("reduced_motion", false))
	var mist_enabled: bool = bool(config.get("enable_mist", true))

	_ensure_materials(shadow_tint, floor_color, prop_color, reduced_motion)
	var surf_sdf := HoleFracture3D.bake_board_surface_sdf(origin, board_size, floor_cells, obstacle_cells, perspective)
	_floor_mat.set_shader_parameter("act_style", act_id)
	_floor_mat.set_shader_parameter("use_surface_sdf", true)
	_floor_mat.set_shader_parameter("surface_sdf_tex", surf_sdf["tex"])
	_floor_mat.set_shader_parameter("sdf_origin_world", surf_sdf["origin"])
	_floor_mat.set_shader_parameter("sdf_size_world", surf_sdf["size"])
	var ext_albedo := Stage3DTextures.load_optional_texture(str(theme.get("albedo_tex_path", "")))
	_floor_mat.set_shader_parameter("use_albedo_tex", ext_albedo != null)
	if ext_albedo != null:
		_floor_mat.set_shader_parameter("albedo_tex", ext_albedo)
		_floor_mat.set_shader_parameter("uv_scale", 0.25 if act_id == 4 else 0.20)

	var rects := greedy_merge_rects(floor_cells)
	var edges := classify_exposed_edges(floor_cells)
	var floor_mesh := build_floor_mesh(rects)
	var is_sanctuary := (theme_id == SceneTheme3D.THEME_CORE_SANCTUARY)
	var shell_mesh := build_shell_mesh(edges, perspective, massing_cells, is_sanctuary)

	var floor_node := MeshInstance3D.new()
	floor_node.name = "FloorMesh"
	floor_node.mesh = floor_mesh
	floor_node.material_override = _floor_mat
	floor_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(floor_node)

	if shell_mesh.get_surface_count() > 0:
		var shell_mat := _floor_mat.duplicate() as ShaderMaterial
		shell_mat.set_shader_parameter("base_color", wall_color)
		shell_mat.set_shader_parameter("grid_line_strength", 0.0)
		shell_mat.set_shader_parameter("checker_strength", 0.0)
		shell_mat.next_pass = Stage3DMToon.make_outline_pass({
			"outline_width": Stage3DMToon.OUTLINE_TERRAIN,
			"use_uv2_normal": true,
			"outline_color_mode": 0.0,
			"outline_color": Color("#1A2220"),
		})
		var shell_node := MeshInstance3D.new()
		shell_node.name = "BoundaryShellMesh"
		shell_node.mesh = shell_mesh
		shell_node.material_override = shell_mat
		shell_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		root.add_child(shell_node)

	_build_floor_edge_ink(root, edges, theme_id)

	var skip_default_obs: bool = bool(config.get("skip_default_obstacles", false))
	if not skip_default_obs and not obstacle_cells.is_empty():
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		var box := BoxMesh.new()
		box.size = Vector3(0.84, 1.0, 0.84)
		mm.mesh = box
		mm.instance_count = obstacle_cells.size()
		for i in range(obstacle_cells.size()):
			var c: Vector2i = obstacle_cells[i]
			var h_hash: int = absi((c.x * 73856093) ^ (c.y * 19349663))
			var is_tall: bool = (h_hash % 5) == 0
			var height_s: float = 1.45 if is_tall else (0.58 + float(h_hash % 3) * 0.14)
			var xf := Transform3D(Basis.from_scale(Vector3(1.0, height_s, 1.0)), cell_to_world(c, height_s * 0.5))
			mm.set_instance_transform(i, xf)
			var shade: float = 0.88 if is_tall else 0.96 + float(h_hash % 3) * 0.05
			mm.set_instance_color(i, Color(shade, shade * 1.01, shade, 1.0))
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "ObstaclesMultiMesh"
		mmi.multimesh = mm
		mmi.material_override = _prop_mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		root.add_child(mmi)

	var center := board_center_world(origin, board_size)
	if perspective == "elevated":
		_outer_terrain.build_elevated_abyss(root, origin, board_size, seed_salt, theme_id, floor_cells, shadow_tint)
	else:
		_outer_terrain.build_recessed_basin(root, {
			"act_id": act_id,
			"theme": theme,
			"massing_cells": massing_cells,
			"floor_cells": floor_cells,
			"board_origin": origin,
			"board_size": board_size,
			"shadow_tint": shadow_tint,
			"seed_salt": seed_salt,
		})
		if theme_id == SceneTheme3D.THEME_SUNKEN_METRO:
			_build_metro_platform_strip(root, edges)
		elif theme_id == SceneTheme3D.THEME_ARCHIVE_HALL:
			_build_archive_accent_trim(root, edges)

	if mist_enabled:
		var mist := MeshInstance3D.new()
		mist.name = "AtmosMistPlane"
		var mp := PlaneMesh.new()
		mp.size = Vector2(float(board_size.x) + 10.0, float(board_size.y) + 10.0)
		mist.mesh = mp
		mist.material_override = _mist_mat
		mist.position = Vector3(center.x, 1.65 if perspective == "recessed" else -1.8, center.z)
		mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mist)

	var build_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var floor_tris: int = rects.size() * 2
	var shell_tris: int = _count_mesh_tris(shell_mesh)
	return {
		"floor_rect_count": rects.size(),
		"floor_tri_count": floor_tris,
		"shell_tri_count": shell_tris,
		"obstacle_count": obstacle_cells.size(),
		"build_ms": build_ms,
	}


func update_atmosphere(reduced_motion: bool, mist_enabled: bool, root: Node3D) -> void:
	var rm := 1.0 if reduced_motion else 0.0
	if _mist_mat != null:
		_mist_mat.set_shader_parameter("reduced_motion", rm)
	if root != null:
		var mist := root.get_node_or_null("AtmosMistPlane") as Node3D
		if mist != null:
			mist.visible = mist_enabled


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_floor_mat, _prop_mat, _mist_mat]:
		if m != null:
			out.append(m)
	out.append_array(_outer_terrain.get_shared_materials())
	return out


## 按棋盘与相机距离紧缩方向光阴影盒，同时适配正交与 16° 长焦透视，保证阴影纹素全量聚焦棋盘。
static func fit_sun_shadow(sun: DirectionalLight3D, origin: Vector2i, board_size: Vector2i, cam: Camera3D = null) -> void:
	if sun == null:
		return
	var span := maxf(float(maxi(board_size.x, 1)), float(maxi(board_size.y, 1)))
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	if cam != null:
		var dist_to_center := cam.position.distance_to(board_center_world(origin, board_size))
		sun.directional_shadow_max_distance = maxf(dist_to_center + span * 0.72 + 4.0, 18.0)
	else:
		sun.directional_shadow_max_distance = clampf(span * 1.45 + 6.0, 14.0, 36.0)


## 按固定俯角（默认 48°）自适应居中框住棋盘包围盒，并预留 HUD 顶栏净空。
static func fit_camera(
	cam: Camera3D,
	origin: Vector2i,
	board_size: Vector2i,
	viewport_size: Vector2,
	use_orthographic: bool = true,
	pitch_deg: float = 48.0,
	fov_deg: float = 16.0
) -> void:
	if cam == null:
		return
	var aspect: float = maxf(viewport_size.x / maxf(viewport_size.y, 1.0), 0.5)
	var pitch_rad: float = deg_to_rad(pitch_deg)
	var center := board_center_world(origin, board_size)
	# 向北略微偏移焦点，使棋盘整体处于顶栏 HUD 下方的视觉正中
	var target := center + Vector3(0.0, 0.0, -0.45)

	var board_w := float(maxi(board_size.x, 1)) + 2.6
	var board_d := float(maxi(board_size.y, 1)) + 2.6
	var proj_h := board_d * sin(pitch_rad) + 1.8
	var ortho_size := maxf(proj_h, board_w / aspect) * 1.10

	cam.rotation_degrees = Vector3(-pitch_deg, 0.0, 0.0)
	var forward := -cam.global_transform.basis.z if cam.is_inside_tree() else Vector3(0.0, -sin(pitch_rad), -cos(pitch_rad)).normalized()
	if use_orthographic:
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = ortho_size
		# 紧包正交视锥：正交下相机远近不影响画面大小，但直接决定阴影图有效纹素密度
		var half_depth := board_d * cos(pitch_rad) * 0.5 + 3.0
		var dist := half_depth + 3.5
		cam.near = 1.5
		cam.far = dist + half_depth + 8.0
		cam.position = target - forward * dist
	else:
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = fov_deg
		var dist := (ortho_size * 0.5) / maxf(tan(deg_to_rad(fov_deg * 0.5)), 0.05)
		# 长焦透视紧缩近裁面（保留 >2.5m 前景安全余量），大幅提升阴影图有效纹素密度与深度精度
		cam.near = maxf(dist - board_d * 0.55 - 6.5, 1.5)
		cam.far = maxf(dist + board_d * 1.4 + 55.0, 140.0)
		cam.position = target - forward * dist


## 显式释放由本组装器挂载的子节点，防切关与 50 次重建泄漏。
func dispose(root: Node3D) -> void:
	_outer_terrain.dispose(root)
	if root == null:
		return
	for node_name: String in [
		"FloorMesh", "BoundaryShellMesh", "FloorEdgeInkMesh", "ObstaclesMultiMesh",
		"WaterPuddlesMesh", "MetroTrimMesh", "ArchiveTrimMesh", "AtmosMistPlane",
	]:
		var child := root.get_node_or_null(node_name)
		if child != null:
			root.remove_child(child)
			child.queue_free()


func _ensure_materials(shadow_tint: Color, floor_color: Color, prop_color: Color, reduced_motion: bool) -> void:
	var noise_tex := Stage3DTextures.get_seamless_noise_texture()
	if _floor_mat == null:
		_floor_mat = ShaderMaterial.new()
		_floor_mat.shader = TERRAIN_SHADER
		_floor_mat.set_shader_parameter("noise_tex", noise_tex)
	_floor_mat.set_shader_parameter("base_color", floor_color)
	_floor_mat.set_shader_parameter("shadow_tint", shadow_tint)

	if _prop_mat == null:
		_prop_mat = Stage3DMToon.make_material({
			"color": prop_color,
			"shadow_tint": shadow_tint,
			"receive_shadow_rate": 1.0,
			"shading_grade_rate": 0.45,
			"shading_grade_tex": Stage3DTextures.get_default_prop_struct_texture(),
			"outline_width": Stage3DMToon.OUTLINE_PROP,
			"use_uv2_normal": false,
		})
	else:
		Stage3DMToon.set_base_color(_prop_mat, prop_color)
		Stage3DMToon.set_shade_tint(_prop_mat, shadow_tint)

	if _mist_mat == null:
		_mist_mat = ShaderMaterial.new()
		_mist_mat.shader = MIST_SHADER
		_mist_mat.set_shader_parameter("noise_tex", noise_tex)
	_mist_mat.set_shader_parameter("reduced_motion", 1.0 if reduced_motion else 0.0)


func _build_metro_platform_strip(root: Node3D, edges: Dictionary) -> void:
	var outer: Dictionary = edges["outer"] if edges.has("outer") else edges
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var added := false
	for seg: Dictionary in outer.get("south", []):
		var z := float(seg["line"]) - 0.5
		var x0 := float(seg["start"]) - 0.5
		var x1 := float(seg["end"]) - 0.5
		_add_quad(
			st,
			Vector3(x0, 0.005, z - 0.14),
			Vector3(x1, 0.005, z - 0.14),
			Vector3(x1, 0.005, z - 0.02),
			Vector3(x0, 0.005, z - 0.02),
			Vector3.UP,
			Vector2(x0, 0.0),
			Vector2(x1, 1.0)
		)
		added = true
	if not added:
		return
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("#C2A94F")
	var mi := MeshInstance3D.new()
	mi.name = "MetroTrimMesh"
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


func _build_archive_accent_trim(root: Node3D, edges: Dictionary) -> void:
	var outer: Dictionary = edges["outer"] if edges.has("outer") else edges
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var added := false
	for seg: Dictionary in outer.get("north", []):
		var z := float(seg["line"]) - 0.5
		var x0 := float(seg["start"]) - 0.5
		var x1 := float(seg["end"]) - 0.5
		_add_quad(
			st,
			Vector3(x0, 0.005, z + 0.02),
			Vector3(x1, 0.005, z + 0.02),
			Vector3(x1, 0.005, z + 0.12),
			Vector3(x0, 0.005, z + 0.12),
			Vector3.UP,
			Vector2(x0, 0.0),
			Vector2(x1, 1.0)
		)
		added = true
	if not added:
		return
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("#A8BCC4")
	var mi := MeshInstance3D.new()
	mi.name = "ArchiveTrimMesh"
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


static func _count_mesh_tris(mesh: ArrayMesh) -> int:
	if mesh == null or mesh.get_surface_count() == 0:
		return 0
	var arrays := mesh.surface_get_arrays(0)
	if arrays.is_empty():
		return 0
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	@warning_ignore("integer_division")
	return verts.size() / 3


## 为运行时生成的硬边壳体网格烘焙八面体平滑法线至 UV2，确保真 MToon 超厚描边在 90° 墙角零裂口。
static func _bake_mesh_uv2_smooth_normals(mesh: ArrayMesh, add_up_at_y0: bool) -> ArrayMesh:
	if mesh == null or mesh.get_surface_count() == 0:
		return mesh
	var arrays := mesh.surface_get_arrays(0)
	if arrays.is_empty():
		return mesh
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	if verts.is_empty() or norms.size() != verts.size():
		return mesh

	var accum: Dictionary = {}
	for i in range(verts.size()):
		var v := verts[i]
		var key := Vector3i(int(roundf(v.x * 100.0)), int(roundf(v.y * 100.0)), int(roundf(v.z * 100.0)))
		var n := norms[i]
		if accum.has(key):
			accum[key] = (accum[key] as Vector3) + n
		else:
			accum[key] = n + (Vector3.UP * 0.7 if (add_up_at_y0 and absf(v.y) < 0.02) else Vector3.ZERO)

	var uv2 := PackedVector2Array()
	uv2.resize(verts.size())
	for i in range(verts.size()):
		var v := verts[i]
		var key := Vector3i(int(roundf(v.x * 100.0)), int(roundf(v.y * 100.0)), int(roundf(v.z * 100.0)))
		var sn: Vector3 = (accum[key] as Vector3)
		sn = sn.normalized() if sn.length_squared() > 0.0001 else norms[i]
		uv2[i] = _encode_oct_normal(sn)

	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out


static func _encode_oct_normal(n: Vector3) -> Vector2:
	var s := absf(n.x) + absf(n.y) + absf(n.z)
	if s < 0.00001:
		return Vector2(0.5, 0.5)
	var ox := n.x / s
	var oy := n.y / s
	if n.z < 0.0:
		var nx := (1.0 - absf(oy)) * (1.0 if ox >= 0.0 else -1.0)
		var ny := (1.0 - absf(ox)) * (1.0 if oy >= 0.0 else -1.0)
		ox = nx
		oy = ny
	return Vector2(clampf(ox * 0.5 + 0.5, 0.0, 1.0), clampf(oy * 0.5 + 0.5, 0.0, 1.0))


## 沿全部暴露地板边（外缘 + 内部洞口）绘制清晰手绘炭墨硬折边，强化地板与墙体的绘本描边层次。
func _build_floor_edge_ink(root: Node3D, edges: Dictionary, theme_id: String = "") -> void:
	var outer: Dictionary = edges["outer"] if edges.has("outer") else edges
	var holes: Dictionary = edges["holes"] if edges.has("holes") else {"north": [], "south": [], "west": [], "east": []}
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := 0.072 if theme_id == SceneTheme3D.THEME_CITY_STREET else 0.056
	var y := 0.0045
	var added := false
	for group: Dictionary in [outer, holes]:
		for seg: Dictionary in group.get("north", []):
			var z := float(seg["line"]) - 0.5
			var x0 := float(seg["start"]) - 0.5 - w * 0.5
			var x1 := float(seg["end"]) - 0.5 + w * 0.5
			_add_quad(st, Vector3(x0, y, z - w * 0.35), Vector3(x1, y, z - w * 0.35), Vector3(x1, y, z + w * 0.65), Vector3(x0, y, z + w * 0.65), Vector3.UP, Vector2.ZERO, Vector2.ONE)
			added = true
		for seg: Dictionary in group.get("south", []):
			var z := float(seg["line"]) - 0.5
			var x0 := float(seg["start"]) - 0.5 - w * 0.5
			var x1 := float(seg["end"]) - 0.5 + w * 0.5
			_add_quad(st, Vector3(x0, y, z - w * 0.65), Vector3(x1, y, z - w * 0.65), Vector3(x1, y, z + w * 0.35), Vector3(x0, y, z + w * 0.35), Vector3.UP, Vector2.ZERO, Vector2.ONE)
			added = true
		for seg: Dictionary in group.get("west", []):
			var x := float(seg["line"]) - 0.5
			var z0 := float(seg["start"]) - 0.5 - w * 0.5
			var z1 := float(seg["end"]) - 0.5 + w * 0.5
			_add_quad(st, Vector3(x - w * 0.35, y, z0), Vector3(x + w * 0.65, y, z0), Vector3(x + w * 0.65, y, z1), Vector3(x - w * 0.35, y, z1), Vector3.UP, Vector2.ZERO, Vector2.ONE)
			added = true
		for seg: Dictionary in group.get("east", []):
			var x := float(seg["line"]) - 0.5
			var z0 := float(seg["start"]) - 0.5 - w * 0.5
			var z1 := float(seg["end"]) - 0.5 + w * 0.5
			_add_quad(st, Vector3(x - w * 0.65, y, z0), Vector3(x + w * 0.35, y, z0), Vector3(x + w * 0.35, y, z1), Vector3(x - w * 0.65, y, z1), Vector3.UP, Vector2.ZERO, Vector2.ONE)
			added = true
	if not added:
		return
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color("#1A2220")
	var mi := MeshInstance3D.new()
	mi.name = "FloorEdgeInkMesh"
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
