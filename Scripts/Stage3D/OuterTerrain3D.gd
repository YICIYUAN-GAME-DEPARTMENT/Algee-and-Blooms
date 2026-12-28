class_name OuterTerrain3D
extends RefCounted
## ============================================================================
## OuterTerrain3D — 水密连续外围高度场地形与分幕 3D 环景装配器（适配任意随机拓扑）
## ----------------------------------------------------------------------------
## 职责：
##   · 为下沉凹坑幕（Act 1/3/4）生成 100% 数学水密的连续外围地形网格（1 DrawCall），
##     彻底取代旧版互不相连的 1D 斜条外墙，根治异形/阶梯/随机板拐角墙体穿透与空心背面；
##   · 自动对紧邻任意地板南侧 1-2 格的前景区域压低至 y=0.14..0.28，绝不遮挡最底行棋格；
##   · 在外围高地上按分幕物理落地真实 3D 景物 MultiMesh（Act 1 真低模森林树群 /
##     Act 3 地铁钢架残柱 / Act 4 岩层剖面与观测柱）；
##   · 为高架幕（Act 2）生成带暗蓝灰城市街网与多层次破败楼顶的高空深渊背景。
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


## 为下沉凹坑幕构建水密连续外围地形 + 分幕接地 3D 环景（总计 2 DrawCalls）。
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

	# 1. 计算每个外围格到最近地板格的切比雪夫距离与“是否位于地板正南前景”标记
	var heights: Dictionary = {} # Vector2i -> float
	var dist_map: Dictionary = {} # Vector2i -> int
	var south_fg: Dictionary = {} # Vector2i -> true
	var creek_cells: Dictionary = {} # Vector2i -> int (1=channel, 2=pebble_bank)
	var street_road_cells: Dictionary = {} # Vector2i -> int (1=asphalt, 2=sidewalk_clear)
	var is_creek := (theme_id == SceneTheme3D.THEME_FOREST_CREEK)
	var is_street := (theme_id == SceneTheme3D.THEME_CITY_STREET)
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var board_cz := float(origin.y) + float(maxi(board_size.y, 1)) * 0.5 - 0.5
	for y in range(min_y, max_y + 1):
		for x in range(min_x, max_x + 1):
			var c := Vector2i(x, y)
			if floor_set.has(c) or hole_set.has(c):
				continue
			# 检查正南 1-2 格防遮挡保护区（含斜角 1 格，彻底消除阶梯拐角遮挡）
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

	# 2. 构建 100% 数学水密连续网格（外围高度场 + 原语 C 隆起巨构基座，合计 1 DrawCall）
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var use_smooth_hills := (act_id == 1)
	var corner_heights: Dictionary = {}
	if use_smooth_hills:
		# 为第 1 幕自然林地预计算共享角点连续高度（消除逐格硬方块台阶，保持紧贴地板边界 100% 水密）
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
			if c_kind == 1:
				top_col = Color("#46A7AD").lerp(Color("#76CFD2"), cn * 0.45)
			else:
				top_col = Color("#7E8778").lerp(Color("#5E7559"), cn * 0.45)
		elif is_street and street_road_cells.has(c) and int(street_road_cells[c]) == 1:
			var sn := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x57EE)
			top_col = Color("#484F54").lerp(Color("#52585C"), sn * 0.5)
		var wall_col := _wall_color_for_theme(act_id, theme)
		var x0 := float(c.x) - 0.5
		var x1 := float(c.x) + 0.5
		var z0 := float(c.y) - 0.5
		var z1 := float(c.y) + 0.5

		if use_smooth_hills and not creek_cells.has(c):
			var h00: float = float(corner_heights.get(c, h))
			var h10: float = float(corner_heights.get(c + Vector2i(1, 0), h))
			var h11: float = float(corner_heights.get(c + Vector2i(1, 1), h))
			var h01: float = float(corner_heights.get(c + Vector2i(0, 1), h))
			var p00 := Vector3(x0, h00, z0)
			var p10 := Vector3(x1, h10, z0)
			var p11 := Vector3(x1, h11, z1)
			var p01 := Vector3(x0, h01, z1)
			var n_top := (p11 - p00).cross(p10 - p00).normalized()
			if n_top.y < 0.0:
				n_top = -n_top
			_add_quad(st, p00, p10, p11, p01, n_top, top_col)

			# 仅在紧邻棋盘地板/洞口或溪流水道处封闭合侧壁，确保 100% 数学水密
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
					var a: Vector3 = nb["a"]
					var b: Vector3 = nb["b"]
					if maxf(a.y, b.y) > nh + 0.008:
						var col := wall_col if floor_set.has(nc) else top_col.darkened(0.14)
						_add_quad(st, a, b, Vector3(b.x, nh, b.z), Vector3(a.x, nh, a.z), nb["n"], col)
			continue

		# 非第 1 幕（建筑基坑）与清溪格保留 crisp 平面与垂直闭合立面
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
				var a: Vector3 = nb["a"]
				var b: Vector3 = nb["b"]
				var c_lo := Vector3(b.x, nh, b.z)
				var d_lo := Vector3(a.x, nh, a.z)
				var col := wall_col if floor_set.has(nc) else top_col.darkened(0.14)
				_add_quad(st, a, b, c_lo, d_lo, nb["n"], col)

	# 2b. 原语 C（正空间隆起巨构基座）：与外围地形合批，0 额外 DrawCall、100% 水密接地
	_append_massing_pedestals(st, massing_cells, theme, seed_salt)
	# 2c. 1B 溪谷 / 2B 街区 / 3A 地铁隧道口 / 3B 玻璃温室穹顶 / 4A 档案库洁净剖面（0 额外 DrawCall）
	if is_creek:
		_append_creek_foreshadow_overpass(st, origin, board_size, heights, creek_cells, seed_salt)
	elif is_street:
		_append_city_street_context(st, origin, board_size, street_road_cells, south_fg, dist_map, seed_salt)
	elif theme_id == SceneTheme3D.THEME_SUNKEN_METRO:
		_append_sunken_metro_context(st, origin, board_size)
	elif theme_id == SceneTheme3D.THEME_GLASS_CONSERVATORY:
		_append_glass_conservatory_context(st, origin, board_size)
	elif theme_id == SceneTheme3D.THEME_ARCHIVE_HALL:
		_append_archive_hall_context(st, origin, board_size, heights, seed_salt)

	var raw_mesh := st.commit()
	if raw_mesh != null and raw_mesh.get_surface_count() > 0:
		var smooth_mesh := Board3DAssembler._bake_mesh_uv2_smooth_normals(raw_mesh, false)
		var terrain_node := MeshInstance3D.new()
		terrain_node.name = "OuterTerrainMesh"
		terrain_node.mesh = smooth_mesh
		terrain_node.material_override = _terrain_mat
		terrain_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_container.add_child(terrain_node)

	# 3. 外围接地 3D 环景（按 8 子场景分流，避开 1B 清溪河道与 2B 主街车道）
	var scenery_skip: Dictionary = creek_cells.duplicate()
	if is_street:
		for sk_v: Variant in street_road_cells.keys():
			if int(street_road_cells[sk_v]) == 1:
				scenery_skip[sk_v] = true
		for c_v: Variant in dist_map.keys():
			if int(dist_map[c_v]) >= 3:
				scenery_skip[c_v] = true
	var scenery_count := _build_outer_scenery(act_id, theme_id, heights, dist_map, south_fg, scenery_skip, seed_salt)

	# 4. 背景透视层远景底面（Layer 2：确保双相机模式在超宽屏下也拥有无缝远景承托）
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


## 为高架悬空幕构建 38° 透视深渊背景（2A 废城街网楼群 / 4B 地下溶洞星尘水渊）。
func build_elevated_abyss(
	root: Node3D,
	origin: Vector2i,
	board_size: Vector2i,
	seed_salt: int,
	theme_id: String = SceneTheme3D.THEME_OVERPASS_DECK
) -> void:
	dispose(root)
	if root == null:
		return
	if theme_id == SceneTheme3D.THEME_CORE_SANCTUARY:
		_build_sanctuary_cavern_abyss(root, origin, board_size, seed_salt)
		return
	_container = Node3D.new()
	_container.name = "OuterTerrainContainer"
	root.add_child(_container)

	var center := Board3DAssembler.board_center_world(origin, board_size)
	var span_x := maxf(float(board_size.x) * 6.0, 92.0)
	var span_z := maxf(float(board_size.y) * 6.0, 92.0)

	# 1. 下层沉睡城市底面 + 纵横主干道/斑马线 + 远景下层交叉旧高架（Layer 2，1 DrawCall）
	var st_city := SurfaceTool.new()
	st_city.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x0 := center.x - span_x * 0.5; var x1 := center.x + span_x * 0.5
	var z0 := center.z - span_z * 0.5; var z1 := center.z + span_z * 0.5
	var base_y := -11.0
	_add_quad(st_city, Vector3(x0, base_y, z0), Vector3(x1, base_y, z0), Vector3(x1, base_y, z1), Vector3(x0, base_y, z1), Vector3.UP, Color("#24313A"))
	var road_col := Color("#192229")
	var stripe_col := Color("#3D4E58")
	for step_i in range(-5, 6):
		var rx := center.x + float(step_i) * 8.0
		_add_quad(st_city, Vector3(rx - 1.15, base_y + 0.04, z0), Vector3(rx + 1.15, base_y + 0.04, z0), Vector3(rx + 1.15, base_y + 0.04, z1), Vector3(rx - 1.15, base_y + 0.04, z1), Vector3.UP, road_col)
		_add_quad(st_city, Vector3(rx - 0.09, base_y + 0.06, z0), Vector3(rx + 0.09, base_y + 0.06, z0), Vector3(rx + 0.09, base_y + 0.06, z1), Vector3(rx - 0.09, base_y + 0.06, z1), Vector3.UP, stripe_col)
		var rz := center.z + float(step_i) * 8.0
		_add_quad(st_city, Vector3(x0, base_y + 0.04, rz - 1.15), Vector3(x1, base_y + 0.04, rz - 1.15), Vector3(x1, base_y + 0.04, rz + 1.15), Vector3(x0, base_y + 0.04, rz + 1.15), Vector3.UP, road_col)
		_add_quad(st_city, Vector3(x0, base_y + 0.06, rz - 0.09), Vector3(x1, base_y + 0.06, rz - 0.09), Vector3(x1, base_y + 0.06, rz + 0.09), Vector3(x0, base_y + 0.06, rz + 0.09), Vector3.UP, stripe_col)

	# 两条更低层级的远景旧高架桥纵横穿过深渊（增强立交层级感与纵深透视引导线）
	var via_y := -6.8
	var via_top := Color("#36454F")
	var via_side := Color("#232F38")
	var vx := center.x - float(maxi(board_size.x, 6)) * 0.45 - 5.2
	_add_quad(st_city, Vector3(vx - 1.1, via_y, z0), Vector3(vx + 1.1, via_y, z0), Vector3(vx + 1.1, via_y, z1), Vector3(vx - 1.1, via_y, z1), Vector3.UP, via_top)
	_add_quad(st_city, Vector3(vx + 1.1, via_y, z0), Vector3(vx + 1.1, via_y, z1), Vector3(vx + 1.1, via_y - 0.55, z1), Vector3(vx + 1.1, via_y - 0.55, z0), Vector3.RIGHT, via_side)
	var vz := center.z - float(maxi(board_size.y, 6)) * 0.45 - 6.0
	_add_quad(st_city, Vector3(x0, via_y - 0.4, vz - 1.0), Vector3(x1, via_y - 0.4, vz - 1.0), Vector3(x1, via_y - 0.4, vz + 1.0), Vector3(x0, via_y - 0.4, vz + 1.0), Vector3.UP, via_top)
	_add_quad(st_city, Vector3(x0, via_y - 0.4, vz + 1.0), Vector3(x1, via_y - 0.4, vz + 1.0), Vector3(x1, via_y - 0.95, vz + 1.0), Vector3(x0, via_y - 0.95, vz + 1.0), Vector3.BACK, via_side)

	var city_mat := StandardMaterial3D.new()
	city_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	city_mat.vertex_color_use_as_albedo = true
	var city_node := MeshInstance3D.new()
	city_node.name = "AbyssBackdrop"
	city_node.mesh = st_city.commit()
	city_node.material_override = city_mat
	city_node.layers = DualCameraBackdrop3D.LAYER_BACKGROUND
	city_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(city_node)

	# 2. 按街区网格排布的废弃城市建筑群（顶亮侧暗真立体方块，在 38° 透视相机下自然近大远小，1 DrawCall）
	var items: Array[Dictionary] = []
	for gy in range(-4, 5):
		for gx in range(-4, 5):
			var block_cx := center.x + (float(gx) + 0.5) * 8.0
			var block_cz := center.z + (float(gy) + 0.5) * 8.0
			var dist_c := Vector2(block_cx - center.x, block_cz - center.z).length()
			# 每个街区放入 2 栋错落楼体，靠近主高架正下方偏矮、外围高楼耸立形成天际线
			for sub in range(2):
				var h1 := DecorPreset.hash_01(gx * 13 + sub * 7, gy * 17 + 3, seed_salt ^ 0xAB15)
				var h2 := DecorPreset.hash_01(gx * 29 + sub * 11, gy * 19 + 5, seed_salt ^ 0xAB27)
				var ox := ( -1.55 if sub == 0 else 1.55 ) + (h1 - 0.5) * 0.9
				var oz := ( -1.25 if (gx + gy + sub) % 2 == 0 else 1.25 ) + (h2 - 0.5) * 0.9
				var wx := block_cx + ox
				var wz := block_cz + oz
				var bw := 2.0 + h1 * 1.45
				var bd := 1.9 + h2 * 1.35
				var is_outer := dist_c > maxf(float(board_size.x), float(board_size.y)) * 0.65 + 4.0
				var bh := (3.2 + h1 * 4.4) if is_outer else (1.9 + h2 * 2.2)
				var tone := (0.28 if is_outer else 0.24) + h1 * 0.08
				items.append({
					"pos": Vector3(wx, base_y + bh * 0.5, wz),
					"scale": Vector3(bw, bh, bd),
					"color": Color(tone, tone * 1.15, tone * 1.28, 1.0),
				})
				# 屋顶水箱 / 机房方块
				if h2 < 0.62:
					items.append({
						"pos": Vector3(wx + bw * 0.16, base_y + bh + 0.28, wz - bd * 0.14),
						"scale": Vector3(bw * 0.36, 0.56, bd * 0.34),
						"color": Color(tone * 1.15, tone * 1.28, tone * 1.38, 1.0),
					})

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _build_shaded_building_mesh()
	mm.instance_count = items.size()
	for i in range(items.size()):
		var it: Dictionary = items[i]
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(it["scale"]), it["pos"]))
		mm.set_instance_color(i, it["color"])
	var b_mat := StandardMaterial3D.new()
	b_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	b_mat.vertex_color_use_as_albedo = true
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "AbyssBuildingsMMI"
	mmi.multimesh = mm
	mmi.material_override = b_mat
	mmi.layers = DualCameraBackdrop3D.LAYER_BACKGROUND
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(mmi)


## 预烘焙顶面受光、侧面冷暗的单位立方体，使无光 Unshaded 远景大楼在透视相机下自带清晰 3D 体积感。
static func _build_shaded_building_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := 0.5
	var top_c := Color(1.18, 1.20, 1.22, 1.0)
	var east_c := Color(0.92, 0.96, 1.00, 1.0)
	var south_c := Color(0.76, 0.82, 0.88, 1.0)
	var west_c := Color(0.64, 0.70, 0.78, 1.0)
	var north_c := Color(0.72, 0.78, 0.84, 1.0)
	_add_quad(st, Vector3(-h, h, -h), Vector3(h, h, -h), Vector3(h, h, h), Vector3(-h, h, h), Vector3.UP, top_c)
	_add_quad(st, Vector3(-h, h, h), Vector3(h, h, h), Vector3(h, -h, h), Vector3(-h, -h, h), Vector3.BACK, south_c)
	_add_quad(st, Vector3(h, h, -h), Vector3(-h, h, -h), Vector3(-h, -h, -h), Vector3(h, -h, -h), Vector3.FORWARD, north_c)
	_add_quad(st, Vector3(-h, h, -h), Vector3(-h, h, h), Vector3(-h, -h, h), Vector3(-h, -h, -h), Vector3.LEFT, west_c)
	_add_quad(st, Vector3(h, h, h), Vector3(h, h, -h), Vector3(h, -h, -h), Vector3(h, -h, h), Vector3.RIGHT, east_c)
	return st.commit()


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_terrain_mat, _scenery_mat]:
		if m != null:
			out.append(m)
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
	# 第 1 幕自然林地关闭逐格黑线描边（保留棋盘自身炭墨边界），2B 街区用极轻描边，其余建筑幕保留轻描边
	var is_city_street := (str(theme.get("id", "")) == SceneTheme3D.THEME_CITY_STREET)
	if act_id == 1:
		_terrain_mat.next_pass = null
	else:
		_terrain_mat.next_pass = Stage3DMToon.make_outline_pass({
			"outline_width": Stage3DMToon.OUTLINE_TERRAIN * (0.28 if is_city_street else 0.42),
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
	creek_cells: Dictionary,
	seed_salt: int
) -> int:
	var glb_path := ""
	var density := 0.34
	var min_d := 2
	match theme_id:
		SceneTheme3D.THEME_CITY_STREET:
			glb_path = Props3DView.GLB_ACT1_TREE_1X1
			density = 0.22
			min_d = 1
		SceneTheme3D.THEME_GLASS_CONSERVATORY:
			glb_path = Props3DView.GLB_ACT1_TREE_1X1
			density = 0.28
			min_d = 2
		_:
			match act_id:
				1:
					glb_path = Props3DView.GLB_ACT1_TREE_1X1
					density = 0.42
					min_d = 2
				3:
					glb_path = Props3DView.GLB_ACT3_STEEL_1X1
					density = 0.14
					min_d = 2
				4:
					glb_path = Props3DView.GLB_ACT4_SERVER_1X1
					density = 0.15
					min_d = 2
				_:
					return 0

	var placements: Array[Dictionary] = []
	for c_var: Variant in heights.keys():
		var c: Vector2i = c_var as Vector2i
		if south_fg.has(c) or creek_cells.has(c):
			continue
		var d_board: int = int(dist_map[c])
		if d_board < min_d or d_board > 5:
			continue
		if (c.x + c.y) % 2 != 0 and act_id != 1:
			continue
		var r := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE1)
		if r >= density:
			continue
		var h: float = float(heights[c])
		var jx := (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE2) - 0.5) * 0.36
		var jz := (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE3) - 0.5) * 0.36
		var yaw := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE4) * TAU
		var sc := (0.95 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5CE5) * 0.45) if act_id == 1 else (0.85 + r * 0.25)
		var dim := clampf(1.0 - float(d_board - 2) * 0.14, 0.52, 0.92)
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
		# 2B 废弃都市街区：全平地面延展人行道，绝不悬空成坑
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
		var base := Color("#6E6B64") if d_board <= 2 else Color("#5E4842")
		return Color(base.r * fade * (0.95 + n * 0.10), base.g * fade * (0.95 + n * 0.10), base.b * fade * (0.95 + n * 0.10), 1.0)
	if theme_id == SceneTheme3D.THEME_GLASS_CONSERVATORY:
		var base := Color("#2E4B40") if d_board <= 2 else Color("#223831")
		return Color(base.r * fade, base.g * fade, base.b * fade, 1.0)
	match act_id:
		1:
			var base: Color = theme.get("outer_fg_color", Color("#4C5F42")) if is_fg else theme.get("outer_top_color", Color("#3D5236"))
			return Color(base.r * fade * (0.94 + n * 0.12), base.g * fade * (0.94 + n * 0.12), base.b * fade * (0.94 + n * 0.12), 1.0)
		3:
			var base := Color("#3E4B52") if d_board <= 2 else Color("#2C3840")
			return Color(base.r * fade, base.g * fade, base.b * fade, 1.0)
		_:
			var base := Color("#6D777A") if d_board <= 1 else Color("#433F3A")
			return Color(base.r * fade, base.g * fade, base.b * fade, 1.0)


static func _wall_color_for_theme(act_id: int, theme: Dictionary) -> Color:
	if theme.has("outer_wall_color"):
		return theme["outer_wall_color"] as Color
	match act_id:
		1: return Color("#4A523F")
		3: return Color("#3F4E54")
		_: return Color("#5D666A")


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
		# 相邻格同为隆起台地时边缘平齐无缝衔接，否则向内收窄形成柔和斜坡土丘（绝不形成硬直方块高崖）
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


## 4B 核心圣殿专属地下溶洞星尘水渊背景（Layer 2，2 DrawCalls）。
func _build_sanctuary_cavern_abyss(root: Node3D, origin: Vector2i, board_size: Vector2i, seed_salt: int) -> void:
	_container = Node3D.new()
	_container.name = "OuterTerrainContainer"
	root.add_child(_container)

	var center := Board3DAssembler.board_center_world(origin, board_size)
	var span := maxf(float(maxi(board_size.x, board_size.y)) * 6.0, 92.0)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x0 := center.x - span * 0.5; var x1 := center.x + span * 0.5
	var z0 := center.z - span * 0.5; var z1 := center.z + span * 0.5
	var water_y := -10.5
	_add_quad(st, Vector3(x0, water_y, z0), Vector3(x1, water_y, z0), Vector3(x1, water_y, z1), Vector3(x0, water_y, z1), Vector3.UP, Color("#0A1722"))
	# 幽蓝细腻菱形星尘水光斑点（避免方块像素感）
	for i in range(64):
		var hx := DecorPreset.hash_01(i * 13, 7, seed_salt ^ 0x57A8)
		var hz := DecorPreset.hash_01(i * 23, 11, seed_salt ^ 0x57B9)
		var px := center.x + (hx - 0.5) * span * 0.42
		var pz := center.z + (hz - 0.5) * span * 0.42
		var r := 0.08 + DecorPreset.hash_01(i, 3, seed_salt) * 0.11
		var c_dot := Color("#5FD8E8") if (i % 3 == 0) else Color("#3E8EA8")
		_add_quad(st, Vector3(px, water_y + 0.04, pz - r), Vector3(px + r, water_y + 0.04, pz),
				Vector3(px, water_y + 0.04, pz + r), Vector3(px - r, water_y + 0.04, pz),
				Vector3.UP, c_dot)

	# 远景同心洁白圣殿石拱环廊剪影 + 幽暗溶洞岩壁柱（呼应 ARTBOOK_4B_CoreSanctuary.jpg）
	var arch_col := Color("#5B707B")
	var arch_top := Color("#8398A2")
	var rock_col := Color("#121F2A")
	var ring_r := maxf(float(maxi(board_size.x, board_size.y)) * 0.85, 10.2)
	var pillar_n := 14
	for i in range(pillar_n):
		var ang := TAU * float(i) / float(pillar_n)
		var px := center.x + cos(ang) * ring_r
		var pz := center.z + sin(ang) * ring_r
		_add_box_colored(st, Vector3(px, water_y + 4.8, pz), Vector3(1.15, 9.6, 1.15), arch_col)
		_add_box_colored(st, Vector3(px, water_y + 9.4, pz), Vector3(1.65, 0.72, 1.65), arch_top)
		# 外环溶洞岩柱剪影
		var rx := center.x + cos(ang + 0.22) * (ring_r + 5.8)
		var rz := center.z + sin(ang + 0.22) * (ring_r + 5.8)
		var rh := 11.5 + DecorPreset.hash_01(i, 17, seed_salt ^ 0x4B02) * 5.5
		_add_box_colored(st, Vector3(rx, water_y + rh * 0.5, rz), Vector3(4.2, rh, 3.8), rock_col)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	var bg_node := MeshInstance3D.new()
	bg_node.name = "AbyssBackdrop"
	bg_node.mesh = st.commit()
	bg_node.material_override = mat
	bg_node.layers = DualCameraBackdrop3D.LAYER_BACKGROUND
	bg_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(bg_node)


static func _classify_outer_creek_cell(c: Vector2i, origin: Vector2i, board_size: Vector2i, seed_salt: int) -> int:
	# 一条斜穿外围北侧山谷的清晰蜿蜒山溪（避开棋盘可走区，南岸低缓不遮挡水面）
	var cx := float(origin.x) + float(board_size.x) * 0.5
	var cz := float(origin.y) - 1.9
	var phase := DecorPreset.hash_01(origin.x, origin.y, seed_salt ^ 0x1B01) * TAU
	var wave_z := cz + sin(float(c.x - cx) * 0.34 + phase) * 0.95
	var dist := absf(float(c.y) - wave_z)
	if dist <= 0.92:
		return 1 # 主河道清溪
	if dist <= 1.85:
		return 2 # 鹅卵石浅滩
	return 0


static func _append_creek_foreshadow_overpass(
	st: SurfaceTool,
	origin: Vector2i,
	board_size: Vector2i,
	heights: Dictionary,
	creek_cells: Dictionary,
	seed_salt: int
) -> void:
	# 1. 清溪河道白色手绘水沫流纹（极薄贴水面）
	for c_v: Variant in creek_cells.keys():
		if int(creek_cells[c_v]) != 1:
			continue
		var c: Vector2i = c_v as Vector2i
		var h := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xF0A1)
		if h < 0.72:
			var wx := float(c.x) + (h - 0.35) * 0.42
			var wz := float(c.y) + (DecorPreset.hash_01(c.x + 5, c.y, seed_salt ^ 0xF0A2) - 0.5) * 0.32
			_add_quad(st, Vector3(wx - 0.30, 0.105, wz - 0.065), Vector3(wx + 0.30, 0.105, wz - 0.065),
					Vector3(wx + 0.25, 0.105, wz + 0.065), Vector3(wx - 0.25, 0.105, wz + 0.065),
					Vector3.UP, Color("#D8F3F1"))

	# 2. 东北侧远坡探出的 3 座爬藤废弃高架桥墩 + 断裂箱梁（避开顶栏中央标题，直接呼应 ARTBOOK_1B 预告第 2 幕）
	var ridge_z := float(origin.y) - 3.3
	var span_w := maxf(float(board_size.x), 7.0)
	var start_x := float(origin.x) + span_w * 0.54
	var pier_count := 3
	var pier_step := maxf(span_w * 0.22, 2.15)
	var concrete_col := Color("#838B88")
	var deck_col := Color("#919892")
	var vine_col := Color("#3E6337")
	var deck_y := 1.92
	for i in range(pier_count):
		var px := start_x + float(i) * pier_step
		var pz := ridge_z - float(i) * 0.28
		var base_cell := Vector2i(int(round(px)), int(round(pz)))
		var base_y: float = float(heights.get(base_cell, 0.45))
		var h := maxf(deck_y - base_y, 1.0)
		_add_box_colored(st, Vector3(px, base_y + h * 0.5, pz), Vector3(0.52, h, 0.48), concrete_col)
		_add_box_colored(st, Vector3(px, deck_y - 0.14, pz), Vector3(0.84, 0.22, 0.68), concrete_col.lightened(0.06))
		_add_box_colored(st, Vector3(px + 0.14, base_y + h * 0.58, pz + 0.26), Vector3(0.20, h * 0.55, 0.08), vine_col)
	# 连接前两座桥墩的断裂高架桥面板（第三座处自然折断留缺口）
	var seg_mid_x := start_x + pier_step * 0.65
	var seg_mid_z := ridge_z - 0.18
	_add_box_colored(st, Vector3(seg_mid_x, deck_y + 0.14, seg_mid_z), Vector3(pier_step * 1.44, 0.30, 0.88), deck_col)
	_add_box_colored(st, Vector3(seg_mid_x - 0.25, deck_y + 0.32, seg_mid_z + 0.10), Vector3(pier_step * 0.84, 0.10, 0.72), vine_col)


## 2B 废弃都市街区外围：大道黄虚线延展 + 沿街低矮红砖/混凝土商铺 + 北端远景玻璃温室穹顶（预告第 3 幕）。
static func _append_city_street_context(
	st: SurfaceTool,
	origin: Vector2i,
	board_size: Vector2i,
	street_road_cells: Dictionary,
	south_fg: Dictionary,
	dist_map: Dictionary,
	seed_salt: int
) -> void:
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var board_cz := float(origin.y) + float(maxi(board_size.y, 1)) * 0.5 - 0.5
	var dash_col := Color("#C2B078")
	var brick_palette := [Color("#8F5D4E"), Color("#9B725D"), Color("#7E7A70"), Color("#866858")]
	var trim_col := Color("#AEA89C")
	var win_col := Color("#2B3438")
	var vine_col := Color("#46693E")

	# 1. 延展大道中心褪色黄虚线
	for c_v: Variant in street_road_cells.keys():
		if int(street_road_cells[c_v]) != 1:
			continue
		var c: Vector2i = c_v as Vector2i
		if absf(float(c.x) - board_cx) <= 0.6 and (absi(c.y) % 2 == 0):
			_add_quad(st, Vector3(board_cx - 0.07, 0.032, float(c.y) - 0.30),
					Vector3(board_cx + 0.07, 0.032, float(c.y) - 0.30),
					Vector3(board_cx + 0.07, 0.032, float(c.y) + 0.30),
					Vector3(board_cx - 0.07, 0.032, float(c.y) + 0.30), Vector3.UP, dash_col)
		elif absf(float(c.y) - board_cz) <= 0.6 and (absi(c.x) % 2 == 0):
			_add_quad(st, Vector3(float(c.x) - 0.30, 0.032, board_cz - 0.07),
					Vector3(float(c.x) + 0.30, 0.032, board_cz - 0.07),
					Vector3(float(c.x) + 0.30, 0.032, board_cz + 0.07),
					Vector3(float(c.x) - 0.30, 0.032, board_cz + 0.07), Vector3.UP, dash_col)

	# 2. 沿街低矮红砖/混凝土残破商铺立面（仅在 d>=3 且非南前景、非道路处生成，绝不遮挡棋盘）
	for c_v: Variant in dist_map.keys():
		var c: Vector2i = c_v as Vector2i
		var d_b: int = int(dist_map[c])
		if d_b < 3 or d_b > 4 or south_fg.has(c):
			continue
		if float(c.y) > board_cz + float(board_size.y) * 0.45 and d_b < 4:
			continue
		if street_road_cells.has(c) and int(street_road_cells[c]) == 1:
			continue
		if (c.x + c.y) % 2 != 0:
			continue
		var h1 := DecorPreset.hash_01(c.x * 13, c.y * 19, seed_salt ^ 0x2B55)
		if h1 > 0.72:
			continue
		var bw := 1.45 + h1 * 0.45
		var bd := 1.35 + DecorPreset.hash_01(c.x, c.y + 7, seed_salt ^ 0x2B56) * 0.35
		var bh := 1.15 + h1 * 0.95
		var b_col: Color = brick_palette[absi(c.x * 7 + c.y * 11) % brick_palette.size()]
		var cx := float(c.x)
		var cz := float(c.y)
		_add_box_colored(st, Vector3(cx, bh * 0.5, cz), Vector3(bw, bh, bd), b_col)
		# 檐口女儿墙与门楣条
		_add_box_colored(st, Vector3(cx, bh + 0.06, cz), Vector3(bw + 0.10, 0.12, bd + 0.10), trim_col)
		# 朝南深色破窗示意
		_add_box_colored(st, Vector3(cx - bw * 0.22, bh * 0.58, cz + bd * 0.51), Vector3(0.32, 0.36, 0.04), win_col)
		_add_box_colored(st, Vector3(cx + bw * 0.22, bh * 0.58, cz + bd * 0.51), Vector3(0.32, 0.36, 0.04), win_col)
		if h1 < 0.38:
			_add_box_colored(st, Vector3(cx + bw * 0.36, bh * 0.42, cz + bd * 0.53), Vector3(0.18, bh * 0.72, 0.06), vine_col)

	# 3. 北侧大道尽头的第 3 幕玻璃温室穹顶预告地标（避开顶栏中央标题，呼应 ARTBOOK_2B_CityStreet.jpg）
	var dome_z := float(origin.y) - 3.6
	var iron_col := Color("#355249")
	var glass_col := Color("#7FA8A5")
	_add_box_colored(st, Vector3(board_cx, 0.55, dome_z), Vector3(4.2, 1.10, 2.2), glass_col)
	_add_box_colored(st, Vector3(board_cx, 1.16, dome_z), Vector3(4.4, 0.14, 2.4), iron_col)
	_add_box_colored(st, Vector3(board_cx, 1.62, dome_z), Vector3(2.8, 0.80, 1.8), glass_col.lightened(0.08))
	_add_box_colored(st, Vector3(board_cx, 2.15, dome_z), Vector3(1.5, 0.38, 1.2), glass_col.lightened(0.14))
	for rx: float in [-1.6, -0.8, 0.0, 0.8, 1.6]:
		_add_box_colored(st, Vector3(board_cx + rx, 0.62, dome_z + 1.12), Vector3(0.10, 1.24, 0.08), iron_col)


## 3A 沉没地铁站北壁：漆黑拱形隧道洞口 + 混凝土拱圈包边 + 站台工字钢立柱与锈蚀横梁（呼应 ARTBOOK_3A）。
static func _append_sunken_metro_context(st: SurfaceTool, origin: Vector2i, board_size: Vector2i) -> void:
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var wall_z := float(origin.y) - 1.35
	var arch_concrete := Color("#546268")
	var rust_steel := Color("#5D4E46")
	var void_col := Color("#0B1115")

	# 右偏拱形地铁隧道入口（避开顶栏标题视觉中心）
	var tx := board_cx + float(board_size.x) * 0.18
	_add_box_colored(st, Vector3(tx, 1.35, wall_z - 0.35), Vector3(2.8, 1.85, 0.65), arch_concrete)
	_add_box_colored(st, Vector3(tx, 1.28, wall_z + 0.01), Vector3(2.1, 1.50, 0.08), void_col)
	_add_box_colored(st, Vector3(tx, 2.12, wall_z + 0.04), Vector3(2.6, 0.24, 0.18), arch_concrete.lightened(0.08))
	_add_box_colored(st, Vector3(tx, 2.34, wall_z - 0.18), Vector3(3.1, 0.22, 0.90), arch_concrete)

	# 沿北壁等距排列的生锈工字钢站厅立柱与顶梁
	var span_w := maxi(board_size.x, 6)
	var step := 3
	var x := origin.x + 1
	while x < origin.x + span_w - 1:
		if absf(float(x) - tx) > 1.8:
			_add_box_colored(st, Vector3(float(x), 1.55, wall_z + 0.18), Vector3(0.24, 1.75, 0.22), rust_steel)
			_add_box_colored(st, Vector3(float(x), 2.38, wall_z + 0.02), Vector3(0.28, 0.18, 0.72), rust_steel.lightened(0.08))
		x += step
	# 顶部锈蚀钢桁横梁（抬至隧道拱顶之上，绝不横切遮挡洞口）
	_add_box_colored(st, Vector3(board_cx, 2.58, wall_z + 0.12), Vector3(float(span_w) + 1.0, 0.14, 0.18), rust_steel)


## 3B 坍塌玻璃温室北/侧高台：墨绿铁艺弧形玻璃墙骨 + 相邻穹顶剪影 + 第 4 幕洁白地下档案库入口预告（呼应 ARTBOOK_3B）。
static func _append_glass_conservatory_context(st: SurfaceTool, origin: Vector2i, board_size: Vector2i) -> void:
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var wall_z := float(origin.y) - 2.1
	var iron_col := Color("#2B483E")
	var glass_col := Color("#74A29F")
	var vine_col := Color("#3E623D")
	var archive_white := Color("#C9D3D4")
	var archive_door := Color("#233238")
	var span_w := float(maxi(board_size.x, 6))

	# 1. 北壁两侧墨绿铁艺玻璃温室墙框架
	for side: float in [-1.0, 1.0]:
		var sx := board_cx + side * (span_w * 0.34)
		_add_box_colored(st, Vector3(sx, 1.32, wall_z), Vector3(span_w * 0.36, 1.28, 0.18), glass_col)
		_add_box_colored(st, Vector3(sx, 1.98, wall_z), Vector3(span_w * 0.38, 0.12, 0.24), iron_col)
		_add_box_colored(st, Vector3(sx, 0.72, wall_z), Vector3(span_w * 0.38, 0.16, 0.26), iron_col)
		for k in range(-1, 2):
			_add_box_colored(st, Vector3(sx + float(k) * (span_w * 0.11), 1.34, wall_z + 0.08), Vector3(0.09, 1.32, 0.10), iron_col)
		# 攀附绿藤
		_add_box_colored(st, Vector3(sx + side * 0.45, 1.56, wall_z + 0.14), Vector3(0.42, 0.34, 0.08), vine_col)

	# 2. 北壁中央泥土断面中的第 4 幕洁白地下档案库入口门框（预告第 4 幕！）
	var ex := board_cx
	_add_box_colored(st, Vector3(ex, 1.30, wall_z - 0.10), Vector3(2.2, 1.28, 0.65), archive_white)
	_add_box_colored(st, Vector3(ex, 1.98, wall_z + 0.05), Vector3(2.4, 0.18, 0.85), archive_white.darkened(0.08))
	_add_box_colored(st, Vector3(ex, 1.18, wall_z + 0.24), Vector3(1.22, 0.98, 0.06), archive_door)
	_add_box_colored(st, Vector3(ex - 0.76, 1.20, wall_z + 0.25), Vector3(0.08, 0.24, 0.04), Color("#45D8E8"))
	_add_box_colored(st, Vector3(ex + 0.76, 1.20, wall_z + 0.25), Vector3(0.08, 0.24, 0.04), Color("#45D8E8"))

	# 3. 东北侧外围相邻玻璃穹顶剪影
	var dx := board_cx + span_w * 0.46
	var dz := wall_z - 1.5
	_add_box_colored(st, Vector3(dx, 1.95, dz), Vector3(2.6, 0.95, 1.6), glass_col.darkened(0.08))
	_add_box_colored(st, Vector3(dx, 2.48, dz), Vector3(1.6, 0.42, 1.1), glass_col)


## 4A 地下档案厅：建筑解剖剖面风 — 洁净冷白高墙（带淡青状态灯槽与观测窗）+ 外圈深暖褐岩层剖面（呼应 ARTBOOK_4A）。
static func _append_archive_hall_context(
	st: SurfaceTool,
	origin: Vector2i,
	board_size: Vector2i,
	_heights: Dictionary,
	seed_salt: int
) -> void:
	var board_cx := float(origin.x) + float(maxi(board_size.x, 1)) * 0.5 - 0.5
	var wall_z := float(origin.y) - 1.35
	var span_w := float(maxi(board_size.x, 6))
	var panel_col := Color("#C2CBCB")
	var strip_col := Color("#53C8DA")
	var win_frame := Color("#5B676D")
	var win_glass := Color("#304B56")
	var rock_col := Color("#52453A")

	# 1. 北壁连续洁净白墙板 + 淡青灯槽 + 玻璃观测窗
	_add_box_colored(st, Vector3(board_cx, 1.48, wall_z - 0.16), Vector3(span_w + 1.8, 1.05, 0.28), panel_col)
	_add_box_colored(st, Vector3(board_cx, 1.96, wall_z + 0.01), Vector3(span_w + 1.6, 0.07, 0.06), strip_col)
	for side: float in [-1.0, 1.0]:
		var wx := board_cx + side * (span_w * 0.30)
		_add_box_colored(st, Vector3(wx, 1.46, wall_z + 0.01), Vector3(1.9, 0.62, 0.08), win_frame)
		_add_box_colored(st, Vector3(wx, 1.46, wall_z + 0.05), Vector3(1.66, 0.44, 0.04), win_glass)

	# 2. 档案厅外圈深暖褐岩层剖面起伏棱脊（呼应 ARTBOOK_4A 剖面岩壳）
	for i in range(10):
		var rx := float(origin.x) - 1.5 + float(i) * (span_w + 3.0) / 9.0
		var h_r := DecorPreset.hash_01(i * 17, origin.y, seed_salt ^ 0x4A01)
		var rz := wall_z - 1.35 - h_r * 0.85
		var rh := 1.05 + h_r * 0.72
		_add_box_colored(st, Vector3(rx, 1.2 + rh * 0.5, rz), Vector3(1.35 + h_r * 0.65, rh, 1.05), rock_col.darkened(h_r * 0.14))


static func _add_box_colored(st: SurfaceTool, center: Vector3, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	var x0 := center.x - h.x; var x1 := center.x + h.x
	var y0 := center.y - h.y; var y1 := center.y + h.y
	var z0 := center.z - h.z; var z1 := center.z + h.z
	_add_quad(st, Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(x0, y1, z1), Vector3.UP, col)
	var side := col.darkened(0.14)
	_add_quad(st, Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3.BACK, side)
	_add_quad(st, Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3.FORWARD, side)
	_add_quad(st, Vector3(x0, y1, z0), Vector3(x0, y1, z1), Vector3(x0, y0, z1), Vector3(x0, y0, z0), Vector3.LEFT, side)
	_add_quad(st, Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3.RIGHT, side)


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
