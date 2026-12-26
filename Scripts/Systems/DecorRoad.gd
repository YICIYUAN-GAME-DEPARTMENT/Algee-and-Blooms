class_name DecorRoad
extends RefCounted
## ============================================================================
## DecorRoad — 第 2 幕中心线引导宽马路、自动倒圆角与地表分区工具（纯表现层）
## ----------------------------------------------------------------------------
## 职责：
##   1. 从可选 Path2D（World/RoadCenterline）或关卡棋盘与装饰种子生成中心线控制点；
##   2. 对折线拐角执行切线圆弧自动倒圆角（最小转弯半径 ≥ 1.6×(半宽+路肩宽)），
##      并采样为 ≤24 点的折线与累计弧长数组（直接供 BoardWatercolor.gdshader 使用）；
##   3. 按 (弧长 s, 距离 d) 为每格计算地表分区（asphalt / curb / sidewalk）；
##   4. 构建桥面顶面遮罩（deck_top_mask），在南缘断桥截面（bottom 24px）自动截断。
## 不负责：节点创建、Shader 绑定、障碍摆放或任何玩法规则判定。
## ============================================================================

const MAX_POLYLINE_POINTS: int = 24
const DECK_MASK_SUB: int = 8
const SOUTH_CLIFF_SUB_ROWS: int = 2  # bottom 2/8 cell = 24px south concrete cliff & rebar


func build_road_layout(
	world: Node2D,
	ground: TileMapLayer,
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	board_origin: Vector2i,
	board_size: Vector2i,
	preset: Dictionary,
	seed_salt: int,
	special_rules: Dictionary = {}
) -> Dictionary:
	if not bool(preset.get("road_enabled", false)):
		return {}
	if floor_set.is_empty():
		return {}

	var lane_count: int = 2
	if special_rules.has("road_lane_count"):
		lane_count = 4 if int(special_rules["road_lane_count"]) >= 4 else 2
	elif str(preset.get("road_lane_count_mode", "")) == "seed_random":
		var minor_cells: int = mini(board_size.x, board_size.y)
		if minor_cells < 6:
			lane_count = 2
		else:
			var r_lane: float = DecorPreset.hash_01(board_origin.x + 17, board_origin.y + 31, seed_salt ^ 0x4A2E7109)
			lane_count = 4 if r_lane < 0.42 else 2
	else:
		lane_count = 4 if int(preset.get("road_lane_count", 2)) >= 4 else 2

	var lane_width_px: float = 144.0
	if special_rules.has("road_lane_width_px"):
		lane_width_px = maxf(64.0, float(special_rules["road_lane_width_px"]))
	elif lane_count >= 4:
		lane_width_px = maxf(64.0, float(preset.get("road_lane_width_4lane_px", 128.0)))
	else:
		lane_width_px = maxf(64.0, float(preset.get("road_lane_width_2lane_px", preset.get("road_lane_width_px", 144.0))))

	var curb_width_px: float = maxf(8.0, float(preset.get("road_curb_width_px", 20.0)))
	var half_width_px: float = float(lane_count) * 0.5 * lane_width_px
	var min_radius: float = 1.6 * (half_width_px + curb_width_px)

	var shape_mode: String = str(special_rules.get("road_shape", ""))
	var control_pts_world: Array[Vector2] = _extract_path2d_world_points(world)
	if control_pts_world.size() >= 2:
		shape_mode = "path2d"
	else:
		if shape_mode.is_empty():
			var r_shape: float = DecorPreset.hash_01(board_origin.x, board_origin.y, seed_salt ^ 0x51A7E201)
			if r_shape < 0.38:
				shape_mode = "straight"
			elif r_shape < 0.74:
				shape_mode = "gentle_curve"
			else:
				shape_mode = "fillet_bend"
		var local_pts: Array[Vector2] = _generate_control_points_local(
			board_origin, board_size, seed_salt, shape_mode, lane_count
		)
		control_pts_world.clear()
		for lp: Vector2 in local_pts:
			control_pts_world.append(ground.to_global(lp))

	var pts: PackedVector2Array = fillet_polyline(control_pts_world, min_radius, 6)
	if pts.size() < 2:
		return {}
	var arc_s: PackedFloat32Array = compute_arc_lengths(pts)

	var zones: Dictionary = classify_cell_zones(
		floor_set, obstacle_set, ground, pts, arc_s, half_width_px, curb_width_px
	)

	var deck_mask_tex: ImageTexture = build_deck_top_mask(floor_set, board_origin, board_size)
	var mask_origin_local: Vector2 = Vector2(board_origin - Vector2i.ONE) * float(GridMetrics.CELL_PX)
	var mask_size_local: Vector2 = Vector2(board_size + Vector2i(2, 2)) * float(GridMetrics.CELL_PX)

	return {
		"enabled": true,
		"points": pts,
		"arc_lengths": arc_s,
		"lane_count": lane_count,
		"lane_width_px": lane_width_px,
		"half_width_px": half_width_px,
		"curb_width_px": curb_width_px,
		"shape": shape_mode,
		"surface_zones": zones,
		"deck_mask_tex": deck_mask_tex,
		"mask_origin_world": ground.to_global(mask_origin_local),
		"mask_size_world": mask_size_local * ground.global_scale.abs(),
	}


static func _extract_path2d_world_points(world: Node2D) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if world == null:
		return out
	var path_node: Path2D = world.get_node_or_null("RoadCenterline") as Path2D
	if path_node == null or path_node.curve == null:
		return out
	var curve: Curve2D = path_node.curve
	var pt_count: int = curve.point_count
	if pt_count < 2:
		return out
	var baked: PackedVector2Array = curve.get_baked_points()
	if baked.size() >= 2:
		var step: float = maxf(1.0, float(baked.size() - 1) / float(MAX_POLYLINE_POINTS - 1))
		var count: int = mini(MAX_POLYLINE_POINTS, baked.size())
		for i: int in range(count):
			var idx: int = mini(baked.size() - 1, int(round(float(i) * step)))
			out.append(path_node.to_global(baked[idx]))
		if out.size() >= 2:
			out[out.size() - 1] = path_node.to_global(baked[baked.size() - 1])
		return out
	for i: int in range(pt_count):
		out.append(path_node.to_global(curve.get_point_position(i)))
	return out


static func _generate_control_points_local(
	board_origin: Vector2i,
	board_size: Vector2i,
	seed_salt: int,
	shape_mode: String,
	lane_count: int
) -> Array[Vector2]:
	var cell_px: float = float(GridMetrics.CELL_PX)
	var min_px: Vector2 = Vector2(board_origin) * cell_px
	var size_px: Vector2 = Vector2(maxi(1, board_size.x), maxi(1, board_size.y)) * cell_px
	var center_px: Vector2 = min_px + size_px * 0.5
	var horiz: bool = board_size.x >= board_size.y
	var major_len: float = size_px.x if horiz else size_px.y
	var minor_len: float = size_px.y if horiz else size_px.x
	var pad: float = cell_px * 3.5

	var dir: Vector2 = Vector2.RIGHT if horiz else Vector2.DOWN
	var perp: Vector2 = Vector2.DOWN if horiz else Vector2.RIGHT

	# 适度偏心，确保常规棋盘同时能看到柏油主路、路沿石与方砖人行道
	var lat_sign: float = 1.0 if DecorPreset.hash_01(board_size.x, board_size.y, seed_salt ^ 0x10293847) > 0.5 else -1.0
	var max_shift: float = maxf(cell_px * 0.45, minf(minor_len * 0.18, cell_px * (1.2 if lane_count <= 2 else 0.75)))
	var lat_mag: float = lerpf(cell_px * 0.4, max_shift, DecorPreset.hash_01(board_origin.x, board_size.y, seed_salt ^ 0x71E2D3C4))
	var lat_offset: float = lat_sign * lat_mag
	if shape_mode == "gentle_curve" or shape_mode == "fillet_bend":
		lat_offset *= 0.45

	var base_c: Vector2 = center_px + perp * lat_offset
	var half_span: float = major_len * 0.5 + pad
	var pts: Array[Vector2] = []

	if shape_mode == "straight":
		var tilt_norm: float = DecorPreset.hash_01(board_origin.y, board_size.x, seed_salt ^ 0x99887766) * 2.0 - 1.0
		var tilt_angle: float = deg_to_rad(tilt_norm * 7.0)
		var tilt_dir: Vector2 = dir.rotated(tilt_angle)
		pts.append(base_c - tilt_dir * half_span)
		pts.append(base_c + tilt_dir * half_span)
	elif shape_mode == "gentle_curve":
		var curve_sign: float = -lat_sign
		var arc_amp: float = clampf(minor_len * 0.24, cell_px * 1.15, cell_px * 2.0)
		pts.append(base_c - dir * half_span + perp * (curve_sign * arc_amp * 0.55))
		pts.append(base_c - perp * (curve_sign * arc_amp * 0.65))
		pts.append(base_c + dir * half_span + perp * (curve_sign * arc_amp * 0.55))
	else:
		# "fillet_bend": 4 控制点缓折偏移（自动倒圆角后成为平滑高架 S 弯）
		var bend_sign: float = -lat_sign
		var bend_amp: float = clampf(minor_len * 0.22, cell_px * 1.0, cell_px * 1.75)
		var shift_x: float = major_len * 0.22
		pts.append(base_c - dir * half_span - perp * (bend_sign * bend_amp))
		pts.append(base_c - dir * shift_x - perp * (bend_sign * bend_amp))
		pts.append(base_c + dir * shift_x + perp * (bend_sign * bend_amp))
		pts.append(base_c + dir * half_span + perp * (bend_sign * bend_amp))

	return pts


## 对折线每个内部拐角执行切线圆弧自动倒圆角，保证不翻折、不自交且点数 ≤ MAX_POLYLINE_POINTS
static func fillet_polyline(control_pts: Array[Vector2], min_radius: float, arc_steps: int = 6) -> PackedVector2Array:
	var n: int = control_pts.size()
	var out: PackedVector2Array = PackedVector2Array()
	if n == 0:
		return out
	if n == 1:
		out.append(control_pts[0])
		return out
	if n == 2:
		out.append(control_pts[0])
		out.append(control_pts[1])
		return out

	var steps: int = clampi(arc_steps, 2, 8)
	var dense: Array[Vector2] = [control_pts[0]]

	for i: int in range(1, n - 1):
		var p_prev: Vector2 = control_pts[i - 1]
		var p_curr: Vector2 = control_pts[i]
		var p_next: Vector2 = control_pts[i + 1]
		var v_in: Vector2 = p_curr - p_prev
		var v_out: Vector2 = p_next - p_curr
		var len_in: float = v_in.length()
		var len_out: float = v_out.length()
		if len_in < 1.0 or len_out < 1.0:
			continue
		var d_in: Vector2 = v_in / len_in
		var d_out: Vector2 = v_out / len_out
		var cos_turn: float = clampf(d_in.dot(d_out), -0.9999, 0.9999)
		var turn_angle: float = acos(cos_turn)
		if turn_angle < 0.04:
			dense.append(p_curr)
			continue

		var interior_half: float = (PI - turn_angle) * 0.5
		var tan_half: float = maxf(0.05, tan(interior_half))
		var max_trim: float = 0.45 * minf(len_in, len_out)
		var desired_trim: float = maxf(8.0, min_radius) / tan_half
		var trim: float = minf(desired_trim, max_trim)
		var eff_radius: float = trim * tan_half

		var t_start: Vector2 = p_curr - d_in * trim
		var t_end: Vector2 = p_curr + d_out * trim

		var cross_z: float = d_in.x * d_out.y - d_in.y * d_out.x
		var side_sign: float = 1.0 if cross_z >= 0.0 else -1.0
		var n_in: Vector2 = Vector2(-d_in.y, d_in.x) * side_sign
		var center: Vector2 = t_start + n_in * eff_radius

		var ang_start: float = (t_start - center).angle()
		var ang_end: float = (t_end - center).angle()
		var delta_ang: float = wrapf(ang_end - ang_start, -PI, PI)

		for s_idx: int in range(steps + 1):
			var frac: float = float(s_idx) / float(steps)
			var ang: float = ang_start + delta_ang * frac
			dense.append(center + Vector2(cos(ang), sin(ang)) * eff_radius)

	dense.append(control_pts[n - 1])

	# 去除重复过近点
	var cleaned: Array[Vector2] = [dense[0]]
	for i: int in range(1, dense.size()):
		if dense[i].distance_to(cleaned[cleaned.size() - 1]) > 1.0:
			cleaned.append(dense[i])
	if cleaned.size() < 2:
		cleaned.append(control_pts[n - 1])

	# 若超过 Shader 最大点数，等距抽稀并保留首尾端点
	if cleaned.size() <= MAX_POLYLINE_POINTS:
		for p: Vector2 in cleaned:
			out.append(p)
		return out

	for i: int in range(MAX_POLYLINE_POINTS):
		var idx: int = int(round(float(i) * float(cleaned.size() - 1) / float(MAX_POLYLINE_POINTS - 1)))
		out.append(cleaned[clampi(idx, 0, cleaned.size() - 1)])
	return out


static func compute_arc_lengths(pts: PackedVector2Array) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	if pts.is_empty():
		return out
	out.resize(pts.size())
	out[0] = 0.0
	for i: int in range(1, pts.size()):
		out[i] = out[i - 1] + pts[i - 1].distance_to(pts[i])
	return out


static func distance_to_polyline(p: Vector2, pts: PackedVector2Array, arc_s: PackedFloat32Array) -> Dictionary:
	var best_d2: float = 1e20
	var best_s: float = 0.0
	var best_sign: float = 1.0
	for i: int in range(pts.size() - 1):
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		var ab: Vector2 = b - a
		var ab2: float = ab.length_squared()
		var t: float = clampf((p - a).dot(ab) / maxf(ab2, 0.0001), 0.0, 1.0)
		var closest: Vector2 = a + ab * t
		var diff: Vector2 = p - closest
		var d2: float = diff.length_squared()
		if d2 < best_d2:
			best_d2 = d2
			var seg_len: float = sqrt(maxf(ab2, 0.0001))
			best_s = arc_s[i] + t * seg_len
			var cross_z: float = ab.x * diff.y - ab.y * diff.x
			best_sign = 1.0 if cross_z >= 0.0 else -1.0
	return {"dist": sqrt(best_d2), "s": best_s, "sign": best_sign}


static func classify_cell_zones(
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	ground: TileMapLayer,
	pts: PackedVector2Array,
	arc_s: PackedFloat32Array,
	half_width_px: float,
	curb_width_px: float
) -> Dictionary:
	var zones: Dictionary = {}
	var asphalt_lim: float = half_width_px - 12.0
	var curb_lim: float = half_width_px + curb_width_px + 18.0
	var all_cells: Dictionary = {}
	for k: Variant in floor_set.keys():
		all_cells[k as Vector2i] = true
	for k: Variant in obstacle_set.keys():
		all_cells[k as Vector2i] = true
	for k: Variant in all_cells.keys():
		var c: Vector2i = k as Vector2i
		var p: Vector2 = ground.to_global(GridMetrics.cell_center(c))
		var info: Dictionary = distance_to_polyline(p, pts, arc_s)
		var d: float = float(info["dist"])
		if d <= asphalt_lim:
			zones[c] = "asphalt"
		elif d <= curb_lim:
			zones[c] = "curb"
		else:
			zones[c] = "sidewalk"
	return zones


## 桥面顶面遮罩：底行 24px（south cliff & rebar）置 0，其余地板顶面置 1，防止柏油与路沿石溢出至桥侧断面
static func build_deck_top_mask(floor_set: Dictionary, board_origin: Vector2i, board_size: Vector2i) -> ImageTexture:
	var w_cells: int = maxi(3, board_size.x + 2)
	var h_cells: int = maxi(3, board_size.y + 2)
	var ox: int = board_origin.x - 1
	var oy: int = board_origin.y - 1
	var tw: int = w_cells * DECK_MASK_SUB
	var th: int = h_cells * DECK_MASK_SUB
	var img: Image = Image.create(tw, th, false, Image.FORMAT_R8)
	img.fill(Color(0.0, 0.0, 0.0, 1.0))

	for gy: int in range(h_cells):
		for gx: int in range(w_cells):
			var c: Vector2i = Vector2i(ox + gx, oy + gy)
			if not floor_set.has(c):
				continue
			var south_exposed: bool = not floor_set.has(c + Vector2i.DOWN)
			var max_sy: int = (DECK_MASK_SUB - SOUTH_CLIFF_SUB_ROWS) if south_exposed else DECK_MASK_SUB
			var px0: int = gx * DECK_MASK_SUB
			var py0: int = gy * DECK_MASK_SUB
			for sy: int in range(max_sy):
				for sx: int in range(DECK_MASK_SUB):
					img.set_pixel(px0 + sx, py0 + sy, Color(1.0, 1.0, 1.0, 1.0))

	# 1 次极轻 3-tap 柔化（仅 1 sub-pixel 过渡，保持硬边缘利落但无像素锯齿）
	var raw: PackedFloat32Array = PackedFloat32Array()
	raw.resize(tw * th)
	for py: int in range(th):
		var row_off: int = py * tw
		for px: int in range(tw):
			var acc: float = 0.0
			for ky: int in range(-1, 2):
				var sy: int = clampi(py + ky, 0, th - 1)
				var wy: float = 2.0 if ky == 0 else 1.0
				for kx: int in range(-1, 2):
					var sx: int = clampi(px + kx, 0, tw - 1)
					var wx: float = 2.0 if kx == 0 else 1.0
					acc += img.get_pixel(sx, sy).r * wx * wy
			raw[row_off + px] = acc / 16.0

	var out_img: Image = Image.create(tw, th, false, Image.FORMAT_R8)
	for py: int in range(th):
		var row_off: int = py * tw
		for px: int in range(tw):
			var v: float = clampf(raw[row_off + px], 0.0, 1.0)
			out_img.set_pixel(px, py, Color(v, v, v, 1.0))

	return ImageTexture.create_from_image(out_img)
