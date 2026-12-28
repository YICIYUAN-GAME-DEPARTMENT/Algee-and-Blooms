class_name ElevatedBackdrop3D
extends RefCounted
## ============================================================================
## ElevatedBackdrop3D — 高架悬空幕（2A 废城二层 / 4B 地下圣殿水渊）近景接地背景
## ----------------------------------------------------------------------------
## 职责：
##   · 2A（overpass_deck）：将地面抬升至二层高架落差（y=-4.2），使桥墩稳稳扎入
##     裂纹沥青下层街道；布置坍塌高架断板、碎石土堆、爬藤破败筒子楼群（AbyssBuildingsMMI）
##     及从街道裂缝与楼顶疯长的野树群（AbyssTreesMMI），营造切尔诺贝利式废弃自然回填气质；
##   · 4B（core_sanctuary）：将星尘水渊抬升至 y=-4.0 托住石柱基座，紧贴桥身外围
##     筑起近景同心洁白石拱环廊、断裂引桥残段、垂藤、岩壁台阶与细腻青蓝菱形星尘。
## 不负责：
##   · 任何可走/障碍玩法规则判定（断桥与外景始终留白隔离）。
## 纪律：零动物、背景禁大朵珊瑚粉花、压暗 1.5–2 个明度阶衬托主棋盘。
## 对外入口：build_overpass_city / build_sanctuary_cavern / get_shared_materials
## ============================================================================

const OVERPASS_GROUND_Y := -4.2
const SANCTUARY_WATER_Y := -4.0

var _city_mat: StandardMaterial3D = null
var _building_mat: StandardMaterial3D = null
var _tree_mat: ShaderMaterial = null
var _sanctuary_mat: StandardMaterial3D = null


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_city_mat, _building_mat, _tree_mat, _sanctuary_mat]:
		if m != null:
			out.append(m)
	return out


## 2A 悬空高架：二层桥墩直接插入裂纹街道、坍塌断板与植物疯长的废弃都市。
func build_overpass_city(
	container: Node3D,
	origin: Vector2i,
	board_size: Vector2i,
	floor_cells: Array[Vector2i],
	shadow_tint: Color,
	seed_salt: int
) -> void:
	_ensure_overpass_materials(shadow_tint)
	var center := Board3DAssembler.board_center_world(origin, board_size)
	var span_x := maxf(float(board_size.x) * 4.4, 54.0)
	var span_z := maxf(float(board_size.y) * 4.4, 54.0)
	var x0 := center.x - span_x * 0.5; var x1 := center.x + span_x * 0.5
	var z0 := center.z - span_z * 0.5; var z1 := center.z + span_z * 0.5
	var by := OVERPASS_GROUND_Y

	var floor_set: Dictionary = {}
	for c: Vector2i in floor_cells:
		floor_set[c] = true
	var min_bx := float(origin.x) - 0.5
	var max_bx := float(origin.x + maxi(board_size.x, 1)) - 0.5
	var min_bz := float(origin.y) - 0.5
	var max_bz := float(origin.y + maxi(board_size.y, 1)) - 0.5

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# 1. 下层碎裂城市地面（偏暗灰褐 concrete + 零散苔绿草斑模拟荒废返绿）
	var base_soil := Color("#39403E")
	_add_quad(st, Vector3(x0, by, z0), Vector3(x1, by, z0), Vector3(x1, by, z1), Vector3(x0, by, z1), Vector3.UP, base_soil)

	# 纵横沥青主路、褪色斑马线、人行道沿与大块返绿苔藓补丁
	var road_col := Color("#272D32")
	var walk_col := Color("#464A48")
	var line_col := Color("#746D4B")
	var moss_col := Color("#3B5237")
	var moss_hi := Color("#4A6340")
	var road_step := 7.6
	for step_i in range(-3, 4):
		var rx := center.x + float(step_i) * road_step
		_add_quad(st, Vector3(rx - 1.55, by + 0.02, z0), Vector3(rx + 1.55, by + 0.02, z0), Vector3(rx + 1.55, by + 0.02, z1), Vector3(rx - 1.55, by + 0.02, z1), Vector3.UP, walk_col)
		_add_quad(st, Vector3(rx - 1.05, by + 0.035, z0), Vector3(rx + 1.05, by + 0.035, z0), Vector3(rx + 1.05, by + 0.035, z1), Vector3(rx - 1.05, by + 0.035, z1), Vector3.UP, road_col)
		for d in range(-12, 13):
			if (d + step_i) % 3 == 0:
				continue
			var dz := center.z + float(d) * 2.0
			_add_quad(st, Vector3(rx - 0.06, by + 0.05, dz - 0.45), Vector3(rx + 0.06, by + 0.05, dz - 0.45), Vector3(rx + 0.06, by + 0.05, dz + 0.45), Vector3(rx - 0.06, by + 0.05, dz + 0.45), Vector3.UP, line_col)
		var rz := center.z + float(step_i) * road_step
		_add_quad(st, Vector3(x0, by + 0.025, rz - 1.55), Vector3(x1, by + 0.025, rz - 1.55), Vector3(x1, by + 0.025, rz + 1.55), Vector3(x0, by + 0.025, rz + 1.55), Vector3.UP, walk_col)
		_add_quad(st, Vector3(x0, by + 0.04, rz - 1.05), Vector3(x1, by + 0.04, rz - 1.05), Vector3(x1, by + 0.04, rz + 1.05), Vector3(x0, by + 0.04, rz + 1.05), Vector3.UP, road_col)
		for d in range(-12, 13):
			if (d + step_i) % 3 == 0:
				continue
			var dx := center.x + float(d) * 2.0
			_add_quad(st, Vector3(dx - 0.45, by + 0.055, rz - 0.06), Vector3(dx + 0.45, by + 0.055, rz - 0.06), Vector3(dx + 0.45, by + 0.055, rz + 0.06), Vector3(dx - 0.45, by + 0.055, rz + 0.06), Vector3.UP, line_col)

	# 道路裂隙漫出的疯长苔藓与杂草斑块
	for i in range(56):
		var hx := DecorPreset.hash_01(i * 11, 3, seed_salt ^ 0x2A11)
		var hz := DecorPreset.hash_01(i * 17, 9, seed_salt ^ 0x2A12)
		var mx := center.x + (hx - 0.5) * span_x * 0.72
		var mz := center.z + (hz - 0.5) * span_z * 0.72
		var mw := 0.9 + hx * 2.2
		var md := 0.8 + hz * 1.9
		var mcol := moss_hi if (i % 3 == 0) else moss_col
		_add_quad(st, Vector3(mx - mw * 0.5, by + 0.065, mz - md * 0.5), Vector3(mx + mw * 0.5, by + 0.065, mz - md * 0.5), Vector3(mx + mw * 0.46, by + 0.065, mz + md * 0.5), Vector3(mx - mw * 0.42, by + 0.065, mz + md * 0.46), Vector3.UP, mcol)

	# 2. 紧贴主高架下方的残破辅助匝道、断落桥板与桥墩碎石堆
	_append_collapsed_overpass_debris(st, origin, board_size, center, by, seed_salt)

	# 3. 棋盘南/东/西边缘正下方桥墩脚的碎石与蔓草堆积，强化“扎根进废城”的物理接触
	for c: Vector2i in floor_cells:
		if not floor_set.has(c + Vector2i.DOWN) and (absi(c.x * 7 + c.y * 13) % 3 == 0):
			var px := float(c.x)
			var pz := float(c.y) - 0.35
			_add_box(st, Vector3(px, by + 0.16, pz), Vector3(1.12, 0.32, 1.05), Color("#4A4F4B"))
			_add_box(st, Vector3(px + 0.25, by + 0.22, pz + 0.34), Vector3(0.68, 0.26, 0.52), moss_col)

	var city_node := MeshInstance3D.new()
	city_node.name = "AbyssBackdrop"
	city_node.mesh = st.commit()
	city_node.material_override = _city_mat
	city_node.layers = DualCameraBackdrop3D.LAYER_BACKGROUND
	city_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	container.add_child(city_node)

	# 4. 破败切尔诺贝利式公寓残楼群（AbyssBuildingsMMI，保持测试节点名契约）
	var b_items: Array[Dictionary] = []
	var tree_items: Array[Dictionary] = []
	var palette := [Color("#545B59"), Color("#63524A"), Color("#4D5651"), Color("#5C5850"), Color("#4C5154")]
	for gy in range(-3, 4):
		for gx in range(-3, 4):
			var block_cx := center.x + (float(gx) + 0.5) * road_step
			var block_cz := center.z + (float(gy) + 0.5) * road_step
			for sub in range(2):
				var h1 := DecorPreset.hash_01(gx * 13 + sub * 7, gy * 17 + 3, seed_salt ^ 0xAB15)
				var h2 := DecorPreset.hash_01(gx * 29 + sub * 11, gy * 19 + 5, seed_salt ^ 0xAB27)
				var wx := block_cx + (-1.55 if sub == 0 else 1.55) + (h1 - 0.5) * 0.75
				var wz := block_cz + (-1.15 if (gx + gy + sub) % 2 == 0 else 1.15) + (h2 - 0.5) * 0.75
				var bw := 2.0 + h1 * 1.35
				var bd := 1.85 + h2 * 1.15
				var inside_board := (wx + bw * 0.5 > min_bx - 0.9 and wx - bw * 0.5 < max_bx + 0.9 and wz + bd * 0.5 > min_bz - 0.9 and wz - bd * 0.5 < max_bz + 0.9)
				var dist_edge := maxf(
					maxf(min_bx - wx, wx - max_bx),
					maxf(min_bz - wz, wz - max_bz)
				)
				# 主高架正下方仅留低矮坍塌商铺/废墟（绝不穿过桥面），紧贴两侧则耸立 2-3 层残楼
				var bh := (0.95 + h2 * 0.85) if inside_board else ((2.15 + h1 * 1.75) if dist_edge < 4.5 else (2.75 + h1 * 2.55))
				var col: Color = palette[absi(gx * 5 + gy * 11 + sub * 3) % palette.size()]
				var yaw := float((gx + gy + sub) % 4) * (PI * 0.5) + (h2 - 0.5) * 0.14
				b_items.append({
					"pos": Vector3(wx, by, wz),
					"scale": Vector3(bw, bh, bd),
					"yaw": yaw,
					"color": col,
				})
				# 屋顶与街边疯长野树（紧贴楼角、破屋顶与人行道裂缝）
				if not inside_board and h1 < 0.78:
					var on_roof := (h2 > 0.52 and dist_edge > 2.2)
					var ty := (by + bh - 0.12) if on_roof else (by + 0.02)
					var tx := wx + (0.0 if on_roof else (bw * 0.55 if h2 > 0.25 else -bw * 0.55))
					var tz := wz + (0.0 if on_roof else (bd * 0.45 if h1 > 0.35 else -bd * 0.45))
					var ts := (0.72 + h2 * 0.42) if on_roof else (0.98 + h1 * 0.58)
					var tc := Color("#6E8262") if on_roof else Color("#5E7355")
					tree_items.append({
						"pos": Vector3(tx, ty, tz),
						"yaw": h2 * TAU,
						"scale": Vector3.ONE * ts,
						"color": tc,
					})

	# 沿主高架紧邻外围补种贴边茂密野树，彻底打破“孤桥浮空”感
	for i in range(18):
		var ang := TAU * float(i) / 18.0
		var r_off := DecorPreset.hash_01(i, 7, seed_salt ^ 0x77EE)
		var rx := center.x + cos(ang) * (float(board_size.x) * 0.56 + 1.45 + r_off * 2.2)
		var rz := center.z + sin(ang) * (float(board_size.y) * 0.56 + 1.55 + r_off * 2.0)
		if rx > min_bx - 0.6 and rx < max_bx + 0.6 and rz > min_bz - 0.6 and rz < max_bz + 0.6:
			continue
		tree_items.append({
			"pos": Vector3(rx, by + 0.02, rz),
			"yaw": r_off * TAU,
			"scale": Vector3.ONE * (1.05 + r_off * 0.65),
			"color": Color("#647B5B") if (i % 2 == 0) else Color("#52684B"),
		})

	var mm_b := MultiMesh.new()
	mm_b.transform_format = MultiMesh.TRANSFORM_3D
	mm_b.use_colors = true
	mm_b.mesh = _build_ruined_building_mesh()
	mm_b.instance_count = b_items.size()
	for i in range(b_items.size()):
		var it: Dictionary = b_items[i]
		mm_b.set_instance_transform(i, Transform3D(Basis.from_euler(Vector3(0.0, float(it["yaw"]), 0.0)).scaled(it["scale"]), it["pos"]))
		mm_b.set_instance_color(i, it["color"])
	var mmi_b := MultiMeshInstance3D.new()
	mmi_b.name = "AbyssBuildingsMMI"
	mmi_b.multimesh = mm_b
	mmi_b.material_override = _building_mat
	mmi_b.layers = DualCameraBackdrop3D.LAYER_BACKGROUND
	mmi_b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	container.add_child(mmi_b)

	_spawn_abyss_trees(container, tree_items)


## 4B 核心圣殿：抬升星尘水渊托住石柱基座，紧贴桥身环建双层石拱回廊与溶洞岩壁。
func build_sanctuary_cavern(
	container: Node3D,
	origin: Vector2i,
	board_size: Vector2i,
	floor_cells: Array[Vector2i],
	shadow_tint: Color,
	seed_salt: int
) -> void:
	_ensure_sanctuary_material(shadow_tint)
	var center := Board3DAssembler.board_center_world(origin, board_size)
	var span := maxf(float(maxi(board_size.x, board_size.y)) * 5.2, 68.0)
	var wy := SANCTUARY_WATER_Y
	var x0 := center.x - span * 0.5; var x1 := center.x + span * 0.5
	var z0 := center.z - span * 0.5; var z1 := center.z + span * 0.5

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# 1. 深蓝幽静星尘水面 + 细腻青蓝菱形星尘
	_add_quad(st, Vector3(x0, wy, z0), Vector3(x1, wy, z0), Vector3(x1, wy, z1), Vector3(x0, wy, z1), Vector3.UP, Color("#0C1E2B"))
	for i in range(72):
		var hx := DecorPreset.hash_01(i * 13, 7, seed_salt ^ 0x57A8)
		var hz := DecorPreset.hash_01(i * 23, 11, seed_salt ^ 0x57B9)
		var px := center.x + (hx - 0.5) * span * 0.44
		var pz := center.z + (hz - 0.5) * span * 0.44
		var r := 0.08 + DecorPreset.hash_01(i, 3, seed_salt) * 0.12
		var c_dot := Color("#6EE4F0") if (i % 3 == 0) else Color("#3E95AE")
		_add_quad(st, Vector3(px, wy + 0.03, pz - r), Vector3(px + r, wy + 0.03, pz),
				Vector3(px, wy + 0.03, pz + r), Vector3(px - r, wy + 0.03, pz), Vector3.UP, c_dot)

	# 2. 桥墩入水处青蓝涟漪环与青苔石盘底座
	var floor_set: Dictionary = {}
	for c: Vector2i in floor_cells:
		floor_set[c] = true
	for c: Vector2i in floor_cells:
		if not floor_set.has(c + Vector2i.DOWN) and (absi(c.x * 5 + c.y * 9) % 3 == 0):
			var px := float(c.x)
			var pz := float(c.y) - 0.35
			_add_quad(st, Vector3(px - 0.78, wy + 0.02, pz - 0.72), Vector3(px + 0.78, wy + 0.02, pz - 0.72),
					Vector3(px + 0.78, wy + 0.02, pz + 0.72), Vector3(px - 0.78, wy + 0.02, pz + 0.72), Vector3.UP, Color("#2E6A7D"))
			_add_box(st, Vector3(px, wy + 0.18, pz), Vector3(1.06, 0.36, 1.00), Color("#6B7D82"))

	# 3. 近景同心洁白圣殿石拱环廊（梁柱拱券 + 坍塌缺口 + 垂藤 + 断裂石质引桥残段）
	var arch_col := Color("#748790")
	var arch_top := Color("#98A9B0")
	var vine_col := Color("#2F5A46")
	var rock_col := Color("#162530")
	var ring_rx := maxf(float(board_size.x) * 0.5 + 3.2, 7.6)
	var ring_rz := maxf(float(board_size.y) * 0.5 + 2.8, 6.8)
	var pillar_n := 16
	for i in range(pillar_n):
		var ang := TAU * float(i) / float(pillar_n)
		var next_ang := TAU * float(i + 1) / float(pillar_n)
		var px := center.x + cos(ang) * ring_rx
		var pz := center.z + sin(ang) * ring_rz
		var broken_gap := (i == 5 or i == 11)
		var ph := 2.4 if broken_gap else 4.2
		_add_box(st, Vector3(px, wy + ph * 0.5, pz), Vector3(0.88, ph, 0.88), arch_col)
		_add_box(st, Vector3(px, wy + ph + 0.18, pz), Vector3(1.22, 0.36, 1.22), arch_top)
		# 入水涟漪环
		_add_quad(st, Vector3(px - 0.92, wy + 0.025, pz - 0.92), Vector3(px + 0.92, wy + 0.025, pz - 0.92),
				Vector3(px + 0.92, wy + 0.025, pz + 0.92), Vector3(px - 0.92, wy + 0.025, pz + 0.92), Vector3.UP, Color("#2A6072"))
		# 相邻石柱之间的水平拱梁与垂藤（保留北/东/西剧场式半环，正南敞开绝不压住底行桥墩）
		if not broken_gap and sin(ang) < 0.30 and sin(next_ang) < 0.30:
			var nx := center.x + cos(next_ang) * ring_rx
			var nz := center.z + sin(next_ang) * ring_rz
			_add_beam(st, Vector3(px, wy + 3.95, pz), Vector3(nx, wy + 3.95, nz), 0.74, 0.52, arch_top)
			_add_beam(st, Vector3(px, wy + 3.25, pz), Vector3(nx, wy + 3.25, nz), 0.42, 0.24, arch_col.darkened(0.08))
			if i % 2 == 0:
				var mx := (px + nx) * 0.5
				var mz := (pz + nz) * 0.5
				_add_box(st, Vector3(mx, wy + 2.85, mz), Vector3(0.58, 1.35, 0.26), vine_col)
		elif sin(ang) < 0.42:
			# 坍塌落水碎石块
			_add_box(st, Vector3(px + 0.65, wy + 0.28, pz + 0.42), Vector3(0.95, 0.56, 0.72), arch_col.darkened(0.14))

		# 外圈溶洞岩壁台阶（仅环抱北/东/西远景，保留南侧通透水面视线）
		if sin(ang) < 0.28:
			var rk_x := center.x + cos(ang + 0.19) * (ring_rx + 4.4)
			var rk_z := center.z + sin(ang + 0.19) * (ring_rz + 4.2)
			var rh := 5.6 + DecorPreset.hash_01(i, 17, seed_salt ^ 0x4B02) * 3.8
			_add_box(st, Vector3(rk_x, wy + rh * 0.5, rk_z), Vector3(3.6, rh, 3.2), rock_col)
			_add_box(st, Vector3(rk_x, wy + 0.6, rk_z), Vector3(4.8, 1.2, 4.4), rock_col.lightened(0.06))

	# 东西北三条断裂石质引桥残段（止步于距主桥 >= 2m，烘托同心圣殿空间感）
	for stub_ang: float in [-PI * 0.5, 0.0, PI]:
		var sx0 := center.x + cos(stub_ang) * (ring_rx + 0.4)
		var sz0 := center.z + sin(stub_ang) * (ring_rz + 0.4)
		var sx1 := center.x + cos(stub_ang) * (ring_rx - 2.1)
		var sz1 := center.z + sin(stub_ang) * (ring_rz - 2.1)
		_add_beam(st, Vector3(sx0, wy + 2.45, sz0), Vector3(sx1, wy + 2.45, sz1), 1.45, 0.34, arch_top.darkened(0.08))
		_add_box(st, Vector3(sx1, wy + 1.2, sz1), Vector3(0.65, 2.4, 0.65), arch_col)

	var bg_node := MeshInstance3D.new()
	bg_node.name = "AbyssBackdrop"
	bg_node.mesh = st.commit()
	bg_node.material_override = _sanctuary_mat
	bg_node.layers = DualCameraBackdrop3D.LAYER_BACKGROUND
	bg_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	container.add_child(bg_node)


func _append_collapsed_overpass_debris(
	st: SurfaceTool,
	origin: Vector2i,
	board_size: Vector2i,
	center: Vector3,
	by: float,
	seed_salt: int
) -> void:
	var deck_col := Color("#5F635F")
	var side_col := Color("#434848")
	var rebar_col := Color("#6E4432")
	var vine_col := Color("#3D5B39")
	var min_bx := float(origin.x) - 0.5
	var max_bx := float(origin.x + maxi(board_size.x, 1)) - 0.5
	var min_bz := float(origin.y) - 0.5
	var max_bz := float(origin.y + maxi(board_size.y, 1)) - 0.5

	# 1. 北侧低一层断裂副高架（y=-2.2，断口露钢筋与垂藤）
	var via_y := by + 2.0
	var vz := min_bz - 2.9
	_add_beam(st, Vector3(center.x - 16.0, via_y, vz), Vector3(center.x - 3.2, via_y, vz), 2.1, 0.44, deck_col)
	_add_beam(st, Vector3(center.x + 2.4, via_y, vz), Vector3(center.x + 16.0, via_y, vz), 2.1, 0.44, deck_col)
	for px: float in [center.x - 12.0, center.x - 6.8, center.x - 3.6, center.x + 2.8, center.x + 7.2, center.x + 12.0]:
		_add_box(st, Vector3(px, by + (via_y - by) * 0.5, vz), Vector3(0.68, via_y - by, 0.68), side_col)
	for rx: float in [-3.05, 2.25]:
		_add_box(st, Vector3(center.x + rx, via_y - 0.05, vz - 0.45), Vector3(0.75, 0.07, 0.07), rebar_col)
		_add_box(st, Vector3(center.x + rx, via_y + 0.06, vz + 0.35), Vector3(0.62, 0.07, 0.07), rebar_col)
		_add_box(st, Vector3(center.x + rx * 1.05, via_y - 0.72, vz + 0.92), Vector3(0.85, 1.15, 0.22), vine_col)

	# 2. 3 块倾斜坠落的断裂桥面板与碎石土丘（紧邻高架两侧落地）
	var slabs := [
		Vector3(min_bx - 2.1, by + 0.65, center.z - 0.8),
		Vector3(max_bx + 2.3, by + 0.72, center.z + 1.1),
		Vector3(center.x - 1.2, by + 0.58, max_bz + 2.4),
	]
	for idx in range(slabs.size()):
		var p: Vector3 = slabs[idx]
		var tilt := 0.28 if (idx % 2 == 0) else -0.24
		_add_tilted_slab(st, p, Vector3(2.8, 0.36, 1.85), tilt, deck_col, vine_col, rebar_col)
		var h := DecorPreset.hash_01(idx, 13, seed_salt ^ 0xD3B1)
		_add_box(st, Vector3(p.x + 1.15, by + 0.26, p.z + 0.75), Vector3(0.95 + h * 0.45, 0.52, 0.85), side_col)
		_add_box(st, Vector3(p.x - 0.95, by + 0.20, p.z - 0.65), Vector3(0.80, 0.40, 0.72), vine_col)


## 切尔诺贝利破败筒子楼单位网格（原点在底座 Y=0，含碎裂窗洞、残破女儿墙、爬藤条与屋顶水箱）。
static func _build_ruined_building_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := 0.5
	var top_dark := Color(0.56, 0.58, 0.54, 1.0)
	var parapet := Color(1.06, 1.04, 1.00, 1.0)
	var east_c := Color(0.96, 0.98, 0.96, 1.0)
	var south_c := Color(0.80, 0.82, 0.82, 1.0)
	var west_c := Color(0.68, 0.70, 0.72, 1.0)
	var north_c := Color(0.75, 0.78, 0.80, 1.0)
	var win_c := Color(0.18, 0.22, 0.24, 1.0)
	var vine_c := Color(0.40, 0.64, 0.36, 1.0)

	# 主体楼壳（Y: 0 → 1）
	_add_quad(st, Vector3(-h, 0.94, -h), Vector3(h, 0.94, -h), Vector3(h, 0.94, h), Vector3(-h, 0.94, h), Vector3.UP, top_dark)
	_add_quad(st, Vector3(-h, 1.0, h), Vector3(h, 1.0, h), Vector3(h, 0.0, h), Vector3(-h, 0.0, h), Vector3.BACK, south_c)
	_add_quad(st, Vector3(h, 1.0, -h), Vector3(-h, 1.0, -h), Vector3(-h, 0.0, -h), Vector3(h, 0.0, -h), Vector3.FORWARD, north_c)
	_add_quad(st, Vector3(-h, 1.0, -h), Vector3(-h, 1.0, h), Vector3(-h, 0.0, h), Vector3(-h, 0.0, -h), Vector3.LEFT, west_c)
	_add_quad(st, Vector3(h, 1.0, h), Vector3(h, 1.0, -h), Vector3(h, 0.0, -h), Vector3(h, 0.0, h), Vector3.RIGHT, east_c)

	# 残缺女儿墙（制造坍塌参差天际线）
	_add_box(st, Vector3(-0.22, 1.04, h - 0.05), Vector3(0.56, 0.12, 0.10), parapet)
	_add_box(st, Vector3(0.24, 1.02, -h + 0.05), Vector3(0.52, 0.08, 0.10), parapet)
	_add_box(st, Vector3(-h + 0.05, 1.05, -0.10), Vector3(0.10, 0.14, 0.65), parapet)
	# 锈蚀屋顶机房水箱
	_add_box(st, Vector3(0.18, 1.04, 0.12), Vector3(0.34, 0.18, 0.30), Color(0.76, 0.62, 0.56, 1.0))
	# 屋顶苔草补丁
	_add_quad(st, Vector3(-0.42, 0.96, -0.38), Vector3(0.08, 0.96, -0.38), Vector3(0.08, 0.96, 0.25), Vector3(-0.42, 0.96, 0.25), Vector3.UP, vine_c)

	# 南/东立面破碎暗窗网格
	for row in range(3):
		var wy := 0.24 + float(row) * 0.28
		for col in range(3):
			var wx := -0.30 + float(col) * 0.30
			_add_quad(st, Vector3(wx - 0.08, wy + 0.09, h + 0.012), Vector3(wx + 0.08, wy + 0.09, h + 0.012),
					Vector3(wx + 0.08, wy - 0.09, h + 0.012), Vector3(wx - 0.08, wy - 0.09, h + 0.012), Vector3.BACK, win_c)
			var wz := -0.30 + float(col) * 0.30
			_add_quad(st, Vector3(h + 0.012, wy + 0.09, wz + 0.08), Vector3(h + 0.012, wy + 0.09, wz - 0.08),
					Vector3(h + 0.012, wy - 0.09, wz - 0.08), Vector3(h + 0.012, wy - 0.09, wz + 0.08), Vector3.RIGHT, win_c)

	# 沿外角垂坠的疯长爬山虎藤条
	_add_box(st, Vector3(-0.34, 0.56, h + 0.025), Vector3(0.18, 0.72, 0.05), vine_c)
	_add_box(st, Vector3(h + 0.025, 0.44, -0.28), Vector3(0.05, 0.64, 0.20), vine_c)
	return st.commit()


func _spawn_abyss_trees(container: Node3D, tree_items: Array[Dictionary]) -> void:
	if tree_items.is_empty():
		return
	var fallback := BoxMesh.new()
	fallback.size = Vector3(0.6, 1.4, 0.6)
	var mesh := Stage3DMeshLib.get_mesh(Props3DView.GLB_ACT1_TREE_1X1, fallback)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = tree_items.size()
	for i in range(tree_items.size()):
		var it: Dictionary = tree_items[i]
		mm.set_instance_transform(i, Transform3D(Basis.from_euler(Vector3(0.0, float(it["yaw"]), 0.0)).scaled(it["scale"]), it["pos"]))
		mm.set_instance_color(i, it["color"])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "AbyssTreesMMI"
	mmi.multimesh = mm
	mmi.material_override = _tree_mat
	mmi.layers = DualCameraBackdrop3D.LAYER_BACKGROUND
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	container.add_child(mmi)


func _ensure_overpass_materials(shadow_tint: Color) -> void:
	if _city_mat == null:
		_city_mat = StandardMaterial3D.new()
		_city_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		_city_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT_WRAP
		_city_mat.roughness = 0.96
		_city_mat.vertex_color_use_as_albedo = true
	if _building_mat == null:
		_building_mat = StandardMaterial3D.new()
		_building_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		_building_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT_WRAP
		_building_mat.roughness = 0.94
		_building_mat.vertex_color_use_as_albedo = true
	if _tree_mat == null:
		_tree_mat = Stage3DMToon.make_material({
			"shadow_tint": shadow_tint,
			"receive_shadow_rate": 0.0,
			"shading_grade_rate": 0.35,
			"outline_width": Stage3DMToon.OUTLINE_SUBTLE * 0.72,
			"use_uv2_normal": true,
			"use_vertex_color": true,
			"use_dither": false,
		})
	else:
		Stage3DMToon.set_shade_tint(_tree_mat, shadow_tint)


func _ensure_sanctuary_material(_shadow_tint: Color) -> void:
	if _sanctuary_mat == null:
		_sanctuary_mat = StandardMaterial3D.new()
		_sanctuary_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		_sanctuary_mat.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT_WRAP
		_sanctuary_mat.roughness = 0.88
		_sanctuary_mat.vertex_color_use_as_albedo = true


static func _add_tilted_slab(
	st: SurfaceTool,
	center: Vector3,
	size: Vector3,
	tilt_z: float,
	col: Color,
	vine_col: Color,
	rebar_col: Color
) -> void:
	var xf := Transform3D(Basis.from_euler(Vector3(0.08, 0.25, tilt_z)), center)
	var h := size * 0.5
	var corners := [
		xf * Vector3(-h.x, h.y, -h.z), xf * Vector3(h.x, h.y, -h.z),
		xf * Vector3(h.x, h.y, h.z), xf * Vector3(-h.x, h.y, h.z),
		xf * Vector3(-h.x, -h.y, -h.z), xf * Vector3(h.x, -h.y, -h.z),
		xf * Vector3(h.x, -h.y, h.z), xf * Vector3(-h.x, -h.y, h.z),
	]
	_add_quad(st, corners[0], corners[1], corners[2], corners[3], xf.basis.y, col)
	_add_quad(st, corners[3], corners[2], corners[6], corners[7], xf.basis.z, col.darkened(0.16))
	_add_quad(st, corners[1], corners[0], corners[4], corners[5], -xf.basis.z, col.darkened(0.18))
	_add_quad(st, corners[0], corners[3], corners[7], corners[4], -xf.basis.x, col.darkened(0.20))
	_add_quad(st, corners[2], corners[1], corners[5], corners[6], xf.basis.x, col.darkened(0.12))
	_add_box(st, xf * Vector3(-0.35, h.y + 0.06, 0.22), Vector3(0.95, 0.14, 0.65), vine_col)
	_add_box(st, xf * Vector3(h.x + 0.18, 0.0, -0.35), Vector3(0.45, 0.06, 0.06), rebar_col)
	_add_box(st, xf * Vector3(h.x + 0.14, 0.04, 0.28), Vector3(0.38, 0.06, 0.06), rebar_col)


static func _add_beam(st: SurfaceTool, a: Vector3, b: Vector3, width: float, height: float, col: Color) -> void:
	var dir := b - a
	var length := dir.length()
	if length < 0.01:
		return
	var mid := (a + b) * 0.5
	var fwd := dir / length
	var right := fwd.cross(Vector3.UP)
	if right.length_squared() < 0.001:
		right = Vector3.RIGHT
	right = right.normalized()
	var up := right.cross(fwd).normalized()
	var xf := Transform3D(Basis(fwd, up, right), mid)
	var h := Vector3(length * 0.5, height * 0.5, width * 0.5)
	var c0 := xf * Vector3(-h.x, h.y, -h.z); var c1 := xf * Vector3(h.x, h.y, -h.z)
	var c2 := xf * Vector3(h.x, h.y, h.z); var c3 := xf * Vector3(-h.x, h.y, h.z)
	var c4 := xf * Vector3(-h.x, -h.y, -h.z); var c5 := xf * Vector3(h.x, -h.y, -h.z)
	var c6 := xf * Vector3(h.x, -h.y, h.z); var c7 := xf * Vector3(-h.x, -h.y, h.z)
	_add_quad(st, c0, c1, c2, c3, up, col)
	_add_quad(st, c3, c2, c6, c7, right, col.darkened(0.14))
	_add_quad(st, c1, c0, c4, c5, -right, col.darkened(0.14))
	_add_quad(st, c0, c3, c7, c4, -fwd, col.darkened(0.18))
	_add_quad(st, c2, c1, c5, c6, fwd, col.darkened(0.18))


static func _add_box(st: SurfaceTool, center: Vector3, size: Vector3, col: Color) -> void:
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
