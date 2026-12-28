class_name OuterTerrain3D
extends RefCounted
## ============================================================================
## OuterTerrain3D — 水密连续外围高度场地形与分幕 3D 环景装配器（适配任意随机拓扑）
## ----------------------------------------------------------------------------
## 职责：
##   · 为下沉凹坑幕（Act 1/3/4）生成 100% 数学水密的连续外围地形网格（1 DrawCall），
##     并委托 OvergrownContext3D 装配各幕废墟叙事、2B 强边界路障与疯长植被簇；
##   · 为高架/悬空幕（2A/4B）委托 ElevatedBackdrop3D 构建近景接地废城与圣殿水渊。
## 不负责：
##   · 任何可走/障碍玩法规则判定。
## 对外入口：build_recessed_basin / build_elevated_abyss / get_shared_materials / dispose
## ============================================================================

const TERRAIN_SHADER := preload("res://Resources/Shaders/V3/MToonTerrain.gdshader")
const PAD_CELLS := 9
const BASIN_BASE_HEIGHT := 1.08

var _terrain_mat: ShaderMaterial = null
var _scenery_mat: ShaderMaterial = null
var _container: Node3D = null
var _outer_cell_count := 0
var _elevated_backdrop := ElevatedBackdrop3D.new()


## 为下沉凹坑幕构建水密连续外围地形 + 分幕废墟叙事与接地 3D 环景。
func build_recessed_basin(root: Node3D, config: Dictionary) -> Dictionary:
	dispose(root)
	if root == null:
		return {"outer_cells": 0, "scenery_count": 0}

	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(config.get("floor_cells", []))
	if floor_cells.is_empty():
		return {"outer_cells": 0, "scenery_count": 0}

	var origin: Vector2i = config.get("board_origin", Vector2i.ZERO)
	var board_size: Vector2i = config.get("board_size", Vector2i(8, 8))
	var act_id: int = clampi(int(config.get("act_id", 1)), 1, 4)
	var theme: Dictionary = config.get("theme", {})
	var theme_id: String = str(theme.get("id", SceneTheme3D.default_theme_for_act(act_id)))
	var massing_cells: Dictionary = config.get("massing_cells", {})
	var shadow_tint: Color = config.get("shadow_tint", Color("#2A3328"))
	var seed_salt: int = int(config.get("seed_salt", 1))

	_ensure_materials(act_id, shadow_tint, theme)
	_container = Node3D.new()
	_container.name = "OuterTerrainContainer"
	root.add_child(_container)

	var floor_set: Dictionary = {}
	for c: Vector2i in floor_cells:
		floor_set[c] = true
	var hole_cells := HoleFracture3D.collect_interior_hole_cells(floor_cells)
	var hole_set: Dictionary = {}
	for hc: Vector2i in hole_cells:
		hole_set[hc] = true

	var min_x := origin.x - PAD_CELLS
	var max_x := origin.x + maxi(board_size.x, 1) - 1 + PAD_CELLS
	var min_y := origin.y - PAD_CELLS
	var max_y := origin.y + maxi(board_size.y, 1) - 1 + PAD_CELLS

	var heights: Dictionary = {}
	var dist_map: Dictionary = {}
	var south_fg: Dictionary = {}
	var creek_cells: Dictionary = {}
	var street_road_cells: Dictionary = {}
	var is_creek := (theme_id == SceneTheme3D.THEME_FOREST_CREEK)
	var is_street := (theme_id == SceneTheme3D.THEME_CITY_STREET)
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var board_cz := float(origin.y) + float(maxi(board_size.y, 1)) * 0.5 - 0.5
	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var c := Vector2i(x, y)
			if floor_set.has(c) or hole_set.has(c):
				continue
			var fg_dist := 0
			if floor_set.has(c + Vector2i(0, -1)):
				fg_dist = 1
			elif floor_set.has(c + Vector2i(0, -2)) or floor_set.has(c + Vector2i(-1, -1)) or floor_set.has(c + Vector2i(1, -1)):
				fg_dist = 2
			elif floor_set.has(c + Vector2i(0, -3)):
				fg_dist = 3

			var d_board := _chebyshev_dist_to_set(c, floor_set, 5)
			dist_map[c] = d_board
			var h := _compute_outer_height(c, act_id, theme_id, d_board, fg_dist, seed_salt)
			if is_creek and fg_dist == 0 and d_board >= 1 and d_board <= 6:
				var c_band := _classify_outer_creek_cell(c, origin, board_size, seed_salt)
				if c_band == 1:
					creek_cells[c] = 1
					h = 0.08
				elif c_band == 2:
					creek_cells[c] = 2
					h = minf(h, 0.28)
			elif is_street:
				var on_ns_avenue := absf(float(c.x) - board_cx) <= 1.25
				var on_ew_avenue := absf(float(c.y) - board_cz) <= 1.25
				if on_ns_avenue or on_ew_avenue:
					street_road_cells[c] = 1
					h = 0.02
				elif d_board <= 2 or fg_dist > 0:
					street_road_cells[c] = 2
					h = 0.03
				else:
					h = 0.04
			heights[c] = h
			if fg_dist > 0:
				south_fg[c] = true

	_outer_cell_count = heights.size()

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var use_smooth_hills := (act_id == 1)
	var corner_heights: Dictionary = {}
	if use_smooth_hills:
		for c_var: Variant in heights.keys():
			var c: Vector2i = c_var as Vector2i
			for corner_off: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
				var vk := c + corner_off
				if corner_heights.has(vk):
					continue
				var sum_h := 0.0
				var cnt := 0
				var has_creek := false
				for q_off: Vector2i in [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(0, 0)]:
					var nc := vk + q_off
					if creek_cells.has(nc) and int(creek_cells[nc]) == 1:
						has_creek = true
					if heights.has(nc):
						sum_h += float(heights[nc])
						cnt += 1
				if has_creek:
					corner_heights[vk] = 0.08
				elif cnt > 0:
					corner_heights[vk] = sum_h / float(cnt)

	for c_var: Variant in heights.keys():
		var c: Vector2i = c_var as Vector2i
		var h: float = float(heights[c])
		var d_board: int = int(dist_map[c])
		var top_col := _top_color_for_cell(c, act_id, theme_id, theme, d_board, south_fg.has(c), seed_salt)
		if creek_cells.has(c):
			var c_kind: int = int(creek_cells[c])
			var cn := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xC8EE)
			top_col = Color("#46A7AD").lerp(Color("#76CFD2"), cn * 0.45) if c_kind == 1 else Color("#7E8778").lerp(Color("#5E7559"), cn * 0.45)
		elif is_street and street_road_cells.has(c) and int(street_road_cells[c]) == 1:
			var sn := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x57EE)
			# 明显压暗非可走外围公路，叠加微弱返绿，令亮色可走主棋盘清晰跳出
			top_col = Color("#2D3437").lerp(Color("#38423B"), sn * 0.45)
		elif not is_street and act_id >= 3:
			var mn := DecorPreset.hash_01(c.x * 5, c.y * 7, seed_salt ^ 0x9055)
			if mn < 0.24:
				top_col = top_col.lerp(Color("#354C39"), 0.42)
		var wall_col := _wall_color_for_theme(act_id, theme)
		var x0 := float(c.x) - 0.5; var x1 := float(c.x) + 0.5
		var z0 := float(c.y) - 0.5; var z1 := float(c.y) + 0.5

		if use_smooth_hills and not creek_cells.has(c):
			var p00 := Vector3(x0, float(corner_heights.get(c, h)), z0)
			var p10 := Vector3(x1, float(corner_heights.get(c + Vector2i(1, 0), h)), z0)
			var p11 := Vector3(x1, float(corner_heights.get(c + Vector2i(1, 1), h)), z1)
			var p01 := Vector3(x0, float(corner_heights.get(c + Vector2i(0, 1), h)), z1)
			var n_top := (p11 - p00).cross(p10 - p00).normalized()
			if n_top.y < 0.0:
				n_top = -n_top
			_add_quad(st, p00, p10, p11, p01, n_top, top_col)

			var board_sides := [
				{"dir": Vector2i.UP,    "a": p10, "b": p00, "n": Vector3.FORWARD},
				{"dir": Vector2i.DOWN,  "a": p01, "b": p11, "n": Vector3.BACK},
				{"dir": Vector2i.LEFT,  "a": p00, "b": p01, "n": Vector3.LEFT},
				{"dir": Vector2i.RIGHT, "a": p11, "b": p10, "n": Vector3.RIGHT},
			]
			for nb: Dictionary in board_sides:
				var nc: Vector2i = c + (nb["dir"] as Vector2i)
				if massing_cells.has(nc) or floor_set.has(nc) or hole_set.has(nc) or (creek_cells.has(nc) and int(creek_cells[nc]) == 1):
					var nh: float = float(massing_cells[nc]) if massing_cells.has(nc) else (0.0 if floor_set.has(nc) else (0.08 if creek_cells.has(nc) else -Board3DAssembler.RECESSED_HOLE_DEPTH))
					var a: Vector3 = nb["a"]; var b: Vector3 = nb["b"]
					if maxf(a.y, b.y) > nh + 0.008:
						var col := wall_col if floor_set.has(nc) else top_col.darkened(0.14)
						_add_quad(st, a, b, Vector3(b.x, nh, b.z), Vector3(a.x, nh, a.z), nb["n"], col)
			continue

		_add_quad(st, Vector3(x0, h, z0), Vector3(x1, h, z0), Vector3(x1, h, z1), Vector3(x0, h, z1), Vector3.UP, top_col)
		var neighbors := [
			{"dir": Vector2i.UP,    "a": Vector3(x1, h, z0), "b": Vector3(x0, h, z0), "n": Vector3.FORWARD},
			{"dir": Vector2i.DOWN,  "a": Vector3(x0, h, z1), "b": Vector3(x1, h, z1), "n": Vector3.BACK},
			{"dir": Vector2i.LEFT,  "a": Vector3(x0, h, z0), "b": Vector3(x0, h, z1), "n": Vector3.LEFT},
			{"dir": Vector2i.RIGHT, "a": Vector3(x1, h, z1), "b": Vector3(x1, h, z0), "n": Vector3.RIGHT},
		]
		for nb: Dictionary in neighbors:
			var nc: Vector2i = c + (nb["dir"] as Vector2i)
			var nh: float
			if massing_cells.has(nc):
				nh = float(massing_cells[nc])
			elif floor_set.has(nc):
				nh = 0.0
			elif hole_set.has(nc):
				nh = -Board3DAssembler.RECESSED_HOLE_DEPTH
			elif heights.has(nc):
				nh = float(heights[nc])
			else:
				continue
			if h > nh + 0.008:
				var a: Vector3 = nb["a"]; var b: Vector3 = nb["b"]
				var col := wall_col if floor_set.has(nc) else top_col.darkened(0.14)
				_add_quad(st, a, b, Vector3(b.x, nh, b.z), Vector3(a.x, nh, a.z), nb["n"], col)

	_append_massing_pedestals(st, massing_cells, theme, seed_salt)
	if is_creek:
		OvergrownContext3D.append_creek_foreshadow(st, origin, board_size, heights, creek_cells, seed_salt)
	elif is_street:
		OvergrownContext3D.append_city_street(st, origin, board_size, floor_cells, street_road_cells, south_fg, dist_map, seed_salt)
	elif theme_id == SceneTheme3D.THEME_SUNKEN_METRO:
		OvergrownContext3D.append_sunken_metro(st, origin, board_size, seed_salt)
	elif theme_id == SceneTheme3D.THEME_GLASS_CONSERVATORY:
		OvergrownContext3D.append_glass_conservatory(st, origin, board_size, seed_salt)
	elif theme_id == SceneTheme3D.THEME_ARCHIVE_HALL:
		OvergrownContext3D.append_archive_hall(st, origin, board_size, seed_salt)

	var raw_mesh := st.commit()
	if raw_mesh != null and raw_mesh.get_surface_count() > 0:
		var smooth_mesh := Board3DAssembler._bake_mesh_uv2_smooth_normals(raw_mesh, false)
		var terrain_node := MeshInstance3D.new()
		terrain_node.name = "OuterTerrainMesh"
		terrain_node.mesh = smooth_mesh
		terrain_node.material_override = _terrain_mat
		terrain_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_container.add_child(terrain_node)

	var scenery_skip: Dictionary = creek_cells.duplicate()
	if is_street:
		for sk_v: Variant in street_road_cells.keys():
			if int(street_road_cells[sk_v]) == 1:
				scenery_skip[sk_v] = true
		for c_v: Variant in dist_map.keys():
			if int(dist_map[c_v]) >= 3:
				scenery_skip[c_v] = true
	var scenery_count := _build_outer_scenery(act_id, theme_id, heights, dist_map, south_fg, scenery_skip, seed_salt)
	scenery_count += OvergrownContext3D.build_overgrown_foliage(
		_container, act_id, theme_id, heights, dist_map, south_fg, creek_cells, _scenery_mat, seed_salt
	)

	var center := Board3DAssembler.board_center_world(origin, board_size)
	var st_bg := SurfaceTool.new()
	st_bg.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bg_col := Color("#1B261C") if act_id == 1 else (Color("#16232A") if act_id == 3 else Color("#20282E"))
	var span := maxf(float(maxi(board_size.x, board_size.y)) * 5.0, 72.0)
	var bx0 := center.x - span * 0.5; var bx1 := center.x + span * 0.5
	var bz0 := center.z - span * 0.5; var bz1 := center.z + span * 0.5
	_add_quad(st_bg, Vector3(bx0, -1.6, bz0), Vector3(bx1, -1.6, bz0), Vector3(bx1, -1.6, bz1), Vector3(bx0, -1.6, bz1), Vector3.UP, bg_col)
	var bg_mat := StandardMaterial3D.new()
	bg_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bg_mat.vertex_color_use_as_albedo = true
	var bg_node := MeshInstance3D.new()
	bg_node.name = "RecessedHorizonMesh"
	bg_node.mesh = st_bg.commit()
	bg_node.material_override = bg_mat
	bg_node.layers = DualCameraBackdrop3D.LAYER_BACKGROUND
	bg_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(bg_node)

	return {
		"outer_cells": _outer_cell_count,
		"scenery_count": scenery_count,
	}


## 为高架/悬空幕构建近景接地背景（2A 废城二层 / 4B 地下圣殿水渊）。
func build_elevated_abyss(
	root: Node3D,
	origin: Vector2i,
	board_size: Vector2i,
	seed_salt: int,
	theme_id: String = SceneTheme3D.THEME_OVERPASS_DECK,
	floor_cells: Array[Vector2i] = [],
	shadow_tint: Color = Color("#1F2D3A")
) -> void:
	dispose(root)
	if root == null:
		return
	_container = Node3D.new()
	_container.name = "OuterTerrainContainer"
	root.add_child(_container)

	if theme_id == SceneTheme3D.THEME_CORE_SANCTUARY:
		_elevated_backdrop.build_sanctuary_cavern(_container, origin, board_size, floor_cells, shadow_tint, seed_salt)
	else:
		_elevated_backdrop.build_overpass_city(_container, origin, board_size, floor_cells, shadow_tint, seed_salt)


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_terrain_mat, _scenery_mat]:
		if m != null:
			out.append(m)
	out.append_array(_elevated_backdrop.get_shared_materials())
	return out


func dispose(root: Node3D = null) -> void:
	_outer_cell_count = 0
	if _container != null and is_instance_valid(_container):
		if _container.get_parent() != null:
			_container.get_parent().remove_child(_container)
		_container.queue_free()
	_container = null
	if root != null:
		var old := root.get_node_or_null("OuterTerrainContainer")
		if old != null:
			root.remove_child(old)
			old.queue_free()


func _ensure_materials(act_id: int, shadow_tint: Color, theme: Dictionary = {}) -> void:
	var noise_tex := Stage3DTextures.get_seamless_noise_texture()
	if _terrain_mat == null:
		_terrain_mat = ShaderMaterial.new()
		_terrain_mat.shader = TERRAIN_SHADER
		_terrain_mat.set_shader_parameter("noise_tex", noise_tex)
		_terrain_mat.set_shader_parameter("base_color", Color.WHITE)
		_terrain_mat.set_shader_parameter("use_vertex_color", true)
		_terrain_mat.set_shader_parameter("grid_line_strength", 0.0)
		_terrain_mat.set_shader_parameter("use_surface_sdf", false)
	var is_city_street := (str(theme.get("id", "")) == SceneTheme3D.THEME_CITY_STREET)
	if act_id == 1:
		_terrain_mat.next_pass = null
	else:
		_terrain_mat.next_pass = Stage3DMToon.make_outline_pass({
			"outline_width": Stage3DMToon.OUTLINE_TERRAIN * (0.30 if is_city_street else 0.42),
			"use_uv2_normal": true,
			"outline_color_mode": 0.0,
			"outline_color": Color("#212E22"),
		})
	_terrain_mat.set_shader_parameter("act_style", act_id)
	_terrain_mat.set_shader_parameter("shadow_tint", shadow_tint)
	var ext_tex := Stage3DTextures.load_optional_texture(str(theme.get("albedo_tex_path", "")))
	_terrain_mat.set_shader_parameter("use_albedo_tex", ext_tex != null)
	if ext_tex != null:
		_terrain_mat.set_shader_parameter("albedo_tex", ext_tex)
		_terrain_mat.set_shader_parameter("uv_scale", 0.14 if act_id >= 3 else 0.20)
		_terrain_mat.set_shader_parameter("albedo_tex_strength", 0.45 if act_id >= 3 else 0.85)

	if _scenery_mat == null:
		_scenery_mat = Stage3DMToon.make_material({
			"shadow_tint": shadow_tint,
			"receive_shadow_rate": 0.0,
			"shading_grade_rate": 0.30,
			"outline_width": Stage3DMToon.OUTLINE_SUBTLE * 0.85,
			"use_uv2_normal": true,
			"use_vertex_color": true,
			"use_dither": false,
		})
	else:
		Stage3DMToon.set_shade_tint(_scenery_mat, shadow_tint)


func _build_outer_scenery(
	act_id: int,
	theme_id: String,
	heights: Dictionary,
	dist_map: Dictionary,
	south_fg: Dictionary,
	skip_cells: Dictionary,
	seed_salt: int
) -> int:
	var glb_path := ""
	var density := 0.34
	var min_d := 2
	match theme_id:
		SceneTheme3D.THEME_CITY_STREET:
			glb_path = Props3DView.GLB_ACT1_TREE_1X1
			density = 0.34; min_d = 1
		SceneTheme3D.THEME_GLASS_CONSERVATORY:
			glb_path = Props3DView.GLB_ACT1_TREE_1X1
			density = 0.36; min_d = 2
		SceneTheme3D.THEME_SUNKEN_METRO:
			glb_path = Props3DView.GLB_ACT1_TREE_1X1
			density = 0.16; min_d = 3
		_:
			match act_id:
				1:
					glb_path = Props3DView.GLB_ACT1_TREE_1X1
					density = 0.42; min_d = 2
				4:
					glb_path = Props3DView.GLB_ACT4_SERVER_1X1
					density = 0.15; min_d = 2
				_:
					return 0

	var placements: Array[Dictionary] = []
	for c_var: Variant in heights.keys():
		var c: Vector2i = c_var as Vector2i
		if south_fg.has(c) or skip_cells.has(c):
			continue
		var d_board: int = int(dist_map[c])
		if d_board < min_d or d_board > 5:
			continue
		if (c.x + c.y) % 2 != 0 and act_id != 1 and theme_id != SceneTheme3D.THEME_CITY_STREET:
			continue
		var r := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE1)
		if r >= density:
			continue
		var h: float = float(heights[c])
		var jx := (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE2) - 0.5) * 0.36
		var jz := (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE3) - 0.5) * 0.36
		var yaw := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE4) * TAU
		var sc := (0.95 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE5) * 0.45) if act_id == 1 else (0.85 + r * 0.32)
		var dim := clampf(1.0 - float(maxi(d_board - 2, 0)) * 0.13, 0.50, 0.88)
		placements.append({
			"pos": Vector3(float(c.x) + jx, h - 0.04, float(c.y) + jz),
			"yaw": yaw,
			"scale": Vector3.ONE * sc,
			"color": Color(dim, dim, dim, 1.0),
		})

	if placements.is_empty():
		return 0

	var fallback := BoxMesh.new()
	fallback.size = Vector3(0.6, 1.2, 0.6)
	var mesh := Stage3DMeshLib.get_mesh(glb_path, fallback)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = placements.size()
	for i in range(placements.size()):
		var it: Dictionary = placements[i]
		var xf := Transform3D(Basis.from_euler(Vector3(0.0, float(it["yaw"]), 0.0)).scaled(it["scale"]), it["pos"])
		mm.set_instance_transform(i, xf)
		mm.set_instance_color(i, it["color"])

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "OuterSceneryMMI"
	mmi.multimesh = mm
	mmi.material_override = _scenery_mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(mmi)
	return placements.size()


static func _chebyshev_dist_to_set(c: Vector2i, cell_set: Dictionary, max_r: int) -> int:
	for r in range(1, max_r + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				if cell_set.has(c + Vector2i(dx, dy)):
					return r
	return max_r + 1


static func _compute_outer_height(c: Vector2i, act_id: int, theme_id: String, d_board: int, fg_dist: int, seed_salt: int) -> float:
	if theme_id == SceneTheme3D.THEME_CITY_STREET:
		return 0.03
	if fg_dist == 1:
		return 0.14
	if fg_dist == 2:
		return 0.24
	if fg_dist == 3:
		return 0.42
	var n := DecorPreset.fbm_value_2d(float(c.x) * 0.22, float(c.y) * 0.22, seed_salt ^ 0x7E12)
	match act_id:
		1:
			var hill := (n - 0.35) * 0.65 * float(mini(d_board, 3)) * 0.45
			return clampf(BASIN_BASE_HEIGHT + hill, 0.92, 1.65)
		3:
			return BASIN_BASE_HEIGHT if d_board <= 2 else 1.38
		_:
			return BASIN_BASE_HEIGHT if d_board <= 1 else 1.26


static func _top_color_for_cell(c: Vector2i, act_id: int, theme_id: String, theme: Dictionary, d_board: int, is_fg: bool, seed_salt: int) -> Color:
	var n := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xC010)
	var fade := clampf(1.0 - float(maxi(d_board - 2, 0)) * 0.11, 0.56, 1.0)
	if theme_id == SceneTheme3D.THEME_CITY_STREET:
		# 明显压暗非可走外围人行道与废墟地基，叠加苔斑，使亮色棋盘清晰独立成岛
		var base := Color("#494C48") if d_board <= 2 else Color("#3E3B37")
		if n < 0.28:
			base = base.lerp(Color("#384D37"), 0.48)
		return Color(base.r * fade * (0.94 + n * 0.10), base.g * fade * (0.94 + n * 0.10), base.b * fade * (0.94 + n * 0.10), 1.0)
	if theme_id == SceneTheme3D.THEME_GLASS_CONSERVATORY:
		var base := Color("#2B463C") if d_board <= 2 else Color("#20342E")
		return Color(base.r * fade, base.g * fade, base.b * fade, 1.0)
	match act_id:
		1:
			var base: Color = theme.get("outer_fg_color", Color("#4C5F42")) if is_fg else theme.get("outer_top_color", Color("#3D5236"))
			return Color(base.r * fade * (0.94 + n * 0.12), base.g * fade * (0.94 + n * 0.12), base.b * fade * (0.94 + n * 0.12), 1.0)
		3:
			var base := Color("#39454B") if d_board <= 2 else Color("#28333A")
			return Color(base.r * fade, base.g * fade, base.b * fade, 1.0)
		_:
			var base := Color("#656F72") if d_board <= 1 else Color("#403B36")
			return Color(base.r * fade, base.g * fade, base.b * fade, 1.0)


static func _wall_color_for_theme(act_id: int, theme: Dictionary) -> Color:
	if theme.has("outer_wall_color"):
		return theme["outer_wall_color"] as Color
	match act_id:
		1: return Color("#4A523F")
		3: return Color("#3F4E54")
		_: return Color("#5D666A")


static func _classify_outer_creek_cell(c: Vector2i, origin: Vector2i, board_size: Vector2i, seed_salt: int) -> int:
	var cx := float(origin.x) + float(board_size.x) * 0.5
	var cz := float(origin.y) - 1.9
	var phase := DecorPreset.hash_01(origin.x, origin.y, seed_salt ^ 0x1B01) * TAU
	var wave_z := cz + sin(float(c.x - cx) * 0.34 + phase) * 0.95
	var dist := absf(float(c.y) - wave_z)
	if dist <= 0.92:
		return 1
	if dist <= 1.85:
		return 2
	return 0


static func _append_massing_pedestals(st: SurfaceTool, massing_cells: Dictionary, theme: Dictionary, seed_salt: int) -> void:
	if massing_cells.is_empty():
		return
	var top_base: Color = theme.get("massing_color", Color("#4A5D44"))
	var wall_base: Color = theme.get("massing_wall_color", top_base.darkened(0.22))
	const BEVEL := 0.14
	for c_var: Variant in massing_cells.keys():
		var c: Vector2i = c_var as Vector2i
		var h: float = float(massing_cells[c])
		var n := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x4A55)
		var top_col := Color(top_base.r * (0.94 + n * 0.12), top_base.g * (0.94 + n * 0.12), top_base.b * (0.94 + n * 0.12), 1.0)
		var bx0 := float(c.x) - 0.5; var bx1 := float(c.x) + 0.5
		var bz0 := float(c.y) - 0.5; var bz1 := float(c.y) + 0.5
		var has_w := massing_cells.has(c + Vector2i.LEFT)
		var has_e := massing_cells.has(c + Vector2i.RIGHT)
		var has_n := massing_cells.has(c + Vector2i.UP)
		var has_s := massing_cells.has(c + Vector2i.DOWN)
		var tx0 := bx0 if has_w else (bx0 + BEVEL)
		var tx1 := bx1 if has_e else (bx1 - BEVEL)
		var tz0 := bz0 if has_n else (bz0 + BEVEL)
		var tz1 := bz1 if has_s else (bz1 - BEVEL)

		_add_quad(st, Vector3(tx0, h, tz0), Vector3(tx1, h, tz0), Vector3(tx1, h, tz1), Vector3(tx0, h, tz1), Vector3.UP, top_col)
		if not has_n:
			_add_quad(st, Vector3(tx1, h, tz0), Vector3(tx0, h, tz0), Vector3(bx0, 0.0, bz0), Vector3(bx1, 0.0, bz0), Vector3(0.0, 0.5, -1.0), wall_base)
		if not has_s:
			_add_quad(st, Vector3(tx0, h, tz1), Vector3(tx1, h, tz1), Vector3(bx1, 0.0, bz1), Vector3(bx0, 0.0, bz1), Vector3(0.0, 0.5, 1.0), wall_base)
		if not has_w:
			_add_quad(st, Vector3(tx0, h, tz0), Vector3(tx0, h, tz1), Vector3(bx0, 0.0, bz1), Vector3(bx0, 0.0, bz0), Vector3(-1.0, 0.5, 0.0), wall_base)
		if not has_e:
			_add_quad(st, Vector3(tx1, h, tz1), Vector3(tx1, h, tz0), Vector3(bx1, 0.0, bz0), Vector3(bx1, 0.0, bz1), Vector3(1.0, 0.5, 0.0), wall_base)


static func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, out_n: Vector3, col: Color) -> void:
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
