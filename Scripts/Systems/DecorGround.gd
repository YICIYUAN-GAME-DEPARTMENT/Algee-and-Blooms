class_name DecorGround
extends RefCounted
## ============================================================================
## DecorGround — 地表层装配 helper（Layer 2/3、墙根 AO、草土 splat、水彩 shader、接触阴影）
## ----------------------------------------------------------------------------
## 职责：
##   1. Layer 2 GroundPathBlend：Dual-Grid 15 态 -> 5 母瓦查找表 + 低频确定性噪声过渡（缺图集静默跳过）；
##   2. Layer 3 GroundDecals 语义感知离散贴花 + 出生点履带印 / 终点蓝花青蓝底光；
##   3. WallAoLayer 墙根/崖边伪 AO、BoardWatercolor 水彩晕染与草土 splat、偏色接触阴影。
## 由 LevelDecorator 组合调用，共享 DecorState 的快照与缓存；不负责道具匹配、外缘与全局氛围层。
## ============================================================================

var _state: DecorState


func _init(state: DecorState) -> void:
	_state = state


func has_grass_splat(preset: Dictionary) -> bool:
	var grass_path: String = str(preset.get("grass_seamless_tex", ""))
	return not grass_path.is_empty() and ResourceLoader.exists(grass_path)

func build_path_blend(
	world: Node2D,
	ground: TileMapLayer,
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	board_origin: Vector2i,
	board_size: Vector2i,
	preset: Dictionary,
	seed_salt: int
) -> TileMapLayer:
	_state.path_blend_cells.clear()
	var walkable_b: Dictionary = {}
	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		if obstacle_set.has(c):
			continue
		var n: float = DecorPreset.fbm_value_2d(float(c.x) * 0.34, float(c.y) * 0.34, seed_salt ^ 0x1B873593)
		if n > 0.54:
			walkable_b[c] = true

	# 只在 4 个共享角格全为可走非障碍地板的实心内部顶点上生成 Dual-Grid 过渡
	for dy: int in range(board_origin.y, board_origin.y + board_size.y + 1):
		for dx: int in range(board_origin.x, board_origin.x + board_size.x + 1):
			var d: Vector2i = Vector2i(dx, dy)
			var c_tl: Vector2i = d + Vector2i(-1, -1)
			var c_tr: Vector2i = d + Vector2i(0, -1)
			var c_bl: Vector2i = d + Vector2i(-1, 0)
			var c_br: Vector2i = d
			if not (DecorPreset.is_walkable_floor(c_tl, floor_set, obstacle_set)
				and DecorPreset.is_walkable_floor(c_tr, floor_set, obstacle_set)
				and DecorPreset.is_walkable_floor(c_bl, floor_set, obstacle_set)
				and DecorPreset.is_walkable_floor(c_br, floor_set, obstacle_set)):
				continue
			var mask: int = 0
			if walkable_b.has(c_tl):
				mask |= 1
			if walkable_b.has(c_tr):
				mask |= 2
			if walkable_b.has(c_bl):
				mask |= 4
			if walkable_b.has(c_br):
				mask |= 8
			if mask == 0:
				continue
			var entry: Array = DecorPreset.DUAL_GRID_LUT[mask]
			_state.path_blend_cells[d] = {
				"mask": mask,
				"col": int(entry[0]),
				"alt": int(entry[1]),
			}

	var tex_path: String = str(preset.get("path_blend_tex", ""))
	if tex_path.is_empty() or not ResourceLoader.exists(tex_path):
		return null
	var blend_tex: Texture2D = load(tex_path) as Texture2D
	if blend_tex == null:
		return null

	var ts: TileSet = TileSet.new()
	ts.tile_size = Vector2i(GridMetrics.CELL_PX, GridMetrics.CELL_PX)
	var src: TileSetAtlasSource = TileSetAtlasSource.new()
	src.texture = blend_tex
	src.texture_region_size = Vector2i(GridMetrics.CELL_PX, GridMetrics.CELL_PX)
	for col: int in range(5):
		src.create_tile(Vector2i(col, 0))
	ts.add_source(src, 0)

	var layer: TileMapLayer = TileMapLayer.new()
	layer.name = "GroundPathBlend"
	layer.tile_set = ts
	layer.position = Vector2(-GridMetrics.CELL_PX * 0.5, -GridMetrics.CELL_PX * 0.5)
	world.add_child(layer)
	world.move_child(layer, ground.get_index() + 1)

	for d_key: Variant in _state.path_blend_cells.keys():
		var d: Vector2i = d_key as Vector2i
		var info: Dictionary = _state.path_blend_cells[d]
		layer.set_cell(d, 0, Vector2i(int(info["col"]), 0), int(info["alt"]))

	return layer


func build_ground_decals(
	world: Node2D,
	ground: TileMapLayer,
	blend_layer: TileMapLayer,
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	blocked_cells: Dictionary,
	spawn_cell: Vector2i,
	goal_cell: Vector2i,
	trail_dir: Vector2i,
	preset: Dictionary,
	seed_salt: int,
	surface_zones: Dictionary = {}
) -> Node2D:
	_state.decal_placements.clear()

	var decals_root: Node2D = Node2D.new()
	decals_root.name = "GroundDecals"
	world.add_child(decals_root)
	var anchor_idx: int = blend_layer.get_index() if blend_layer != null else ground.get_index()
	world.move_child(decals_root, anchor_idx + 1)

	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))

	# 0 额度程序化语义地标 1：终点蓝花青蓝底光
	if floor_set.has(goal_cell) and not obstacle_set.has(goal_cell):
		var glow_sp: Sprite2D = Sprite2D.new()
		glow_sp.name = "GoalGlow"
		glow_sp.texture = DecorTextures.goal_glow(_state)
		glow_sp.position = GridMetrics.cell_center(goal_cell)
		decals_root.add_child(glow_sp)

	# 0 额度程序化语义地标 2：出生点旁淡淡履带压痕（向可走通路方向延伸）
	if floor_set.has(spawn_cell) and not obstacle_set.has(spawn_cell):
		var track_dir: Vector2i = DecorPreset.pick_track_dir(spawn_cell, trail_dir, floor_set, obstacle_set)
		var track_sp: Sprite2D = Sprite2D.new()
		track_sp.name = "SpawnTracks"
		track_sp.texture = DecorTextures.tracks(_state)
		track_sp.modulate = Color(shadow_color.r, shadow_color.g, shadow_color.b, 1.0)
		var dir_vec: Vector2 = Vector2(track_dir) if track_dir != Vector2i.ZERO else Vector2.RIGHT
		track_sp.position = GridMetrics.cell_center(spawn_cell) + dir_vec * (GridMetrics.CELL_PX * 0.28)
		track_sp.rotation = dir_vec.angle()
		decals_root.add_child(track_sp)

	# 语义感知贴花分布：大幅降密并禁止立体贴花 360° 倒转，仅做墙根/边缘轻量点缀
	var sorted_floors: Array[Vector2i] = []
	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		if not obstacle_set.has(c):
			sorted_floors.append(c)
	sorted_floors.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)

	var placed_decal_cells: Dictionary = {}
	var zone_map: Dictionary = preset.get("decal_zone_variants", {})
	for c: Vector2i in sorted_floors:
		if blocked_cells.has(c):
			continue
		if not surface_zones.is_empty() and not zone_map.is_empty():
			var pre_zone: String = str(surface_zones.get(c, "sidewalk"))
			if zone_map.has(pre_zone) and (zone_map[pre_zone] as Array).is_empty():
				continue
		if DecorPreset.has_adjacent_in_set([c], placed_decal_cells):
			continue
		var weight: float = 0.015
		for d: Vector2i in DecorPreset.CARDINAL_DIRS:
			var n: Vector2i = c + d
			if obstacle_set.has(n) or not floor_set.has(n):
				weight += 0.13
		for d: Vector2i in DecorPreset.DIAGONAL_DIRS:
			var n: Vector2i = c + d
			if obstacle_set.has(n) or not floor_set.has(n):
				weight += 0.03
		weight = clampf(weight, 0.0, 0.28)

		var roll: float = DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2C1B3C6D)
		if roll >= weight:
			continue
		placed_decal_cells[c] = true

		var ox: float = (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x55AA1234) * 2.0 - 1.0) * 7.0
		var oy: float = (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x7F4A7C15) * 2.0 - 1.0) * 7.0
		var variant: int = posmod((c.x * 73856093) ^ (c.y * 19349663) ^ seed_salt, 8)
		if not surface_zones.is_empty() and not zone_map.is_empty():
			var cell_zone: String = str(surface_zones.get(c, "sidewalk"))
			var z_vars: Array = zone_map.get(cell_zone, [])
			if not z_vars.is_empty():
				variant = int(z_vars[posmod(variant, z_vars.size())])
		var is_upright: bool = DecorPreset.UPRIGHT_DECAL_VARIANTS.has(variant)
		var max_tilt: float = 0.08 if is_upright else 0.35
		var rot: float = (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x9E3779B9) * 2.0 - 1.0) * max_tilt
		var flip_h: bool = DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xA5A55A5A) > 0.5
		var scale_f: float = 0.65 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x3C6EF372) * 0.17
		_state.decal_placements.append({
			"cell": c,
			"offset": Vector2(ox, oy),
			"rotation": rot,
			"flip_h": flip_h,
			"scale": scale_f,
			"variant": variant,
		})

	var decal_path: String = str(preset.get("decal_atlas_tex", ""))
	if not decal_path.is_empty() and ResourceLoader.exists(decal_path):
		var atlas_tex: Texture2D = load(decal_path) as Texture2D
		if atlas_tex != null:
			var cols: int = maxi(1, atlas_tex.get_width() / GridMetrics.CELL_PX)
			var rows: int = maxi(1, atlas_tex.get_height() / GridMetrics.CELL_PX)
			var cell_w: float = float(atlas_tex.get_width()) / float(cols)
			var cell_h: float = float(atlas_tex.get_height()) / float(rows)
			var total_variants: int = maxi(1, cols * rows)
			for item: Dictionary in _state.decal_placements:
				var c: Vector2i = item["cell"]
				var v_idx: int = int(item["variant"]) % total_variants
				var gx: int = v_idx % cols
				@warning_ignore("integer_division")
				var gy: int = v_idx / cols
				var s_val: float = float(item.get("scale", 0.75))
				var sp: Sprite2D = Sprite2D.new()
				sp.texture = atlas_tex
				sp.region_enabled = true
				sp.region_rect = Rect2(float(gx) * cell_w, float(gy) * cell_h, cell_w, cell_h)
				sp.position = GridMetrics.cell_center(c) + (item["offset"] as Vector2)
				sp.rotation = float(item["rotation"])
				sp.flip_h = bool(item.get("flip_h", false))
				sp.scale = Vector2(s_val, s_val)
				sp.modulate = Color(1.0, 1.0, 1.0, 0.80)
				decals_root.add_child(sp)

	return decals_root


func build_wall_ao_layer(
	world: Node2D,
	decals_root: Node2D,
	obstacles: TileMapLayer,
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	preset: Dictionary,
	skip_obstacle_ao: bool = false
) -> void:
	var ao_layer: Node2D = Node2D.new()
	ao_layer.name = "WallAoLayer"
	ao_layer.z_index = -1
	world.add_child(ao_layer)
	var target_idx: int = mini(decals_root.get_index() + 1, obstacles.get_index())
	world.move_child(ao_layer, target_idx)

	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))
	var strip_tex: ImageTexture = DecorTextures.ao_strip(_state)
	var half_cell: float = float(GridMetrics.CELL_PX) * 0.5
	var strip_half_h: float = float(strip_tex.get_height()) * 0.5

	var perspective: String = str(preset.get("perspective", "recessed"))
	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		if obstacle_set.has(c):
			continue
		var center: Vector2 = GridMetrics.cell_center(c)
		for dir: Vector2i in DecorPreset.CARDINAL_DIRS:
			var n: Vector2i = c + dir
			var against_wall: bool = (not skip_obstacle_ao) and obstacle_set.has(n)
			var against_dropoff: bool = (not obstacle_set.has(n)) and (not floor_set.has(n))
			if not against_wall and not against_dropoff:
				continue

			var scale_y: float = 0.54
			var alpha_mul: float = 0.42
			if against_wall:
				if dir == Vector2i.UP:
					scale_y = 1.0
					alpha_mul = 0.92
				elif dir == Vector2i.DOWN:
					scale_y = 0.70
					alpha_mul = 0.62
				else:
					scale_y = 0.80
					alpha_mul = 0.70
			elif against_dropoff:
				if perspective == "elevated":
					# 高架凸台透视（往桥上看）：南侧为外露桥侧断面不叠凹坑阴影，北/东西仅极淡切边暗色
					if dir == Vector2i.DOWN:
						continue
					scale_y = 0.28
					alpha_mul = 0.16
				else:
					# 下沉空地透视：北侧坡壁落影加深，南侧前景收口柔化
					if dir == Vector2i.UP:
						scale_y = 0.88
						alpha_mul = 0.64
					elif dir == Vector2i.DOWN:
						scale_y = 0.38
						alpha_mul = 0.24
					else:
						scale_y = 0.54
						alpha_mul = 0.42

			var sp: Sprite2D = Sprite2D.new()
			sp.texture = strip_tex
			sp.scale = Vector2(1.0, scale_y)
			sp.modulate = Color(shadow_color.r, shadow_color.g, shadow_color.b, alpha_mul)
			var inset: float = half_cell - strip_half_h * scale_y
			if dir == Vector2i.UP:
				sp.position = center + Vector2(0.0, -inset)
				sp.rotation = 0.0
			elif dir == Vector2i.DOWN:
				sp.position = center + Vector2(0.0, inset)
				sp.rotation = PI
			elif dir == Vector2i.LEFT:
				sp.position = center + Vector2(-inset, 0.0)
				sp.rotation = -PI * 0.5
			else:
				sp.position = center + Vector2(inset, 0.0)
				sp.rotation = PI * 0.5
			ao_layer.add_child(sp)


func apply_watercolor_shader(
	ground: TileMapLayer,
	obstacles: TileMapLayer,
	blend_layer: TileMapLayer,
	preset: Dictionary,
	use_splat: bool,
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	board_origin: Vector2i,
	board_size: Vector2i,
	spawn_cell: Vector2i,
	goal_cell: Vector2i,
	seed_salt: int,
	road_layout: Dictionary = {}
) -> void:
	var shader: Shader = DecorTextures.load_shader(_state, DecorPreset.SHADER_BOARD_WATERCOLOR)
	if shader == null:
		return

	var base_mat: ShaderMaterial = ShaderMaterial.new()
	base_mat.shader = shader
	base_mat.set_shader_parameter("wash_tint_warm", preset.get("wash_warm", Color(1.04, 1.01, 0.94, 1.0)))
	base_mat.set_shader_parameter("wash_tint_cool", preset.get("wash_cool", Color(0.94, 0.98, 1.02, 1.0)))
	base_mat.set_shader_parameter("wash_strength", float(preset.get("wash_strength", 0.065)))
	base_mat.set_shader_parameter("wash_scale", float(preset.get("wash_scale", 0.0022)))
	base_mat.set_shader_parameter("paper_strength", float(preset.get("paper_strength", 0.045)))
	base_mat.set_shader_parameter("paper_scale", float(preset.get("paper_scale", 0.085)))
	base_mat.set_shader_parameter("grass_blend_enabled", 0.0)
	base_mat.set_shader_parameter("obs_shade_enabled", 0.0)
	base_mat.set_shader_parameter("road_enabled", 0.0)

	obstacles.material = base_mat
	if blend_layer != null:
		blend_layer.material = base_mat

	var grass_tex: Texture2D = null
	if use_splat:
		grass_tex = load(str(preset.get("grass_seamless_tex", ""))) as Texture2D
	var splat_active: bool = use_splat and grass_tex != null
	var has_obs_shade: bool = not obstacle_set.is_empty()
	var road_active: bool = bool(road_layout.get("enabled", false))

	if not splat_active and not has_obs_shade and not road_active:
		ground.material = base_mat
		_state.grass_splat_active = false
		return

	var ground_mat: ShaderMaterial = base_mat.duplicate() as ShaderMaterial
	if splat_active or has_obs_shade:
		var splat_tex: ImageTexture = build_grass_splat_texture(
			floor_set,
			obstacle_set,
			board_origin,
			board_size,
			spawn_cell,
			goal_cell,
			seed_salt
		)
		var splat_origin_local: Vector2 = Vector2(board_origin - Vector2i.ONE) * float(GridMetrics.CELL_PX)
		var splat_size_local: Vector2 = Vector2(board_size + Vector2i(2, 2)) * float(GridMetrics.CELL_PX)
		ground_mat.set_shader_parameter("splat_tex", splat_tex)
		ground_mat.set_shader_parameter("splat_origin_world", ground.to_global(splat_origin_local))
		ground_mat.set_shader_parameter("splat_size_world", splat_size_local * ground.global_scale.abs())
	if splat_active:
		ground_mat.set_shader_parameter("grass_blend_enabled", 1.0)
		ground_mat.set_shader_parameter("grass_tex", grass_tex)
		ground_mat.set_shader_parameter("grass_tex_scale", 0.0036)
		ground_mat.set_shader_parameter("grass_edge_softness", 0.115)
		_state.grass_splat_active = true
	else:
		ground_mat.set_shader_parameter("grass_blend_enabled", 0.0)
		_state.grass_splat_active = false
	if has_obs_shade:
		ground_mat.set_shader_parameter("obs_shade_enabled", 1.0)
		ground_mat.set_shader_parameter("obs_shade_color", preset.get("shadow_color", Color("#2A3328")))
		ground_mat.set_shader_parameter("obs_shade_strength", 0.36)
	else:
		ground_mat.set_shader_parameter("obs_shade_enabled", 0.0)

	if road_active:
		_bind_road_shader_params(ground_mat, preset, road_layout)

	ground.material = ground_mat


func _bind_road_shader_params(mat: ShaderMaterial, preset: Dictionary, road_layout: Dictionary) -> void:
	var raw_pts: PackedVector2Array = road_layout.get("points", PackedVector2Array())
	var raw_s: PackedFloat32Array = road_layout.get("arc_lengths", PackedFloat32Array())
	var pt_count: int = mini(DecorRoad.MAX_POLYLINE_POINTS, raw_pts.size())
	if pt_count < 2:
		mat.set_shader_parameter("road_enabled", 0.0)
		return

	var padded_pts: PackedVector2Array = PackedVector2Array()
	var padded_s: PackedFloat32Array = PackedFloat32Array()
	padded_pts.resize(DecorRoad.MAX_POLYLINE_POINTS)
	padded_s.resize(DecorRoad.MAX_POLYLINE_POINTS)
	var last_pt: Vector2 = raw_pts[pt_count - 1]
	var last_s: float = raw_s[pt_count - 1] if raw_s.size() >= pt_count else 0.0
	for i: int in range(DecorRoad.MAX_POLYLINE_POINTS):
		if i < pt_count:
			padded_pts[i] = raw_pts[i]
			padded_s[i] = raw_s[i] if i < raw_s.size() else last_s
		else:
			padded_pts[i] = last_pt
			padded_s[i] = last_s

	var asphalt_path: String = str(preset.get("road_asphalt_tex", ""))
	var asphalt_tex: Texture2D = null
	if not asphalt_path.is_empty() and ResourceLoader.exists(asphalt_path):
		asphalt_tex = load(asphalt_path) as Texture2D
	if asphalt_tex == null:
		asphalt_tex = DecorTextures.prototype_asphalt(_state)

	var curb_path: String = str(preset.get("road_curb_tex", ""))
	var curb_tex: Texture2D = null
	if not curb_path.is_empty() and ResourceLoader.exists(curb_path):
		curb_tex = load(curb_path) as Texture2D
	if curb_tex == null:
		curb_tex = DecorTextures.prototype_curb(_state)

	mat.set_shader_parameter("road_enabled", 1.0)
	mat.set_shader_parameter("road_pt_count", pt_count)
	mat.set_shader_parameter("road_pts", padded_pts)
	mat.set_shader_parameter("road_s", padded_s)
	mat.set_shader_parameter("road_half_width", float(road_layout.get("half_width_px", 144.0)))
	mat.set_shader_parameter("road_curb_width", float(road_layout.get("curb_width_px", 20.0)))
	mat.set_shader_parameter("road_lane_count", int(road_layout.get("lane_count", 2)))
	mat.set_shader_parameter("road_lane_width", float(road_layout.get("lane_width_px", 144.0)))
	mat.set_shader_parameter("road_asphalt_tex", asphalt_tex)
	mat.set_shader_parameter("road_curb_tex", curb_tex)
	mat.set_shader_parameter("road_asphalt_scale", 0.0035)
	mat.set_shader_parameter("road_curb_len", float(preset.get("road_curb_len_px", 384.0)))
	if road_layout.has("deck_mask_tex"):
		mat.set_shader_parameter("road_deck_mask_tex", road_layout["deck_mask_tex"])
		mat.set_shader_parameter("road_mask_origin_world", road_layout["mask_origin_world"])
		mat.set_shader_parameter("road_mask_size_world", road_layout["mask_size_world"])


func build_grass_splat_texture(
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	board_origin: Vector2i,
	board_size: Vector2i,
	spawn_cell: Vector2i,
	goal_cell: Vector2i,
	seed_salt: int
) -> ImageTexture:
	var w: int = maxi(3, board_size.x + 2)
	var h: int = maxi(3, board_size.y + 2)
	var ox: int = board_origin.x - 1
	var oy: int = board_origin.y - 1

	var weights: PackedFloat32Array = PackedFloat32Array()
	weights.resize(w * h)
	for gy: int in range(h):
		for gx: int in range(w):
			var c: Vector2i = Vector2i(ox + gx, oy + gy)
			var val: float = 0.42 + (DecorPreset.fbm_value_2d(float(c.x) * 0.25, float(c.y) * 0.25, seed_salt ^ 0x1B873593) - 0.5) * 0.46
			if obstacle_set.has(c):
				val = 0.94
			elif floor_set.has(c):
				var near_obs: bool = false
				var near_edge: bool = false
				for d: Vector2i in DecorPreset.CARDINAL_DIRS:
					var n: Vector2i = c + d
					if obstacle_set.has(n):
						near_obs = true
					if not floor_set.has(n):
						near_edge = true
				if near_obs:
					val += 0.28
				if near_edge:
					val += 0.28
				if not near_obs and not near_edge:
					val -= 0.24
				if c == spawn_cell or c == goal_cell:
					val -= 0.50
				else:
					for d: Vector2i in DecorPreset.CARDINAL_DIRS:
						if c + d == spawn_cell or c + d == goal_cell:
							val -= 0.22
							break
			else:
				val = 0.58
			weights[gy * w + gx] = clampf(val, 0.0, 1.0)

	# 1 次轻量 3x3 高斯平滑草土权重
	var grass_smooth: PackedFloat32Array = PackedFloat32Array()
	grass_smooth.resize(w * h)
	for gy: int in range(h):
		for gx: int in range(w):
			var acc: float = 0.0
			var w_sum: float = 0.0
			for ky: int in range(-1, 2):
				var sy: int = clampi(gy + ky, 0, h - 1)
				var wy: float = 2.0 if ky == 0 else 1.0
				for kx: int in range(-1, 2):
					var sx: int = clampi(gx + kx, 0, w - 1)
					var wx: float = 2.0 if kx == 0 else 1.0
					var kw: float = wx * wy
					acc += weights[sy * w + sx] * kw
					w_sum += kw
			grass_smooth[gy * w + gx] = clampf(acc / maxf(w_sum, 1.0), 0.0, 1.0)

	# 升级至 FORMAT_RG8（每格 8x8 子像素）：.r = 双线性平滑草土权重，.g = 不可走障碍格 2 轮可分离 5-tap 高斯圆润遮罩
	const SUB := 8
	var tw: int = w * SUB
	var th: int = h * SUB
	var obs_buf: PackedFloat32Array = PackedFloat32Array()
	obs_buf.resize(tw * th)
	var obs_tmp: PackedFloat32Array = PackedFloat32Array()
	obs_tmp.resize(tw * th)
	for py: int in range(th):
		@warning_ignore("integer_division")
		var cgy: int = py / SUB
		for px: int in range(tw):
			@warning_ignore("integer_division")
			var cgx: int = px / SUB
			var c: Vector2i = Vector2i(ox + cgx, oy + cgy)
			obs_buf[py * tw + px] = 1.0 if obstacle_set.has(c) else 0.0

	for _pass: int in range(2):
		for py: int in range(th):
			var row_off: int = py * tw
			for px: int in range(tw):
				var s: float = (
					obs_buf[row_off + clampi(px - 2, 0, tw - 1)] * 1.0
					+ obs_buf[row_off + clampi(px - 1, 0, tw - 1)] * 4.0
					+ obs_buf[row_off + px] * 6.0
					+ obs_buf[row_off + clampi(px + 1, 0, tw - 1)] * 4.0
					+ obs_buf[row_off + clampi(px + 2, 0, tw - 1)] * 1.0
				) / 16.0
				obs_tmp[row_off + px] = s
		for py: int in range(th):
			var y_m2: int = clampi(py - 2, 0, th - 1) * tw
			var y_m1: int = clampi(py - 1, 0, th - 1) * tw
			var y_0: int = py * tw
			var y_p1: int = clampi(py + 1, 0, th - 1) * tw
			var y_p2: int = clampi(py + 2, 0, th - 1) * tw
			for px: int in range(tw):
				var s: float = (
					obs_tmp[y_m2 + px] * 1.0
					+ obs_tmp[y_m1 + px] * 4.0
					+ obs_tmp[y_0 + px] * 6.0
					+ obs_tmp[y_p1 + px] * 4.0
					+ obs_tmp[y_p2 + px] * 1.0
				) / 16.0
				obs_buf[y_0 + px] = s

	var img: Image = Image.create(tw, th, false, Image.FORMAT_RG8)
	for py: int in range(th):
		var fy: float = (float(py) + 0.5) / float(SUB) - 0.5
		var y0: int = clampi(int(floor(fy)), 0, h - 1)
		var y1: int = clampi(y0 + 1, 0, h - 1)
		var ty: float = clampf(fy - float(y0), 0.0, 1.0)
		for px: int in range(tw):
			var fx: float = (float(px) + 0.5) / float(SUB) - 0.5
			var x0: int = clampi(int(floor(fx)), 0, w - 1)
			var x1: int = clampi(x0 + 1, 0, w - 1)
			var tx: float = clampf(fx - float(x0), 0.0, 1.0)
			var g00: float = grass_smooth[y0 * w + x0]
			var g10: float = grass_smooth[y0 * w + x1]
			var g01: float = grass_smooth[y1 * w + x0]
			var g11: float = grass_smooth[y1 * w + x1]
			var g_val: float = lerpf(lerpf(g00, g10, tx), lerpf(g01, g11, tx), ty)
			var o_val: float = clampf(obs_buf[py * tw + px], 0.0, 1.0)
			img.set_pixel(px, py, Color(g_val, o_val, 0.0, 1.0))

	return ImageTexture.create_from_image(img)


func apply_contact_shadows(config: Dictionary, preset: Dictionary) -> void:
	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))
	var shadow_tex: ImageTexture = DecorTextures.oval_shadow(_state)
	var shadow_tint: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 1.0)

	var head_sp: Sprite2D = config.get("head_sprite") as Sprite2D
	if head_sp != null:
		_ensure_contact_shadow(head_sp, shadow_tex, shadow_tint, Vector2(0.0, -19.0), Vector2(0.98, 0.72))

	var tail_sp: Sprite2D = config.get("tail_sprite") as Sprite2D
	if tail_sp != null:
		_ensure_contact_shadow(tail_sp, shadow_tex, shadow_tint, Vector2(0.0, -14.0), Vector2(1.34, 0.96))

	var goal_node: Node2D = config.get("goal_node") as Node2D
	if goal_node != null:
		_ensure_contact_shadow(goal_node, shadow_tex, shadow_tint, Vector2(0.0, 24.0), Vector2(1.18, 0.86), true)

	for raw_food: Variant in config.get("foods", []):
		var food_node: Node2D = raw_food as Node2D
		if food_node != null and is_instance_valid(food_node):
			_ensure_contact_shadow(food_node, shadow_tex, shadow_tint, Vector2(0.0, 15.0), Vector2(0.78, 0.58), true)

	for raw_mech: Variant in config.get("mechanisms", []):
		var mech_node: Node2D = raw_mech as Node2D
		if mech_node != null and is_instance_valid(mech_node):
			_ensure_contact_shadow(mech_node, shadow_tex, shadow_tint, Vector2(0.0, -30.0), Vector2(1.02, 0.78), true)


func _ensure_contact_shadow(
	host: Node2D,
	tex: ImageTexture,
	tint: Color,
	local_pos: Vector2,
	shadow_scale: Vector2,
	move_to_front: bool = false
) -> void:
	var existing: Sprite2D = host.get_node_or_null("ContactShadow") as Sprite2D
	var sp: Sprite2D = existing
	if sp == null:
		sp = Sprite2D.new()
		sp.name = "ContactShadow"
		sp.show_behind_parent = true
		host.add_child(sp)
		if move_to_front:
			host.move_child(sp, 0)
	sp.texture = tex
	sp.modulate = tint
	sp.position = local_pos
	sp.scale = shadow_scale
