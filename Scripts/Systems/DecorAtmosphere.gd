class_name DecorAtmosphere
extends RefCounted
## ============================================================================
## DecorAtmosphere — 氛围层装配 helper（底幕 / 棋盘距离场 / 外缘 rim / 光影 / 调色 / 线沸腾）
## ----------------------------------------------------------------------------
## 职责：
##   1. 纯黑底幕 VoidBackdropLayer + 世界空间棋盘距离场（供外围封边羽化与光影裁剪复用）；
##   2. RPG Maker 式双圈密林外缘封边 OutskirtRimBack/Front（贴棋盘边界生长、外缘渐暗羽化）；
##   3. DappledLightOverlay、MorningMistOverlay / GodRaysOverlay、ActGradeLayer（layer=5）与 LineBoil 材质。
## 由 LevelDecorator 组合调用，共享 DecorState 的快照与缓存；不负责地表贴花、道具匹配与占位。
## ============================================================================

var _state: DecorState


func _init(state: DecorState) -> void:
	_state = state

func build_void_backdrop(level_root: Node, world: Node2D, preset: Dictionary) -> void:
	var bg_node: CanvasItem = world.get_node_or_null("Bg") as CanvasItem
	if bg_node != null:
		bg_node.visible = false

	var layer: CanvasLayer = CanvasLayer.new()
	layer.name = "VoidBackdropLayer"
	layer.layer = -10

	var rect: ColorRect = ColorRect.new()
	rect.name = "VoidRect"
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.color = preset.get("void_color", Color("#000000"))
	layer.add_child(rect)
	level_root.add_child(layer)


func build_board_dist_texture(
	ground: TileMapLayer,
	floor_set: Dictionary,
	board_origin: Vector2i,
	board_size: Vector2i
) -> Dictionary:
	var pad_cells: int = 4
	var sub: int = 2
	var max_dist_cells: float = 2.6
	var grid_w: int = maxi(4, board_size.x + pad_cells * 2)
	var grid_h: int = maxi(4, board_size.y + pad_cells * 2)
	var tex_w: int = grid_w * sub
	var tex_h: int = grid_h * sub
	var ox: int = board_origin.x - pad_cells
	var oy: int = board_origin.y - pad_cells

	var floor_coords: Array[Vector2] = []
	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		floor_coords.append(Vector2(float(c.x) + 0.5, float(c.y) + 0.5))

	var raw_vals: PackedFloat32Array = PackedFloat32Array()
	raw_vals.resize(tex_w * tex_h)
	for py: int in range(tex_h):
		var wy: float = float(oy) + (float(py) + 0.5) / float(sub)
		for px: int in range(tex_w):
			var wx: float = float(ox) + (float(px) + 0.5) / float(sub)
			var cell: Vector2i = Vector2i(int(floor(wx)), int(floor(wy)))
			if floor_set.has(cell):
				raw_vals[py * tex_w + px] = 0.0
				continue
			var min_d2: float = 999999.0
			for fc: Vector2 in floor_coords:
				var dx: float = maxf(0.0, absf(wx - fc.x) - 0.5)
				var dy: float = maxf(0.0, absf(wy - fc.y) - 0.5)
				var d2: float = dx * dx + dy * dy
				if d2 < min_d2:
					min_d2 = d2
			var norm_d: float = clampf(sqrt(min_d2) / max_dist_cells, 0.0, 1.0)
			raw_vals[py * tex_w + px] = norm_d

	# 1 次 3x3 平滑，消除子格锯齿过渡
	var img: Image = Image.create(tex_w, tex_h, false, Image.FORMAT_R8)
	for py: int in range(tex_h):
		for px: int in range(tex_w):
			var acc: float = 0.0
			var w_sum: float = 0.0
			for ky: int in range(-1, 2):
				var sy: int = clampi(py + ky, 0, tex_h - 1)
				var wy_k: float = 2.0 if ky == 0 else 1.0
				for kx: int in range(-1, 2):
					var sx: int = clampi(px + kx, 0, tex_w - 1)
					var wx_k: float = 2.0 if kx == 0 else 1.0
					var kw: float = wx_k * wy_k
					acc += raw_vals[sy * tex_w + sx] * kw
					w_sum += kw
			var v: float = clampf(acc / maxf(w_sum, 1.0), 0.0, 1.0)
			img.set_pixel(px, py, Color(v, v, v, 1.0))

	var tex: ImageTexture = ImageTexture.create_from_image(img)
	var origin_local: Vector2 = Vector2(ox, oy) * float(GridMetrics.CELL_PX)
	var size_local: Vector2 = Vector2(grid_w, grid_h) * float(GridMetrics.CELL_PX)
	return {
		"tex": tex,
		"origin_world": ground.to_global(origin_local),
		"size_world": size_local * ground.global_scale.abs(),
	}


func build_outskirt_rim(
	world: Node2D,
	ground: TileMapLayer,
	obstacles: TileMapLayer,
	floor_set: Dictionary,
	preset: Dictionary,
	dist_info: Dictionary,
	seed_salt: int
) -> void:
	_state.outskirt_rim_count = 0
	var rim_style: String = str(preset.get("rim_style", "forest_recessed"))
	if rim_style == "elevated_overpass":
		_build_elevated_overpass_rim(world, ground, floor_set, preset, dist_info, seed_salt)
		return
	var rim_paths: Dictionary = preset.get("rim_assets", {})
	if rim_paths.is_empty():
		return

	var rim_tex: Dictionary = {}
	for key_var: Variant in rim_paths.keys():
		var key: String = str(key_var)
		var path: String = str(rim_paths[key])
		if path.is_empty() or not ResourceLoader.exists(path):
			continue
		var loaded: Texture2D = load(path) as Texture2D
		if loaded != null:
			rim_tex[key] = loaded
	if rim_tex.is_empty():
		return

	var ring1_set: Dictionary = {}
	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		for oy: int in range(-1, 2):
			for ox: int in range(-1, 2):
				if ox == 0 and oy == 0:
					continue
				var n: Vector2i = c + Vector2i(ox, oy)
				if not floor_set.has(n):
					ring1_set[n] = true

	var ring2_set: Dictionary = {}
	for k: Variant in ring1_set.keys():
		var c: Vector2i = k as Vector2i
		for oy: int in range(-1, 2):
			for ox: int in range(-1, 2):
				if ox == 0 and oy == 0:
					continue
				var n: Vector2i = c + Vector2i(ox, oy)
				if not floor_set.has(n) and not ring1_set.has(n):
					ring2_set[n] = true

	var rim_shader: Shader = DecorTextures.load_shader(_state, DecorPreset.SHADER_RIM_VOID_FADE)
	var rim_mat: ShaderMaterial = null
	var rim_back_mat: ShaderMaterial = null
	if rim_shader != null and dist_info.has("tex"):
		rim_mat = ShaderMaterial.new()
		rim_mat.shader = rim_shader
		rim_mat.set_shader_parameter("board_dist_tex", dist_info["tex"])
		rim_mat.set_shader_parameter("mask_origin_world", dist_info["origin_world"])
		rim_mat.set_shader_parameter("mask_size_world", dist_info["size_world"])
		rim_mat.set_shader_parameter("void_color", preset.get("void_color", Color("#000000")))
		rim_mat.set_shader_parameter("darken_start", 0.16)
		rim_mat.set_shader_parameter("darken_end", 0.80)
		rim_mat.set_shader_parameter("fade_start", 0.44)
		rim_mat.set_shader_parameter("fade_end", 0.96)

		rim_back_mat = rim_mat.duplicate() as ShaderMaterial
		rim_back_mat.set_shader_parameter("darken_start", 0.08)
		rim_back_mat.set_shader_parameter("darken_end", 0.72)
		rim_back_mat.set_shader_parameter("fade_start", 0.34)
		rim_back_mat.set_shader_parameter("fade_end", 0.94)

	var back_root: Node2D = Node2D.new()
	back_root.name = "OutskirtRimBack"
	back_root.z_index = -2
	back_root.y_sort_enabled = true
	world.add_child(back_root)
	world.move_child(back_root, ground.get_index())

	var front_root: Node2D = Node2D.new()
	front_root.name = "OutskirtRimFront"
	front_root.z_index = 0
	front_root.y_sort_enabled = true
	world.add_child(front_root)
	var ao_node: Node = world.get_node_or_null("WallAoLayer")
	var front_idx: int = (ao_node.get_index() + 1) if ao_node != null else obstacles.get_index()
	world.move_child(front_root, mini(front_idx, obstacles.get_index()))

	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))
	var shadow_tex: ImageTexture = DecorTextures.oval_shadow(_state)
	var cushion_tex: ImageTexture = DecorTextures.rim_cushion(_state)

	# 1. Ring 1 柔和径向暗影垫（消除树干后黑孔且绝无硬树叶被 Ground 切边）+ Ring 2 外圈暗冠（外推避开 Ground 边界）
	var ring1_list: Array[Vector2i] = DecorPreset.sorted_cell_keys(ring1_set)
	var ring2_list: Array[Vector2i] = DecorPreset.sorted_cell_keys(ring2_set)
	var floor_centers: Array[Vector2] = []
	for fk: Variant in floor_set.keys():
		var fc: Vector2i = fk as Vector2i
		floor_centers.append(Vector2(fc))
	var outer_tex: Texture2D = rim_tex.get("outer_puff", rim_tex.get("canopy_broad", null)) as Texture2D
	var broad_tex: Texture2D = rim_tex.get("canopy_broad", outer_tex) as Texture2D
	for c: Vector2i in ring1_list:
		var pos_u: Vector2 = GridMetrics.cell_center(c) + Vector2(
			(DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x1A2B) * 2.0 - 1.0) * 6.0,
			(DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2B3C) * 2.0 - 1.0) * 6.0
		)
		var sc_u: float = 1.05 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x3C4D) * 0.16
		var sp_u: Sprite2D = _spawn_rim_sprite(back_root, cushion_tex, pos_u, Vector2.ZERO, sc_u, false, Color.WHITE, null, null, Color.TRANSPARENT)
		sp_u.name = "RimCushion"
		_state.outskirt_rim_count += 1
	for c: Vector2i in ring2_list:
		if outer_tex == null:
			continue
		var is_south_outer: bool = ring1_set.has(c + Vector2i.UP) and not ring1_set.has(c + Vector2i.DOWN)
		var pick_tex: Texture2D = outer_tex if (is_south_outer or DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x1144) > 0.28) else broad_tex
		# 沿远离最近地板格的方向外推 16px，避免外二圈树叶伸入 Ground 下方被切一半
		var push_away: Vector2 = Vector2.ZERO
		if not floor_centers.is_empty():
			var cv: Vector2 = Vector2(c)
			var nearest: Vector2 = floor_centers[0]
			var best_d2: float = cv.distance_squared_to(nearest)
			for fpos: Vector2 in floor_centers:
				var d2: float = cv.distance_squared_to(fpos)
				if d2 < best_d2:
					best_d2 = d2
					nearest = fpos
			var diff: Vector2 = cv - nearest
			if diff.length_squared() > 0.001:
				push_away = diff.normalized() * 16.0
		var pos: Vector2 = GridMetrics.cell_center(c) + push_away
		pos += Vector2(
			(DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2233) * 2.0 - 1.0) * 10.0,
			(DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x3344) * 2.0 - 1.0) * 8.0
		)
		var sc: float = (0.86 if is_south_outer else 0.90) + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x4455) * 0.14
		var flip_h: bool = DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x5566) > 0.5
		var tint: Color = Color(0.64, 0.70, 0.66, 0.96) if not is_south_outer else Color(0.52, 0.58, 0.54, 0.92)
		_spawn_rim_sprite(back_root, pick_tex, pos, Vector2.ZERO, sc, flip_h, tint, rim_back_mat, null, Color.TRANSPARENT)
		_state.outskirt_rim_count += 1

	# 2. Ring 1 贴边森林围墙（统一 2.5D 接地 Y-Sort：根部钉死接地点，北高南低、岛状空位仅刷中低矮灌木）
	var consumed_north: Dictionary = {}
	var shrub_keys: Array[String] = []
	for k_sh: String in ["shrub_a", "shrub_b", "shrub_c"]:
		if rim_tex.has(k_sh):
			shrub_keys.append(k_sh)
	var side_keys: Array[String] = shrub_keys.duplicate()
	if rim_tex.has("tree_clump"):
		side_keys.append("tree_clump")
	var south_keys: Array[String] = []
	for k_south: String in ["south_low_a", "south_low_b"]:
		if rim_tex.has(k_south):
			south_keys.append(k_south)
	var wide_keys: Array[String] = []
	for k_wide: String in ["canopy_wide", "canopy_broad"]:
		if rim_tex.has(k_wide):
			wide_keys.append(k_wide)

	for c: Vector2i in ring1_list:
		if consumed_north.has(c):
			continue
		var has_n: bool = floor_set.has(c + Vector2i.UP)
		var has_s: bool = floor_set.has(c + Vector2i.DOWN)
		var has_l: bool = floor_set.has(c + Vector2i.LEFT)
		var has_r: bool = floor_set.has(c + Vector2i.RIGHT)
		var is_pure_south: bool = has_n and not has_s and not has_l and not has_r
		var is_pure_north: bool = has_s and not has_n and not has_l and not has_r
		var is_north_concave: bool = has_s and not has_n and (has_l or has_r)
		var is_island_pocket: bool = has_n and not is_pure_south
		var flip_h: bool = DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x7711) > 0.5
		var jx: float = (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x8822) * 2.0 - 1.0) * 5.0
		var jy: float = (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x9933) * 2.0 - 1.0) * 3.0
		var cc: Vector2 = GridMetrics.cell_center(c)

		# 2a. 纯南缘：低矮收边灌木，贴合底边不挡底行可走格
		if is_pure_south and not south_keys.is_empty():
			var sk: String = south_keys[posmod(c.x * 31 + c.y * 17 + seed_salt, south_keys.size())]
			var stex: Texture2D = rim_tex[sk] as Texture2D
			var spos: Vector2 = Vector2(cc.x + jx, cc.y + 22.0 + jy)
			var ssc: float = 1.12 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xAA44) * 0.12
			var sp_s: Sprite2D = _spawn_rim_sprite(front_root, stex, spos, Vector2(0.0, -float(stex.get_height()) * 0.24), ssc, flip_h, Color(0.76, 0.80, 0.78, 1.0), rim_mat, null, Color.TRANSPARENT)
			DecorProps.register_occludable_rim_sprite(_state.occludable_props, sp_s)
			_state.outskirt_rim_count += 1
			continue

		# 2b. 中间岛状空位（北侧紧贴可走格）：禁刷高大树冠，仅用中低矮灌木/盘根堆保持北通道可读
		if is_island_pocket and not shrub_keys.is_empty():
			var ik: String = shrub_keys[posmod((c.x * 73856093) ^ (c.y * 19349663) ^ seed_salt, shrub_keys.size())]
			var itex: Texture2D = rim_tex[ik] as Texture2D
			var ipos: Vector2 = Vector2(cc.x + jx, cc.y + 22.0 + jy)
			var isc: float = 0.88 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xAB12) * 0.14
			var sh_tint_i: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 0.44)
			var sp_i: Sprite2D = _spawn_rim_sprite(front_root, itex, ipos, Vector2(0.0, -float(itex.get_height()) * 0.34), isc, flip_h, Color(0.92, 0.96, 0.93, 1.0), rim_mat, shadow_tex, sh_tint_i)
			DecorProps.register_occludable_rim_sprite(_state.occludable_props, sp_i)
			_state.outskirt_rim_count += 1
			continue

		# 2c. 纯北缘直边：优先横向 2 格连拼高大双树冠，根部钉在 cell_bottom - 8（恒在最北行管道/花/阿吉后方）
		if is_pure_north and not wide_keys.is_empty():
			var c_right: Vector2i = c + Vector2i.RIGHT
			var right_is_pure_north: bool = ring1_set.has(c_right) and not consumed_north.has(c_right) \
				and floor_set.has(c_right + Vector2i.DOWN) and not floor_set.has(c_right + Vector2i.UP) \
				and not floor_set.has(c_right + Vector2i.LEFT) and not floor_set.has(c_right + Vector2i.RIGHT)
			if right_is_pure_north and DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xBB55) < 0.78:
				consumed_north[c] = true
				consumed_north[c_right] = true
				var wk: String = wide_keys[posmod(c.x * 13 + c.y * 29 + seed_salt, wide_keys.size())]
				var wtex: Texture2D = rim_tex[wk] as Texture2D
				var wpos: Vector2 = Vector2((cc.x + GridMetrics.cell_center(c_right).x) * 0.5 + jx * 0.5, cc.y + 40.0 + jy)
				var wsc: float = 1.06 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xCC66) * 0.14
				var sh_tint_w: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 0.58)
				_spawn_rim_sprite(front_root, wtex, wpos, Vector2(0.0, -float(wtex.get_height()) * 0.42), wsc, flip_h, Color(0.95, 0.98, 0.95, 1.0), rim_mat, shadow_tex, sh_tint_w)
				_state.outskirt_rim_count += 1
				continue

		if side_keys.is_empty():
			continue

		# 2d. 单格纯北缘 / L 型内凹转角 / 左右侧边 / 外拐角
		var idx: int = posmod((c.x * 73856093) ^ (c.y * 19349663) ^ seed_salt, side_keys.size())
		var pkey: String = side_keys[idx]
		if is_pure_north and rim_tex.has("tree_clump") and DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xDD77) < 0.65:
			pkey = "tree_clump"
		var ptex: Texture2D = rim_tex[pkey] as Texture2D
		var pull_x: float = 0.0
		var base_y_off: float = 28.0
		var off_ratio: float = 0.34
		if is_pure_north:
			base_y_off = 40.0
			off_ratio = 0.42
		elif is_north_concave:
			base_y_off = 34.0
			off_ratio = 0.36
			if has_l:
				pull_x -= 10.0
			if has_r:
				pull_x += 10.0
		else:
			if has_l:
				pull_x -= 14.0
			if has_r:
				pull_x += 14.0
			if pull_x == 0.0:
				for d: Vector2i in DecorPreset.DIAGONAL_DIRS:
					if floor_set.has(c + d):
						pull_x += float(d.x) * 5.0
						break
		var base_pos: Vector2 = Vector2(cc.x + pull_x + jx, cc.y + base_y_off + jy)
		var psc: float = (1.02 if pkey == "tree_clump" else 0.96) + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0xEE88) * 0.16
		var sh_tint: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 0.48)
		var sp_rim: Sprite2D = _spawn_rim_sprite(front_root, ptex, base_pos, Vector2(0.0, -float(ptex.get_height()) * off_ratio), psc, flip_h, Color(0.92, 0.96, 0.93, 1.0), rim_mat, shadow_tex, sh_tint)
		if not is_pure_north:
			DecorProps.register_occludable_rim_sprite(_state.occludable_props, sp_rim)
		_state.outskirt_rim_count += 1


func _spawn_rim_sprite(
	parent: Node2D,
	tex: Texture2D,
	pos: Vector2,
	offset: Vector2,
	scale_val: float,
	flip_h: bool,
	tint: Color,
	mat: ShaderMaterial,
	shadow_tex: Texture2D,
	shadow_tint: Color
) -> Sprite2D:
	var sp: Sprite2D = Sprite2D.new()
	sp.texture = tex
	sp.position = pos
	sp.offset = offset
	sp.scale = Vector2(scale_val, scale_val)
	sp.flip_h = flip_h
	sp.modulate = tint
	if mat != null:
		sp.material = mat
	parent.add_child(sp)
	if shadow_tex != null and shadow_tint.a > 0.01:
		var sh: Sprite2D = Sprite2D.new()
		sh.name = "RimShadow"
		sh.texture = shadow_tex
		sh.modulate = shadow_tint
		sh.show_behind_parent = true
		sh.position = Vector2(0.0, offset.y + float(tex.get_height()) * 0.28)
		sh.scale = Vector2(float(tex.get_width()) / 64.0 * 1.05, float(tex.get_height()) / 64.0 * 0.55)
		sp.add_child(sh)
	return sp


## 第 2 幕高架凸台完整做法 A 外围封边：南缘下伸桥墩 + 镂空洞口暗路 + 外围暗化断匝道/矮楼顶/下层树冠
func _build_elevated_overpass_rim(
	world: Node2D,
	ground: TileMapLayer,
	floor_set: Dictionary,
	preset: Dictionary,
	dist_info: Dictionary,
	seed_salt: int
) -> void:
	if floor_set.is_empty():
		return
	var rim_paths: Dictionary = preset.get("rim_assets", {})
	var rim_tex: Dictionary = {}
	for key_var: Variant in rim_paths.keys():
		var key: String = str(key_var)
		var path: String = str(rim_paths[key])
		if not path.is_empty() and ResourceLoader.exists(path):
			var loaded: Texture2D = load(path) as Texture2D
			if loaded != null:
				rim_tex[key] = loaded

	var pier_tex: Texture2D = rim_tex.get("pier", DecorTextures.prototype_elevated_rim(_state, "pier")) as Texture2D
	var hole_tex: Texture2D = rim_tex.get("underpass_hole", DecorTextures.prototype_elevated_rim(_state, "underpass_hole")) as Texture2D
	var ramp_texs: Array[Texture2D] = []
	for rk: String in ["ramp_diag_a", "ramp_diag_b"]:
		if rim_tex.has(rk):
			ramp_texs.append(rim_tex[rk] as Texture2D)
	if ramp_texs.is_empty():
		ramp_texs.append(DecorTextures.prototype_elevated_rim(_state, "ramp"))
	var roof_texs: Array[Texture2D] = []
	for rfk: String in ["rooftop_a", "rooftop_b"]:
		if rim_tex.has(rfk):
			roof_texs.append(rim_tex[rfk] as Texture2D)
	if roof_texs.is_empty():
		roof_texs.append(DecorTextures.prototype_elevated_rim(_state, "rooftop"))
	var canopy_texs: Array[Texture2D] = []
	for ck: String in ["lower_canopy_a", "lower_canopy_b"]:
		if rim_tex.has(ck):
			canopy_texs.append(rim_tex[ck] as Texture2D)
	if canopy_texs.is_empty():
		canopy_texs.append(DecorTextures.prototype_elevated_rim(_state, "lower_canopy"))

	var rim_shader: Shader = DecorTextures.load_shader(_state, DecorPreset.SHADER_RIM_VOID_FADE)
	var rim_back_mat: ShaderMaterial = null
	if rim_shader != null and dist_info.has("tex"):
		rim_back_mat = ShaderMaterial.new()
		rim_back_mat.shader = rim_shader
		rim_back_mat.set_shader_parameter("board_dist_tex", dist_info["tex"])
		rim_back_mat.set_shader_parameter("mask_origin_world", dist_info["origin_world"])
		rim_back_mat.set_shader_parameter("mask_size_world", dist_info["size_world"])
		rim_back_mat.set_shader_parameter("void_color", preset.get("void_color", Color("#000000")))
		rim_back_mat.set_shader_parameter("darken_start", 0.10)
		rim_back_mat.set_shader_parameter("darken_end", 0.78)
		rim_back_mat.set_shader_parameter("fade_start", 0.38)
		rim_back_mat.set_shader_parameter("fade_end", 0.96)

	var back_root: Node2D = Node2D.new()
	back_root.name = "OutskirtRimBack"
	back_root.z_index = -2
	back_root.y_sort_enabled = true
	world.add_child(back_root)
	world.move_child(back_root, ground.get_index())

	# 1. 棋盘边界统计与南缘桥墩（按连续南暴露边每 2–3 格稳健落墩）
	var floor_keys: Array[Vector2i] = DecorPreset.sorted_cell_keys(floor_set)
	var min_c: Vector2i = floor_keys[0]
	var max_c: Vector2i = floor_keys[0]
	var south_edges: Array[Vector2i] = []
	for c: Vector2i in floor_keys:
		min_c = Vector2i(mini(min_c.x, c.x), mini(min_c.y, c.y))
		max_c = Vector2i(maxi(max_c.x, c.x), maxi(max_c.y, c.y))
		if not floor_set.has(c + Vector2i.DOWN):
			south_edges.append(c)

	var pier_placed_x: Dictionary = {}
	for c: Vector2i in south_edges:
		var span_left: bool = floor_set.has(c + Vector2i.LEFT) and not floor_set.has(c + Vector2i.LEFT + Vector2i.DOWN)
		var span_right: bool = floor_set.has(c + Vector2i.RIGHT) and not floor_set.has(c + Vector2i.RIGHT + Vector2i.DOWN)
		var is_isolated_tip: bool = not span_left and not span_right
		var on_cadence: bool = posmod(c.x - min_c.x, 3) == 1
		if not (is_isolated_tip or on_cadence):
			continue
		if pier_placed_x.has(c.x) and int(pier_placed_x[c.x]) == c.y - 1:
			continue
		pier_placed_x[c.x] = c.y
		var p_pos: Vector2 = GridMetrics.cell_center(c) + Vector2(0.0, float(GridMetrics.CELL_PX) * 0.42 + float(pier_tex.get_height()) * 0.42)
		_spawn_rim_sprite(back_root, pier_tex, p_pos, Vector2.ZERO, 1.0, false, Color(0.92, 0.94, 0.95, 1.0), rim_back_mat, null, Color.TRANSPARENT)
		_state.outskirt_rim_count += 1

	# 2. 棋盘内部镂空洞口（被 3+ 邻边或对边地板包围的非地板格）：垫下层暗路阴影
	for gy: int in range(min_c.y, max_c.y + 1):
		for gx: int in range(min_c.x, max_c.x + 1):
			var c: Vector2i = Vector2i(gx, gy)
			if floor_set.has(c):
				continue
			var n_count: int = 0
			var has_n: bool = floor_set.has(c + Vector2i.UP)
			var has_s: bool = floor_set.has(c + Vector2i.DOWN)
			var has_l: bool = floor_set.has(c + Vector2i.LEFT)
			var has_r: bool = floor_set.has(c + Vector2i.RIGHT)
			if has_n:
				n_count += 1
			if has_s:
				n_count += 1
			if has_l:
				n_count += 1
			if has_r:
				n_count += 1
			if n_count >= 3 or (has_n and has_s) or (has_l and has_r):
				var h_pos: Vector2 = GridMetrics.cell_center(c)
				_spawn_rim_sprite(back_root, hole_tex, h_pos, Vector2.ZERO, 0.88, false, Color(0.90, 0.92, 0.94, 1.0), null, null, Color.TRANSPARENT)
				_state.outskirt_rim_count += 1

	# 3. 外围暗化城市剪影（断匝道 / 矮楼顶 / 爬藤树冠，稀疏分布并通过 RimVoidFade 羽化进纯黑）
	var cell_px: float = float(GridMetrics.CELL_PX)
	var center_px: Vector2 = (Vector2(min_c) + Vector2(max_c + Vector2i.ONE)) * 0.5 * cell_px
	var ring_slots: Array[Vector2] = [
		Vector2(float(min_c.x - 2) * cell_px, float(min_c.y - 1) * cell_px),
		Vector2(float(max_c.x + 2) * cell_px, float(min_c.y - 1) * cell_px),
		Vector2(float(min_c.x - 2) * cell_px, float(max_c.y + 1) * cell_px),
		Vector2(float(max_c.x + 2) * cell_px, float(max_c.y + 1) * cell_px),
		Vector2(center_px.x - cell_px * 2.2, float(min_c.y - 2) * cell_px),
		Vector2(center_px.x + cell_px * 2.2, float(min_c.y - 2) * cell_px),
		Vector2(float(min_c.x - 2) * cell_px, center_px.y),
		Vector2(float(max_c.x + 2) * cell_px, center_px.y),
	]
	for i: int in range(ring_slots.size()):
		var base_p: Vector2 = ring_slots[i]
		var jx: float = (DecorPreset.hash_01(i, min_c.x, seed_salt ^ 0x3E2A11) * 2.0 - 1.0) * 28.0
		var jy: float = (DecorPreset.hash_01(i, max_c.y, seed_salt ^ 0x5B4C22) * 2.0 - 1.0) * 22.0
		var pick: int = posmod(i + int(DecorPreset.hash_01(i, 7, seed_salt ^ 0x8F11) * 3.0), 3)
		var tex: Texture2D
		var sc: float = 1.0
		var tint: Color = Color(0.84, 0.87, 0.88, 0.96)
		if pick == 0:
			tex = ramp_texs[posmod(i + seed_salt, ramp_texs.size())]
			sc = 1.05
		elif pick == 1:
			tex = roof_texs[posmod(i + seed_salt, roof_texs.size())]
			sc = 1.02
		else:
			tex = canopy_texs[posmod(i + seed_salt, canopy_texs.size())]
			sc = 0.95
			tint = Color(0.76, 0.82, 0.78, 0.94)
		var flip_h: bool = DecorPreset.hash_01(i, 19, seed_salt ^ 0x77AA) > 0.5
		_spawn_rim_sprite(back_root, tex, base_p + Vector2(jx, jy), Vector2.ZERO, sc, flip_h, tint, rim_back_mat, null, Color.TRANSPARENT)
		_state.outskirt_rim_count += 1


func build_morning_atmosphere(
	world: Node2D,
	board_origin: Vector2i,
	board_size: Vector2i,
	preset: Dictionary,
	reduced_motion: bool,
	dist_info: Dictionary
) -> void:
	if not bool(preset.get("morning_atmosphere", false)):
		return
	var board_px: Vector2 = Vector2(board_size) * float(GridMetrics.CELL_PX)
	var origin_px: Vector2 = Vector2(board_origin) * float(GridMetrics.CELL_PX)
	var margin: float = float(GridMetrics.CELL_PX) * 3.5
	var center: Vector2 = origin_px + board_px * 0.5
	var size_sc: Vector2 = board_px + Vector2(margin * 2.0, margin * 2.0)
	var red_val: float = 1.0 if reduced_motion else 0.0

	var mist_shader: Shader = DecorTextures.load_shader(_state, DecorPreset.SHADER_MORNING_MIST)
	if mist_shader != null:
		var mist_mat: ShaderMaterial = ShaderMaterial.new()
		mist_mat.shader = mist_shader
		mist_mat.set_shader_parameter("reduced_motion", red_val)
		if dist_info.has("tex"):
			mist_mat.set_shader_parameter("use_board_mask", 1.0)
			mist_mat.set_shader_parameter("board_dist_tex", dist_info["tex"])
			mist_mat.set_shader_parameter("mask_origin_world", dist_info["origin_world"])
			mist_mat.set_shader_parameter("mask_size_world", dist_info["size_world"])
		var mist_sp: Sprite2D = Sprite2D.new()
		mist_sp.name = "MorningMistOverlay"
		mist_sp.texture = DecorTextures.white_1x1(_state)
		mist_sp.position = center
		mist_sp.scale = size_sc
		mist_sp.z_index = 2
		mist_sp.material = mist_mat
		world.add_child(mist_sp)
		_state.motion_mats.append(mist_mat)

	var ray_shader: Shader = DecorTextures.load_shader(_state, DecorPreset.SHADER_GOD_RAYS)
	if ray_shader != null:
		var ray_mat: ShaderMaterial = ShaderMaterial.new()
		ray_mat.shader = ray_shader
		ray_mat.set_shader_parameter("reduced_motion", red_val)
		if dist_info.has("tex"):
			ray_mat.set_shader_parameter("use_board_mask", 1.0)
			ray_mat.set_shader_parameter("board_dist_tex", dist_info["tex"])
			ray_mat.set_shader_parameter("mask_origin_world", dist_info["origin_world"])
			ray_mat.set_shader_parameter("mask_size_world", dist_info["size_world"])
		var ray_sp: Sprite2D = Sprite2D.new()
		ray_sp.name = "GodRaysOverlay"
		ray_sp.texture = DecorTextures.white_1x1(_state)
		ray_sp.position = center
		ray_sp.scale = size_sc
		ray_sp.z_index = 4
		ray_sp.material = ray_mat
		world.add_child(ray_sp)
		_state.motion_mats.append(ray_mat)


func build_dappled_light(
	world: Node2D,
	board_origin: Vector2i,
	board_size: Vector2i,
	preset: Dictionary,
	reduced_motion: bool,
	dist_info: Dictionary = {}
) -> void:
	var shader: Shader = DecorTextures.load_shader(_state, DecorPreset.SHADER_DAPPLED_LIGHT)
	if shader == null:
		return
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("sun_color", preset.get("sun_color", Color(1.0, 0.96, 0.84, 1.0)))
	mat.set_shader_parameter("shadow_color", preset.get("shadow_color", Color("#2A3328")))
	mat.set_shader_parameter("light_strength", float(preset.get("light_strength", 0.14)))
	mat.set_shader_parameter("shadow_strength", float(preset.get("shadow_strength", 0.12)))
	mat.set_shader_parameter("drift_speed", float(preset.get("drift_speed", 0.18)))
	mat.set_shader_parameter("pattern_mode", int(preset.get("pattern_mode", 0)))
	mat.set_shader_parameter("reduced_motion", 1.0 if reduced_motion else 0.0)
	if dist_info.has("tex"):
		mat.set_shader_parameter("use_board_mask", 1.0)
		mat.set_shader_parameter("board_dist_tex", dist_info["tex"])
		mat.set_shader_parameter("mask_origin_world", dist_info["origin_world"])
		mat.set_shader_parameter("mask_size_world", dist_info["size_world"])
		mat.set_shader_parameter("mask_fade_start", 0.08)
		mat.set_shader_parameter("mask_fade_end", 0.46)
	else:
		mat.set_shader_parameter("use_board_mask", 0.0)
	_state.dappled_mat = mat

	var board_px: Vector2 = Vector2(board_size) * float(GridMetrics.CELL_PX)
	var origin_px: Vector2 = Vector2(board_origin) * float(GridMetrics.CELL_PX)
	var margin: float = float(GridMetrics.CELL_PX) * 3.5

	var overlay: Sprite2D = Sprite2D.new()
	overlay.name = "DappledLightOverlay"
	overlay.texture = DecorTextures.white_1x1(_state)
	overlay.position = origin_px + board_px * 0.5
	overlay.scale = board_px + Vector2(margin * 2.0, margin * 2.0)
	overlay.z_index = 3
	overlay.material = mat
	world.add_child(overlay)


func build_act_grade_layer(level_root: Node, preset: Dictionary) -> void:
	var shader: Shader = DecorTextures.load_shader(_state, DecorPreset.SHADER_ACT_COLOR_GRADE)
	if shader == null:
		return
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("grade_tint", preset.get("grade_tint", Color(0.99, 1.01, 0.96, 1.0)))
	mat.set_shader_parameter("grade_strength", float(preset.get("grade_strength", 0.07)))
	mat.set_shader_parameter("vignette_color", preset.get("shadow_color", Color("#2A3328")))
	mat.set_shader_parameter("vignette_strength", float(preset.get("vignette_strength", 0.18)))
	mat.set_shader_parameter("vignette_softness", float(preset.get("vignette_softness", 0.55)))

	var layer: CanvasLayer = CanvasLayer.new()
	layer.name = "ActGradeLayer"
	layer.layer = 5

	var rect: ColorRect = ColorRect.new()
	rect.name = "GradeRect"
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.color = Color.WHITE
	rect.material = mat
	layer.add_child(rect)
	level_root.add_child(layer)


func apply_boil_materials(config: Dictionary, reduced_motion: bool) -> void:
	var red_val: float = 1.0 if reduced_motion else 0.0
	var goal_sway_mat: ShaderMaterial = config.get("goal_sway_mat") as ShaderMaterial
	if goal_sway_mat != null:
		goal_sway_mat.set_shader_parameter("boil_fps", 5.0)
		goal_sway_mat.set_shader_parameter("boil_amp_px", 0.85)
		goal_sway_mat.set_shader_parameter("reduced_motion", red_val)
		_state.motion_mats.append(goal_sway_mat)

	var mech_next_mat: ShaderMaterial = config.get("mech_next_mat") as ShaderMaterial
	if mech_next_mat != null:
		mech_next_mat.set_shader_parameter("boil_fps", 5.0)
		mech_next_mat.set_shader_parameter("boil_amp_px", 0.85)
		mech_next_mat.set_shader_parameter("reduced_motion", red_val)
		_state.motion_mats.append(mech_next_mat)

	var boil_shader: Shader = DecorTextures.load_shader(_state, DecorPreset.SHADER_LINE_BOIL)
	if boil_shader == null:
		return
	for raw_food: Variant in config.get("foods", []):
		var food_node: Node2D = raw_food as Node2D
		if food_node == null or not is_instance_valid(food_node):
			continue
		var sp: Sprite2D = food_node.get_node_or_null("Sprite2D") as Sprite2D
		if sp == null:
			continue
		var mat: ShaderMaterial = ShaderMaterial.new()
		mat.shader = boil_shader
		mat.set_shader_parameter("boil_fps", 5.0)
		mat.set_shader_parameter("boil_amp_px", 1.1)
		mat.set_shader_parameter("reduced_motion", red_val)
		sp.material = mat
		_state.motion_mats.append(mat)
