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
	var shadow_tint: Color = config.get("shadow_tint", Color("#2A3328"))
	var seed_salt: int = int(config.get("seed_salt", 1))

	_ensure_materials(act_id, shadow_tint)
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
			var h := _compute_outer_height(c, act_id, d_board, fg_dist, seed_salt)
			heights[c] = h
			if fg_dist > 0:
				south_fg[c] = true

	_outer_cell_count = heights.size()

	# 2. 构建 100% 数学水密连续网格（每格顶面 + 与更低邻格间的闭合立面）
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for c_var: Variant in heights.keys():
		var c: Vector2i = c_var as Vector2i
		var h: float = float(heights[c])
		var d_board: int = int(dist_map[c])
		var top_col := _top_color_for_cell(c, act_id, d_board, south_fg.has(c), seed_salt)
		var wall_col := _wall_color_for_act(act_id, d_board)
		var x0 := float(c.x) - 0.5
		var x1 := float(c.x) + 0.5
		var z0 := float(c.y) - 0.5
		var z1 := float(c.y) + 0.5

		# 顶面
		_add_quad(st, Vector3(x0, h, z0), Vector3(x1, h, z0), Vector3(x1, h, z1), Vector3(x0, h, z1), Vector3.UP, top_col)

		# 四方向闭合立面（仅当本格严格高于邻格时绘制，确保零重面、零穿透、100% 水密）
		var neighbors := [
			{"dir": Vector2i.UP,    "a": Vector3(x1, h, z0), "b": Vector3(x0, h, z0), "n": Vector3.FORWARD},
			{"dir": Vector2i.DOWN,  "a": Vector3(x0, h, z1), "b": Vector3(x1, h, z1), "n": Vector3.BACK},
			{"dir": Vector2i.LEFT,  "a": Vector3(x0, h, z0), "b": Vector3(x0, h, z1), "n": Vector3.LEFT},
			{"dir": Vector2i.RIGHT, "a": Vector3(x1, h, z1), "b": Vector3(x1, h, z0), "n": Vector3.RIGHT},
		]
		for nb: Dictionary in neighbors:
			var nc: Vector2i = c + (nb["dir"] as Vector2i)
			var nh: float
			if floor_set.has(nc):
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

	var raw_mesh := st.commit()
	if raw_mesh != null and raw_mesh.get_surface_count() > 0:
		var smooth_mesh := Board3DAssembler._bake_mesh_uv2_smooth_normals(raw_mesh, false)
		var terrain_node := MeshInstance3D.new()
		terrain_node.name = "OuterTerrainMesh"
		terrain_node.mesh = smooth_mesh
		terrain_node.material_override = _terrain_mat
		terrain_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_container.add_child(terrain_node)

	# 3. 外围接地 3D 环景（Act 1 真低模密林树群 / Act 3 地铁钢柱 / Act 4 档案罐剪影）
	var scenery_count := _build_outer_scenery(act_id, heights, dist_map, south_fg, seed_salt)

	return {
		"outer_cells": _outer_cell_count,
		"scenery_count": scenery_count,
	}


## 为高架悬空幕构建多层次深渊废城街网与破败楼群（2 DrawCalls，取代单调灰块）。
func build_elevated_abyss(root: Node3D, origin: Vector2i, board_size: Vector2i, seed_salt: int) -> void:
	dispose(root)
	if root == null:
		return
	_container = Node3D.new()
	_container.name = "OuterTerrainContainer"
	root.add_child(_container)

	var center := Board3DAssembler.board_center_world(origin, board_size)
	var span_x := maxf(float(board_size.x) * 3.8, 52.0)
	var span_z := maxf(float(board_size.y) * 3.8, 52.0)

	# 1. 下层沉睡城市底面 + 交错暗蓝灰街道网（1 DrawCall）
	var st_city := SurfaceTool.new()
	st_city.begin(Mesh.PRIMITIVE_TRIANGLES)
	var x0 := center.x - span_x * 0.5; var x1 := center.x + span_x * 0.5
	var z0 := center.z - span_z * 0.5; var z1 := center.z + span_z * 0.5
	var base_y := -6.5
	_add_quad(st_city, Vector3(x0, base_y, z0), Vector3(x1, base_y, z0), Vector3(x1, base_y, z1), Vector3(x0, base_y, z1), Vector3.UP, Color(0.14, 0.19, 0.22, 1.0))
	var road_col := Color(0.10, 0.14, 0.17, 1.0)
	for step_i in range(-3, 4):
		var rx := center.x + float(step_i) * 7.5
		_add_quad(st_city, Vector3(rx - 0.85, base_y + 0.03, z0), Vector3(rx + 0.85, base_y + 0.03, z0), Vector3(rx + 0.85, base_y + 0.03, z1), Vector3(rx - 0.85, base_y + 0.03, z1), Vector3.UP, road_col)
		var rz := center.z + float(step_i) * 7.5
		_add_quad(st_city, Vector3(x0, base_y + 0.03, rz - 0.85), Vector3(x1, base_y + 0.03, rz - 0.85), Vector3(x1, base_y + 0.03, rz + 0.85), Vector3(x0, base_y + 0.03, rz + 0.85), Vector3.UP, road_col)

	var city_mat := StandardMaterial3D.new()
	city_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	city_mat.vertex_color_use_as_albedo = true
	var city_node := MeshInstance3D.new()
	city_node.name = "AbyssBackdrop"
	city_node.mesh = st_city.commit()
	city_node.material_override = city_mat
	city_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(city_node)

	# 2. 多高度废弃城市楼群与屋顶结构（1 MultiMesh DrawCall，严格避开棋盘正下方防抢戏）
	var half_x := float(maxi(board_size.x, 4)) * 0.5 + 2.8
	var half_z := float(maxi(board_size.y, 4)) * 0.5 + 2.6
	var items: Array[Dictionary] = []
	for ring in range(2):
		var count := 16 if ring == 0 else 20
		var r_off := 2.4 if ring == 0 else 6.8
		for i in range(count):
			var ang := TAU * float(i) / float(count) + (0.14 if ring == 0 else 0.31)
			var h := DecorPreset.hash_01(i + ring * 31, board_size.x, seed_salt ^ 0xAB15)
			var wx := center.x + cos(ang) * (half_x + r_off + h * 1.8)
			var wz := center.z + sin(ang) * (half_z + r_off + h * 1.6)
			var bw := 1.9 + DecorPreset.hash_01(i, 3, seed_salt) * 1.6
			var bd := 1.8 + DecorPreset.hash_01(i, 7, seed_salt) * 1.5
			var bh := (2.0 if ring == 0 else 2.8) + DecorPreset.hash_01(i, 11, seed_salt) * 1.6
			var tone := (0.18 if ring == 0 else 0.155) + h * 0.045
			items.append({
				"pos": Vector3(wx, base_y + bh * 0.5, wz),
				"scale": Vector3(bw, bh, bd),
				"color": Color(tone, tone * 1.18, tone * 1.30, 1.0),
			})
			# 屋顶小水箱/女儿墙方块增加建筑轮廓层次
			if h < 0.55:
				items.append({
					"pos": Vector3(wx + bw * 0.18, base_y + bh + 0.25, wz - bd * 0.16),
					"scale": Vector3(bw * 0.36, 0.50, bd * 0.34),
					"color": Color(tone * 1.12, tone * 1.26, tone * 1.36, 1.0),
				})

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	mm.mesh = box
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
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(mmi)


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


func _ensure_materials(act_id: int, shadow_tint: Color) -> void:
	var noise_tex := Stage3DTextures.get_seamless_noise_texture()
	if _terrain_mat == null:
		_terrain_mat = ShaderMaterial.new()
		_terrain_mat.shader = TERRAIN_SHADER
		_terrain_mat.set_shader_parameter("noise_tex", noise_tex)
		_terrain_mat.set_shader_parameter("base_color", Color.WHITE)
		_terrain_mat.set_shader_parameter("use_vertex_color", true)
		_terrain_mat.set_shader_parameter("grid_line_strength", 0.0)
		_terrain_mat.set_shader_parameter("use_surface_sdf", false)
		_terrain_mat.next_pass = Stage3DMToon.make_outline_pass({
			"outline_width": Stage3DMToon.OUTLINE_TERRAIN * 0.78,
			"use_uv2_normal": true,
			"outline_color_mode": 0.0,
			"outline_color": Color("#1A2220"),
		})
	_terrain_mat.set_shader_parameter("act_style", act_id)
	_terrain_mat.set_shader_parameter("shadow_tint", shadow_tint)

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
	heights: Dictionary,
	dist_map: Dictionary,
	south_fg: Dictionary,
	seed_salt: int
) -> int:
	var glb_path := ""
	var density := 0.34
	var min_d := 2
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
		if south_fg.has(c):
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


static func _compute_outer_height(c: Vector2i, act_id: int, d_board: int, fg_dist: int, seed_salt: int) -> float:
	if fg_dist == 1:
		return 0.14
	if fg_dist == 2:
		return 0.24
	if fg_dist == 3:
		return 0.42
	var n := DecorPreset.fbm_value_2d(float(c.x) * 0.22, float(c.y) * 0.22, seed_salt ^ 0x7E12)
	match act_id:
		1:
			# 密林自然起伏林地土坡（远端缓升，边缘略收敛）
			var hill := (n - 0.35) * 0.65 * float(mini(d_board, 3)) * 0.45
			return clampf(BASIN_BASE_HEIGHT + hill, 0.92, 1.65)
		3:
			# 沉没地铁站厅阶梯高台
			return BASIN_BASE_HEIGHT if d_board <= 2 else 1.38
		_:
			# 第 4 幕地下档案库建筑岩层剖面（1 格白混凝土厚墙 + 外围深岩层顶面）
			return BASIN_BASE_HEIGHT if d_board <= 1 else 1.26


static func _top_color_for_cell(c: Vector2i, act_id: int, d_board: int, is_fg: bool, seed_salt: int) -> Color:
	var n := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xC010)
	var fade := clampf(1.0 - float(maxi(d_board - 2, 0)) * 0.11, 0.56, 1.0)
	match act_id:
		1:
			var base := Color("#3D5236") if not is_fg else Color("#4C5F42")
			return Color(base.r * fade * (0.94 + n * 0.12), base.g * fade * (0.94 + n * 0.12), base.b * fade * (0.94 + n * 0.12), 1.0)
		3:
			var base := Color("#3E4B52") if d_board <= 2 else Color("#2C3840")
			return Color(base.r * fade, base.g * fade, base.b * fade, 1.0)
		_:
			# 第 4 幕：贴着棋盘的 1 格为洁净白灰混凝土厚墙顶面，外侧自然衔接深暖褐地下岩层剖面（对齐 MAP_Act4！）
			var base := Color("#6D777A") if d_board <= 1 else Color("#433F3A")
			return Color(base.r * fade, base.g * fade, base.b * fade, 1.0)


static func _wall_color_for_act(act_id: int, _d_board: int) -> Color:
	match act_id:
		1: return Color("#4A523F")
		3: return Color("#3F4E54")
		_: return Color("#5D666A")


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
