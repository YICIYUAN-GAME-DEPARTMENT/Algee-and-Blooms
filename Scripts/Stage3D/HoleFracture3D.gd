class_name HoleFracture3D
extends RefCounted
## ============================================================================
## HoleFracture3D — 3D 坑洞/断崖破坏性退化、4 幕坑底立体废墟与墙体浮雕系统
## ----------------------------------------------------------------------------
## 职责：
##   · 烘焙整盘地表 SDF 贴图（R=距暴露边/墙 / G=距障碍聚苔 / B=距坑洞与断崖破损退化）；
##   · 沿内部坑洞与高架外缘生成锯齿碎裂混凝土檐口、弯曲裸露锈蚀钢筋、悬垂树根/断缆；
##   · 在内部坑洞深处（y=-1.0..-1.4）按分幕装配 48° 可直视的立体洞底深景：
##     Act 1 盘结树根穴 | Act 2 巨型下水道管+碎桥板 | Act 3 废弃铁轨枕木 | Act 4 地下电缆桥架；
##   · 为各幕外墙立面补充 3D 雕刻肋条/岩块/地铁柱/洁净壁柱（全合批 2 DrawCall）。
## 不负责：
##   · 任何可走/障碍玩法规则判定。
## 对外入口：bake_board_surface_sdf / collect_interior_hole_cells / build / get_shared_materials / dispose
## ============================================================================

var _rim_mat: ShaderMaterial = null
var _pit_mat: ShaderMaterial = null
var _container: Node3D = null
var _fracture_edge_count := 0
var _pit_cell_count := 0


## 烘焙整盘地表 SDF（8px/格，R=距暴露边界 / G=障碍墙根权重 / B=坑洞与高架崖边破损强度）。
static func bake_board_surface_sdf(
	origin: Vector2i,
	board_size: Vector2i,
	floor_cells: Array[Vector2i],
	obstacle_cells: Array[Vector2i],
	perspective: String
) -> Dictionary:
	var gw := maxi(3, board_size.x + 2)
	var gh := maxi(3, board_size.y + 2)
	var ox := origin.x - 1
	var oy := origin.y - 1
	var tw := mini(gw * 8, 176)
	var th := mini(gh * 8, 176)
	var sx := float(gw) / float(tw)
	var sy := float(gh) / float(th)

	var floor_set: Dictionary = {}
	for c: Vector2i in floor_cells:
		floor_set[c] = true
	var obs_set: Dictionary = {}
	for oc: Vector2i in obstacle_cells:
		obs_set[oc] = true
	var hole_cells := collect_interior_hole_cells(floor_cells)
	var hole_set: Dictionary = {}
	for hc: Vector2i in hole_cells:
		hole_set[hc] = true

	var edge_buf := PackedFloat32Array()
	var moss_buf := PackedFloat32Array()
	var hole_buf := PackedFloat32Array()
	edge_buf.resize(tw * th)
	moss_buf.resize(tw * th)
	hole_buf.resize(tw * th)

	for py in range(th):
		var wy := float(oy) + (float(py) + 0.5) * sy - 0.5
		var cy := int(floor(wy + 0.5))
		for px in range(tw):
			var wx := float(ox) + (float(px) + 0.5) * sx - 0.5
			var cx := int(floor(wx + 0.5))
			var c := Vector2i(cx, cy)
			var idx := py * tw + px
			var in_floor := floor_set.has(c)
			edge_buf[idx] = 1.0 if in_floor else 0.0
			moss_buf[idx] = 1.0 if (obs_set.has(c) or not in_floor) else 0.0
			var is_fracture_void := hole_set.has(c) or (perspective == "elevated" and not in_floor)
			hole_buf[idx] = 1.0 if is_fracture_void else 0.0

	WaterTopology3D._blur_separable(edge_buf, tw, th, 2)
	WaterTopology3D._blur_separable(moss_buf, tw, th, 3)
	WaterTopology3D._blur_separable(hole_buf, tw, th, 3)

	var img := Image.create(tw, th, false, Image.FORMAT_RGB8)
	for py in range(th):
		for px in range(tw):
			var idx := py * tw + px
			img.set_pixel(px, py, Color(
				clampf(edge_buf[idx], 0.0, 1.0),
				clampf(moss_buf[idx] * 1.35, 0.0, 1.0),
				clampf(hole_buf[idx] * 1.75, 0.0, 1.0),
				1.0
			))
	return {
		"tex": ImageTexture.create_from_image(img),
		"origin": Vector2(float(ox) - 0.5, float(oy) - 0.5),
		"size": Vector2(float(gw), float(gh)),
	}


## 按包围盒外泛洪提取所有被地板包围的内部镂空洞口格（稳定确定性排序）。
static func collect_interior_hole_cells(floor_cells: Array[Vector2i]) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if floor_cells.is_empty():
		return out
	var cell_set: Dictionary = {}
	var min_x: int = floor_cells[0].x
	var max_x: int = floor_cells[0].x
	var min_y: int = floor_cells[0].y
	var max_y: int = floor_cells[0].y
	for c: Vector2i in floor_cells:
		cell_set[c] = true
		min_x = mini(min_x, c.x); max_x = maxi(max_x, c.x)
		min_y = mini(min_y, c.y); max_y = maxi(max_y, c.y)

	var bx0 := min_x - 1; var bx1 := max_x + 1
	var by0 := min_y - 1; var by1 := max_y + 1
	var outer_void: Dictionary = {}
	var q: Array[Vector2i] = [Vector2i(bx0, by0)]
	outer_void[Vector2i(bx0, by0)] = true
	var head := 0
	while head < q.size():
		var cur := q[head]
		head += 1
		for d: Vector2i in DecorPreset.CARDINAL_DIRS:
			var nxt := cur + d
			if nxt.x < bx0 or nxt.x > bx1 or nxt.y < by0 or nxt.y > by1:
				continue
			if outer_void.has(nxt) or cell_set.has(nxt):
				continue
			outer_void[nxt] = true
			q.append(nxt)

	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var c := Vector2i(x, y)
			if not cell_set.has(c) and not outer_void.has(c):
				out.append(c)
	return out


## 装配破损边缘、裸露钢筋、墙体雕刻肋条与 4 幕立体洞底深景（仅 2 DrawCall）。
func build(root: Node3D, config: Dictionary) -> Dictionary:
	dispose(root)
	if root == null:
		return {"fracture_edges": 0, "pit_cells": 0}

	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(config.get("floor_cells", []))
	if floor_cells.is_empty():
		return {"fracture_edges": 0, "pit_cells": 0}

	var act_id: int = clampi(int(config.get("act_id", 2)), 1, 4)
	var theme: Dictionary = config.get("theme", {})
	var pit_style: String = str(theme.get("pit_style", ""))
	var perspective: String = str(config.get("perspective", "elevated" if act_id == 2 else "recessed"))
	var shadow_tint: Color = config.get("shadow_tint", Color("#1F2D3A"))
	var seed_salt: int = int(config.get("seed_salt", 1))

	_ensure_materials(shadow_tint)
	_container = Node3D.new()
	_container.name = "HoleFractureContainer"
	root.add_child(_container)

	var edges := Board3DAssembler.classify_exposed_edges(floor_cells)
	var hole_cells := collect_interior_hole_cells(floor_cells)
	_pit_cell_count = hole_cells.size()

	# 1. 破损檐口 + 裸露钢筋 + 墙体立体雕刻浮雕（合批 1 DrawCall + MToon 硬描边）
	var st_rim := SurfaceTool.new()
	st_rim.begin(Mesh.PRIMITIVE_TRIANGLES)
	_fracture_edge_count = _append_fracture_lips_and_rebar(st_rim, edges, act_id, perspective, seed_salt)
	_append_wall_sculpt_reliefs(st_rim, edges, act_id, perspective, seed_salt)
	var rim_mesh := st_rim.commit()
	if rim_mesh != null and rim_mesh.get_surface_count() > 0:
		var smooth_rim := Board3DAssembler._bake_mesh_uv2_smooth_normals(rim_mesh, false)
		var rim_node := MeshInstance3D.new()
		rim_node.name = "HoleFractureRimMesh"
		rim_node.mesh = smooth_rim
		rim_node.material_override = _rim_mat
		rim_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_container.add_child(rim_node)

	# 2. 内部坑洞立体洞底深景（合批 1 DrawCall，支持 8 子场景专属洞底语义）
	if not hole_cells.is_empty():
		var st_pit := SurfaceTool.new()
		st_pit.begin(Mesh.PRIMITIVE_TRIANGLES)
		_append_pit_interiors(st_pit, hole_cells, act_id, seed_salt, pit_style)
		var pit_mesh := st_pit.commit()
		if pit_mesh != null and pit_mesh.get_surface_count() > 0:
			var pit_node := MeshInstance3D.new()
			pit_node.name = "PitInteriorsMesh"
			pit_node.mesh = pit_mesh
			pit_node.material_override = _pit_mat
			pit_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_container.add_child(pit_node)

	return {
		"fracture_edges": _fracture_edge_count,
		"pit_cells": _pit_cell_count,
	}


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_rim_mat, _pit_mat]:
		if m != null:
			out.append(m)
	return out


func dispose(root: Node3D = null) -> void:
	_fracture_edge_count = 0
	_pit_cell_count = 0
	if _container != null and is_instance_valid(_container):
		if _container.get_parent() != null:
			_container.get_parent().remove_child(_container)
		_container.queue_free()
	_container = null
	if root != null:
		var old := root.get_node_or_null("HoleFractureContainer")
		if old != null:
			root.remove_child(old)
			old.queue_free()


func _ensure_materials(shadow_tint: Color) -> void:
	if _rim_mat == null:
		_rim_mat = Stage3DMToon.make_material({
			"shadow_tint": shadow_tint,
			"receive_shadow_rate": 0.65,
			"shading_grade_rate": 0.40,
			"outline_width": Stage3DMToon.OUTLINE_SUBTLE * 0.85,
			"use_uv2_normal": true,
			"use_vertex_color": true,
			"use_dither": false,
		})
	else:
		Stage3DMToon.set_shade_tint(_rim_mat, shadow_tint)

	if _pit_mat == null:
		_pit_mat = Stage3DMToon.make_material({
			"shadow_tint": shadow_tint,
			"receive_shadow_rate": 0.35,
			"shading_grade_rate": 0.50,
			"outline_width": 0.0,
			"use_uv2_normal": false,
			"use_vertex_color": true,
			"use_dither": false,
		})
	else:
		Stage3DMToon.set_shade_tint(_pit_mat, shadow_tint)


## 沿洞口边与高架外缘生成不规则锯齿塌陷檐口与弯曲裸露钢筋/垂挂根须。
func _append_fracture_lips_and_rebar(
	st: SurfaceTool,
	edges: Dictionary,
	act_id: int,
	perspective: String,
	seed_salt: int
) -> int:
	var groups: Array[Dictionary] = [edges["holes"]]
	if perspective == "elevated":
		groups.append(edges["outer"])

	var lip_col := _lip_color_for_act(act_id)
	var rebar_col := Color("#6E4638") if act_id in [2, 3] else (Color("#4B3C2E") if act_id == 1 else Color("#4C6672"))
	var count := 0

	var dir_idx := 0
	for grp: Dictionary in groups:
		for dir_name: String in ["north", "south", "west", "east"]:
			dir_idx += 1
			var out_dir := _dir_vec_for_edge(dir_name)
			var along_dir := Vector3(1.0, 0.0, 0.0) if (dir_name == "north" or dir_name == "south") else Vector3(0.0, 0.0, 1.0)
			for seg: Dictionary in grp.get(dir_name, []):
				var line := int(seg["line"])
				var start_p := int(seg["start"])
				var end_p := int(seg["end"])
				for p in range(start_p, end_p):
					var h := DecorPreset.hash_01(line * 13 + p * 3 + dir_idx * 19, p * 7 + act_id * 11, seed_salt ^ 0xF104)
					var base_pos := _edge_unit_mid(dir_name, line, p)
					# 1. 不规则折裂悬挑碎块（交替大小，破坏工整直线；每洞至少保底生成）
					if h < 0.80 or (count == 0 and p == start_p):
						var w := 0.34 + DecorPreset.hash_01(p, line, seed_salt ^ 0x1122) * 0.36
						var depth := 0.09 + DecorPreset.hash_01(p + 3, line, seed_salt ^ 0x3344) * 0.14
						var thick := 0.08 + DecorPreset.hash_01(p, line + 5, seed_salt ^ 0x5566) * 0.10
						var shift := (DecorPreset.hash_01(p + 9, line, seed_salt ^ 0x7788) - 0.5) * 0.24
						var center := base_pos + along_dir * shift + out_dir * (depth * 0.42) + Vector3(0.0, -thick * 0.52, 0.0)
						var size := along_dir * w + Vector3(absf(out_dir.x) * depth, thick, absf(out_dir.z) * depth)
						var shade := 0.88 + DecorPreset.hash_01(p, line, seed_salt ^ 0x99AA) * 0.20
						_add_colored_box(st, center, size, Color(lip_col.r * shade, lip_col.g * shade, lip_col.b * shade, 1.0))
						count += 1
					# 2. 裸露弯曲钢筋 / 垂挂根须 / 断裂线缆
					var r2 := DecorPreset.hash_01(line * 29 + p, p * 17, seed_salt ^ 0x8EBA)
					if r2 < (0.58 if act_id == 2 else 0.40):
						var rod_len := 0.22 + DecorPreset.hash_01(p, line + 11, seed_salt ^ 0x6123) * 0.24
						var rod_off := (DecorPreset.hash_01(p + 7, line, seed_salt ^ 0x6234) - 0.5) * 0.55
						var rod_y := -0.14 - DecorPreset.hash_01(p, line + 2, seed_salt ^ 0x6345) * 0.18
						var p0 := base_pos + along_dir * rod_off + Vector3(0.0, rod_y, 0.0)
						var p1 := p0 + out_dir * rod_len + Vector3(0.0, -rod_len * 0.28, 0.0)
						_add_rod(st, p0, p1, 0.022 if act_id != 1 else 0.032, rebar_col)
						if act_id == 2 and r2 < 0.26:
							var p2 := p1 + out_dir * 0.10 + Vector3(0.0, -0.11, 0.0)
							_add_rod(st, p1, p2, 0.020, rebar_col.darkened(0.12))
	return count


## 为 4 幕外墙立面补充 3D 雕塑感立柱/箱梁肋条/岩层凸起（与破损檐口同批，0 额外 DrawCall）。
func _append_wall_sculpt_reliefs(
	st: SurfaceTool,
	edges: Dictionary,
	act_id: int,
	perspective: String,
	seed_salt: int
) -> void:
	var outer: Dictionary = edges["outer"]
	if perspective == "elevated":
		# 高架桥侧箱梁肋条
		var rib_col := Color(0.46, 0.49, 0.52, 1.0)
		for seg: Dictionary in outer.get("south", []):
			var z := float(seg["line"]) - 0.5
			for p in range(int(seg["start"]), int(seg["end"]), 2):
				var cx := float(p) + 0.15
				_add_colored_box(st, Vector3(cx, -0.38, z + 0.05), Vector3(0.14, 0.62, 0.10), rib_col)
		return
	# 2B 废弃都市街区为全平路面，不立基坑北墙柱肋
	if act_id == 2:
		return

	# 下沉凹坑北墙建筑雕塑细节（紧贴 OuterTerrain3D 水密垂直壁面：Act 1 叠岩苔檐 / Act 3 地铁立柱 / Act 4 洁净壁柱）
	var col_a := Color(0.38, 0.44, 0.34, 1.0) if act_id == 1 else (Color(0.34, 0.42, 0.46, 1.0) if act_id == 3 else Color(0.50, 0.56, 0.59, 1.0))
	var wall_h := OuterTerrain3D.BASIN_BASE_HEIGHT
	for seg: Dictionary in outer.get("north", []):
		var z := float(seg["line"]) - 0.5
		var start_p := int(seg["start"])
		var end_p := int(seg["end"])
		var step := 2 if act_id != 1 else 1
		var p := start_p
		while p < end_p:
			var h := DecorPreset.hash_01(p, int(seg["line"]), seed_salt ^ 0xA419)
			if act_id == 1:
				if h < 0.55:
					var rw := 0.42 + h * 0.45
					var rh := 0.14 + h * 0.12
					_add_colored_box(st, Vector3(float(p), wall_h - 0.02, z - 0.04), Vector3(rw, rh, 0.20), Color("#3A5234"))
			elif act_id == 3:
				# 地铁站台混凝土立柱
				_add_colored_box(st, Vector3(float(p), wall_h * 0.5, z - 0.04), Vector3(0.22, wall_h, 0.18), col_a)
			else:
				# 档案库洁净室竖向壁板骨肋
				_add_colored_box(st, Vector3(float(p), wall_h * 0.5, z - 0.04), Vector3(0.15, wall_h, 0.14), col_a)
			p += step


## 4 幕 / 8 子场景内部坑洞立体洞底深景。
func _append_pit_interiors(
	st: SurfaceTool,
	hole_cells: Array[Vector2i],
	act_id: int,
	seed_salt: int,
	pit_style: String = ""
) -> void:
	var resolved_style := pit_style
	if resolved_style.is_empty():
		match act_id:
			1: resolved_style = "root_hollow"
			2: resolved_style = "abyss_fracture"
			3: resolved_style = "metro_rails"
			_: resolved_style = "cable_trench"
	var pit_y := -0.52 if resolved_style in ["root_hollow", "creek_basin", "irrigation_basin", "utility_pit"] else (-0.78 if resolved_style == "abyss_fracture" else -0.96)
	var hole_set: Dictionary = {}
	for hc: Vector2i in hole_cells:
		hole_set[hc] = true

	var floor_col := _pit_floor_color(act_id, resolved_style)
	# 1. 洞底承托深色底面
	for c: Vector2i in hole_cells:
		var x0 := float(c.x) - 0.52
		var x1 := float(c.x) + 0.52
		var z0 := float(c.y) - 0.52
		var z1 := float(c.y) + 0.52
		var shade := 0.90 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xD100) * 0.18
		_add_quad_colored(st, Vector3(x0, pit_y, z0), Vector3(x1, pit_y, z0), Vector3(x1, pit_y, z1), Vector3(x0, pit_y, z1),
				Vector3.UP, Color(floor_col.r * shade, floor_col.g * shade, floor_col.b * shade, 1.0))

	# 2. 子场景核心洞底立体结构物
	for i in range(hole_cells.size()):
		var c := hole_cells[i]
		var wx := float(c.x)
		var wz := float(c.y)
		var h := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xD244)
		match resolved_style:
			"creek_basin", "irrigation_basin":
				# 1B 浅溪潭 / 3B 浅灌溉水池：青蓝浅水面 + 白沫/碎玻璃反光片 + 鹅卵石 + 跨潭枯木
				var water_c := Color("#4CA4A8") if resolved_style == "creek_basin" else Color("#3E7B7F")
				_add_quad_colored(st, Vector3(wx - 0.48, pit_y + 0.12, wz - 0.48), Vector3(wx + 0.48, pit_y + 0.12, wz - 0.48),
						Vector3(wx + 0.48, pit_y + 0.12, wz + 0.48), Vector3(wx - 0.48, pit_y + 0.12, wz + 0.48), Vector3.UP, water_c)
				if resolved_style == "creek_basin":
					_add_quad_colored(st, Vector3(wx - 0.34, pit_y + 0.135, wz - 0.08), Vector3(wx + 0.34, pit_y + 0.135, wz - 0.08),
							Vector3(wx + 0.30, pit_y + 0.135, wz + 0.04), Vector3(wx - 0.30, pit_y + 0.135, wz + 0.04), Vector3.UP, Color("#D6F0EE"))
					if hole_set.has(c + Vector2i(1, 0)) and h < 0.45:
						_add_rod(st, Vector3(wx - 0.44, pit_y + 0.26, wz - 0.16), Vector3(wx + 0.56, pit_y + 0.24, wz + 0.18), 0.085, Color("#5A4633"))
				else:
					# 3B 温室浅灌溉池：碎玻璃青白反光片与苔砖边
					if h < 0.65:
						_add_quad_colored(st, Vector3(wx - 0.22 + h * 0.2, pit_y + 0.135, wz - 0.16),
								Vector3(wx + 0.06 + h * 0.2, pit_y + 0.135, wz - 0.10),
								Vector3(wx + 0.02 + h * 0.2, pit_y + 0.135, wz + 0.12),
								Vector3(wx - 0.26 + h * 0.2, pit_y + 0.135, wz + 0.04), Vector3.UP, Color("#BCE3E5"))
					_add_colored_box(st, Vector3(wx, pit_y + 0.14, wz - 0.42), Vector3(0.92, 0.10, 0.12), Color("#6E4E44"))
				if h < 0.65:
					_add_colored_box(st, Vector3(wx + (h - 0.3) * 0.35, pit_y + 0.11, wz + 0.18), Vector3(0.24, 0.12, 0.22), Color("#747D72"))
			"cavern_stardust":
				# 4B 圣殿星尘水渊天井：幽蓝深水 + 淡青星尘微光点
				if h < 0.55:
					_add_quad_colored(st, Vector3(wx - 0.14, pit_y + 0.04, wz - 0.14), Vector3(wx + 0.14, pit_y + 0.04, wz - 0.14),
							Vector3(wx + 0.14, pit_y + 0.04, wz + 0.14), Vector3(wx - 0.14, pit_y + 0.04, wz + 0.14), Vector3.UP, Color("#49A8BE"))
			"abyss_fracture", "utility_pit":
				if (c.y % 2 == 0) or not hole_set.has(c + Vector2i.UP):
					_add_cylinder_x(st, Vector3(wx, pit_y + 0.24, wz), 0.24, 1.02, Color("#4D5659"))
					_add_cylinder_x(st, Vector3(wx - 0.36, pit_y + 0.24, wz), 0.27, 0.10, Color("#3B4346"))
				else:
					_add_colored_box(st, Vector3(wx - 0.12, pit_y + 0.10, wz + 0.08), Vector3(0.54, 0.14, 0.42), Color("#585E60"))
					_add_colored_box(st, Vector3(wx + 0.18, pit_y + 0.05, wz - 0.18), Vector3(0.32, 0.08, 0.28), Color("#636869"))
					_add_quad_colored(st, Vector3(wx - 0.42, pit_y + 0.015, wz - 0.42), Vector3(wx + 0.42, pit_y + 0.015, wz - 0.42),
							Vector3(wx + 0.42, pit_y + 0.015, wz + 0.42), Vector3(wx - 0.42, pit_y + 0.015, wz + 0.42),
							Vector3.UP, Color("#243A44"))
			"metro_rails":
				for rail_z: float in [-0.26, 0.26]:
					_add_colored_box(st, Vector3(wx, pit_y + 0.09, wz + rail_z), Vector3(1.02, 0.06, 0.06), Color("#6B7275"))
				for sl_x: float in [-0.30, 0.05, 0.38]:
					_add_colored_box(st, Vector3(wx + sl_x, pit_y + 0.03, wz), Vector3(0.12, 0.05, 0.78), Color("#463930"))
				# 长条铁轨井中段跨挂锈蚀钢制换乘天桥横梁（呼应 ARTBOOK_3A）
				if hole_set.has(c + Vector2i(0, -1)) and hole_set.has(c + Vector2i(0, 1)) and absi(c.x) % 3 == 0:
					_add_colored_box(st, Vector3(wx, pit_y + 0.52, wz), Vector3(0.68, 0.10, 1.04), Color("#4E5A60"))
					_add_colored_box(st, Vector3(wx - 0.32, pit_y + 0.68, wz), Vector3(0.06, 0.24, 1.04), Color("#6B5243"))
					_add_colored_box(st, Vector3(wx + 0.32, pit_y + 0.68, wz), Vector3(0.06, 0.24, 1.04), Color("#6B5243"))
			"cable_trench":
				_add_colored_box(st, Vector3(wx, pit_y + 0.08, wz - 0.22), Vector3(1.02, 0.08, 0.20), Color("#3B464D"))
				_add_colored_box(st, Vector3(wx, pit_y + 0.08, wz + 0.22), Vector3(1.02, 0.08, 0.20), Color("#3B464D"))
				_add_colored_box(st, Vector3(wx, pit_y + 0.125, wz - 0.22), Vector3(1.02, 0.02, 0.045), Color("#4698A8"))
				if h < 0.6:
					_add_colored_box(st, Vector3(wx, pit_y + 0.04, wz), Vector3(0.24, 0.05, 0.88), Color("#49555C"))
			_:
				_add_rod(st, Vector3(wx - 0.46, pit_y + 0.14, wz - 0.28), Vector3(wx + 0.46, pit_y + 0.10, wz + 0.26), 0.075, Color("#4D3E31"))
				if h < 0.65:
					_add_colored_box(st, Vector3(wx + 0.12, pit_y + 0.14, wz - 0.10), Vector3(0.38, 0.24, 0.34), Color("#455442"))


static func _lip_color_for_act(act_id: int) -> Color:
	match act_id:
		1: return Color("#535B44")
		3: return Color("#4F5D64")
		4: return Color("#677278")
		_: return Color("#636768")


static func _pit_floor_color(act_id: int, pit_style: String = "") -> Color:
	match pit_style:
		"creek_basin": return Color("#2A4B4F")
		"irrigation_basin": return Color("#264446")
		"cavern_stardust": return Color("#0D1C28")
		"utility_pit": return Color("#2D3338")
	match act_id:
		1: return Color("#1E2820")
		3: return Color("#1A262E")
		4: return Color("#222C33")
		_: return Color("#242B30")


static func _dir_vec_for_edge(dir_name: String) -> Vector3:
	match dir_name:
		"north": return Vector3(0.0, 0.0, -1.0)
		"south": return Vector3(0.0, 0.0, 1.0)
		"west": return Vector3(-1.0, 0.0, 0.0)
		_: return Vector3(1.0, 0.0, 0.0)


static func _edge_unit_mid(dir_name: String, line: int, pos: int) -> Vector3:
	if dir_name == "north" or dir_name == "south":
		return Vector3(float(pos), 0.0, float(line) - 0.5)
	return Vector3(float(line) - 0.5, 0.0, float(pos))


static func _add_rod(st: SurfaceTool, a: Vector3, b: Vector3, r: float, col: Color) -> void:
	var dir := b - a
	if dir.length_squared() < 0.0001:
		return
	var fwd := dir.normalized()
	var up_ref := Vector3.UP if absf(fwd.y) < 0.92 else Vector3.RIGHT
	var side := fwd.cross(up_ref).normalized() * r
	var up := side.cross(fwd).normalized() * r
	var a0 := a - side - up; var a1 := a + side - up; var a2 := a + side + up; var a3 := a - side + up
	var b0 := b - side - up; var b1 := b + side - up; var b2 := b + side + up; var b3 := b - side + up
	_add_quad_colored(st, a0, a1, b1, b0, -up, col)
	_add_quad_colored(st, a1, a2, b2, b1, side, col)
	_add_quad_colored(st, a2, a3, b3, b2, up, col)
	_add_quad_colored(st, a3, a0, b0, b3, -side, col)
	_add_quad_colored(st, b0, b1, b2, b3, fwd, col)


static func _add_cylinder_x(st: SurfaceTool, center: Vector3, radius: float, length: float, col: Color) -> void:
	var segs := 8
	var x0 := center.x - length * 0.5
	var x1 := center.x + length * 0.5
	for k in range(segs):
		var a0 := TAU * float(k) / float(segs)
		var a1 := TAU * float(k + 1) / float(segs)
		var n0 := Vector3(0.0, sin(a0), cos(a0))
		var n1 := Vector3(0.0, sin(a1), cos(a1))
		var p00 := Vector3(x0, center.y + n0.y * radius, center.z + n0.z * radius)
		var p01 := Vector3(x0, center.y + n1.y * radius, center.z + n1.z * radius)
		var p10 := Vector3(x1, center.y + n0.y * radius, center.z + n0.z * radius)
		var p11 := Vector3(x1, center.y + n1.y * radius, center.z + n1.z * radius)
		var fn := (n0 + n1).normalized()
		_add_quad_colored(st, p00, p10, p11, p01, fn, col)


static func _add_colored_box(st: SurfaceTool, center: Vector3, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	var x0 := center.x - h.x; var x1 := center.x + h.x
	var y0 := center.y - h.y; var y1 := center.y + h.y
	var z0 := center.z - h.z; var z1 := center.z + h.z
	_add_quad_colored(st, Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(x0, y1, z1), Vector3.UP, col)
	var side := col.darkened(0.12)
	_add_quad_colored(st, Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3.BACK, side)
	_add_quad_colored(st, Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3.FORWARD, side)
	_add_quad_colored(st, Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x0, y0, z1), Vector3(x0, y0, z0), Vector3.LEFT, side)
	_add_quad_colored(st, Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3.RIGHT, side)


static func _add_quad_colored(
	st: SurfaceTool,
	a: Vector3, b: Vector3, c: Vector3, d: Vector3,
	out_n: Vector3,
	col: Color
) -> void:
	var n := out_n.normalized()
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
