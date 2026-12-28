class_name BoardSemanticAnalyzer3D
extends RefCounted
## ============================================================================
## BoardSemanticAnalyzer3D — V3 Phase 4 逆向现实语义分析与连片障碍三原语退化
## ----------------------------------------------------------------------------
## 职责：
##   · 纯表现层分析（进关执行一次 < 3ms），零改动任何 C# 玩法规则与进化求解器；
##   · 六类空间语义解析：连片障碍拆解 / 格级上下文标签 / 现实朝向向量 / 主干流线与拓扑推断 /
##     外围延展接口 EdgePortals / 因果微景提示；
##   · 连片纯静态障碍三原语退化（严格排除所有承载机关、出生、终点、食物的保护格）：
##       原语 A（edge_eroded） ：贴棋盘外缘的连片障碍交由 OuterTerrain3D 向内咬合吞并；
##       原语 B（void_carved） ：居中大片障碍按子场景语法向下镂空为专属坑/潭/渊/管廊；
##       原语 C（massing_cells）：居中大片障碍向上生成水密隆起基座（0.55..0.85m）并抬高其上障碍。
## 不负责：
##   · 任何可走性、截断、生长或死局判定（规则唯一权威仍在 C# RuleState）。
## 对外入口：analyze / collect_protected_cells
## ============================================================================

const CARDINAL_DIRS: Array[Vector2i] = [
	Vector2i(0, -1), # N
	Vector2i(1, 0),  # E
	Vector2i(0, 1),  # S
	Vector2i(-1, 0), # W
]


## 汇总所有不可参与三原语退化的玩法保护格（花核 / 机关 B / 机关 A1 / 机关 C / 出生 / 终点 / 食物）。
static func collect_protected_cells(config: Dictionary) -> Dictionary:
	var protected: Dictionary = {}
	var spawn_c: Variant = config.get("spawn_cell", null)
	if spawn_c is Vector2i:
		protected[spawn_c as Vector2i] = true
	var goal_c: Variant = config.get("goal_cell", null)
	if goal_c is Vector2i:
		protected[goal_c as Vector2i] = true

	for key_name: String in ["food_cells", "mech_centers", "wilting_cells"]:
		for raw: Variant in config.get(key_name, []):
			if raw is Vector2i:
				protected[raw as Vector2i] = true

	for raw_pair: Variant in config.get("triggered_blooms", []):
		if raw_pair is Dictionary:
			var d: Dictionary = raw_pair
			for k: String in ["pad_cell", "target_cell"]:
				if d.has(k) and d[k] is Vector2i:
					protected[d[k] as Vector2i] = true
	for raw_prev: Variant in config.get("triggered_previews", []):
		if raw_prev is Array:
			for c: Variant in raw_prev:
				if c is Vector2i:
					protected[c as Vector2i] = true

	for raw_key: Variant in config.get("keys_data", []):
		if raw_key is Dictionary and raw_key.has("cell") and raw_key["cell"] is Vector2i:
			protected[raw_key["cell"] as Vector2i] = true
	for raw_door: Variant in config.get("doors_data", []):
		if raw_door is Dictionary and raw_door.has("cell") and raw_door["cell"] is Vector2i:
			protected[raw_door["cell"] as Vector2i] = true
	return protected


## 执行单次整盘语义解析与三原语分类；返回供 Board3DAssembler / OuterTerrain3D / HoleFracture3D / Props3DView 消费的结构化字典。
static func analyze(config: Dictionary, theme: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(config.get("floor_cells", []))
	var obstacle_cells: Array[Vector2i] = []
	obstacle_cells.assign(config.get("obstacle_cells", []))

	if floor_cells.is_empty():
		return _empty_result(floor_cells, obstacle_cells)

	var floor_set: Dictionary = {}
	var min_x: int = floor_cells[0].x
	var max_x: int = floor_cells[0].x
	var min_y: int = floor_cells[0].y
	var max_y: int = floor_cells[0].y
	for c: Vector2i in floor_cells:
		floor_set[c] = true
		min_x = mini(min_x, c.x); max_x = maxi(max_x, c.x)
		min_y = mini(min_y, c.y); max_y = maxi(max_y, c.y)

	var obs_set: Dictionary = {}
	for oc: Vector2i in obstacle_cells:
		if floor_set.has(oc):
			obs_set[oc] = true

	var protected_set := collect_protected_cells(config)
	var seed_salt: int = int(config.get("seed_salt", 1))
	var spawn_cell: Vector2i = config.get("spawn_cell", Vector2i(-9999, -9999))
	var goal_cell: Vector2i = config.get("goal_cell", Vector2i(-9999, -9999))
	var theme_id: String = str(theme.get("id", SceneTheme3D.THEME_FOREST_GLADE))
	var perspective: String = str(theme.get("perspective", "recessed"))
	var massing_h: float = float(theme.get("massing_height", 0.64))

	# 1. 识别原始外围虚空与已有内部镂空洞口（防原语 A 意外打通已有环岛中洞）
	var outer_void := _collect_outer_void(floor_set, min_x, max_x, min_y, max_y)
	var orig_holes: Dictionary = {}
	for hc: Vector2i in HoleFracture3D.collect_interior_hole_cells(floor_cells):
		orig_holes[hc] = true

	# 2. 提取可走主干流线（出生 → 终点最短路径）并推断拓扑结构
	var main_flow := _find_main_flow(floor_set, obs_set, spawn_cell, goal_cell)
	var main_flow_set: Dictionary = {}
	for fc: Vector2i in main_flow:
		main_flow_set[fc] = true
	var inferred_topo := _infer_topology(floor_set, obs_set, orig_holes)

	# 3. 提取未受保护的纯静态障碍连通分量，拆解几何形态并执行三原语退化
	var components := _extract_unprotected_components(obs_set, protected_set, outer_void, orig_holes)
	var edge_eroded_set: Dictionary = {}
	var void_carved_set: Dictionary = {}
	var massing_set: Dictionary = {} # Vector2i -> float (pedestal height)
	var board_center := Vector2(float(min_x + max_x) * 0.5, float(min_y + max_y) * 0.5)
	var walkable_count := maxi(floor_set.size() - obs_set.size(), 1)
	var allow_degradation: bool = bool(config.get("enable_degradation", true))

	if allow_degradation and floor_set.size() >= 16 and walkable_count >= 6:
		for comp: Dictionary in components:
			var cells: Array[Vector2i] = comp["cells"]
			var sz: int = cells.size()
			var touches_outer: bool = bool(comp["touches_outer"])
			var touches_orig_hole: bool = bool(comp["touches_orig_hole"])

			if touches_outer:
				# 原语 A（外围吞并）：防薄半岛误吃守卫 — 仅迭代剥离真正处于厚边/外角内凹的格子，
				# 绝不把伸入棋盘内部的 1 格宽薄隔离墙吃成 1m 深悬崖切进花海。
				if sz >= 2 and not touches_orig_hole:
					var eroded := _select_thick_edge_erosion(cells, floor_set, outer_void, orig_holes)
					for ec: Vector2i in eroded:
						edge_eroded_set[ec] = true
			else:
				# 居中大片障碍（≥ 3 格或含 2×2）：按子场景现实语法分流原语 B（镂空）vs 原语 C（隆起巨构）
				if sz >= 3 or bool(comp["has_2x2"]):
					var prim := _choose_interior_primitive(comp, theme_id, theme, board_center, seed_salt)
					if prim == "void":
						for c: Vector2i in cells:
							void_carved_set[c] = true
					elif prim == "massing":
						for c: Vector2i in cells:
							massing_set[c] = massing_h

	# 4. 生成退化后的渲染地板集、保留障碍集与跳过浮花格集
	var excluded_set: Dictionary = {}
	var render_floor_cells: Array[Vector2i] = []
	for c: Vector2i in floor_cells:
		if edge_eroded_set.has(c) or void_carved_set.has(c):
			excluded_set[c] = true
		else:
			render_floor_cells.append(c)

	# 兜底安全阀：绝不允许渲染地板过小
	if render_floor_cells.size() < walkable_count:
		edge_eroded_set.clear()
		void_carved_set.clear()
		excluded_set.clear()
		render_floor_cells = floor_cells.duplicate()

	var active_prop_obstacles: Array[Vector2i] = []
	for oc: Vector2i in obstacle_cells:
		if not excluded_set.has(oc):
			active_prop_obstacles.append(oc)

	var render_floor_set: Dictionary = {}
	for rc: Vector2i in render_floor_cells:
		render_floor_set[rc] = true

	var final_holes: Dictionary = {}
	for hc: Vector2i in HoleFracture3D.collect_interior_hole_cells(render_floor_cells):
		final_holes[hc] = true

	# 5. 计算格级上下文标签、现实朝向向量与外围接口 EdgePortals
	var cell_tags: Dictionary = {}
	var facing_dirs: Dictionary = {}
	var facing_yaws: Dictionary = {}
	for oc: Vector2i in active_prop_obstacles:
		var tags := _compute_cell_tags(oc, render_floor_set, obs_set, final_holes, perspective, main_flow_set)
		cell_tags[oc] = tags
		var fdir := _compute_facing_dir(oc, render_floor_set, obs_set, main_flow_set, board_center, theme_id)
		facing_dirs[oc] = fdir
		facing_yaws[oc] = _dir_to_yaw(fdir)

	var edge_portals := _detect_edge_portals(render_floor_set, obs_set, main_flow, spawn_cell, goal_cell)
	var build_ms := float(Time.get_ticks_usec() - t0) / 1000.0

	return {
		"render_floor_cells": render_floor_cells,
		"active_prop_obstacles": active_prop_obstacles,
		"edge_eroded_cells": _dict_keys_sorted(edge_eroded_set),
		"void_carved_cells": _dict_keys_sorted(void_carved_set),
		"massing_cells": massing_set,
		"excluded_flora_set": excluded_set,
		"protected_set": protected_set,
		"components": components,
		"cell_tags": cell_tags,
		"facing_dirs": facing_dirs,
		"facing_yaws": facing_yaws,
		"main_flow": main_flow,
		"inferred_topology": inferred_topo,
		"edge_portals": edge_portals,
		"analyze_ms": build_ms,
	}


static func _empty_result(floor_cells: Array[Vector2i], obstacle_cells: Array[Vector2i]) -> Dictionary:
	return {
		"render_floor_cells": floor_cells.duplicate(),
		"active_prop_obstacles": obstacle_cells.duplicate(),
		"edge_eroded_cells": [] as Array[Vector2i],
		"void_carved_cells": [] as Array[Vector2i],
		"massing_cells": {},
		"excluded_flora_set": {},
		"protected_set": {},
		"components": [],
		"cell_tags": {},
		"facing_dirs": {},
		"facing_yaws": {},
		"main_flow": [] as Array[Vector2i],
		"inferred_topology": "",
		"edge_portals": [],
		"analyze_ms": 0.0,
	}


static func _collect_outer_void(floor_set: Dictionary, min_x: int, max_x: int, min_y: int, max_y: int) -> Dictionary:
	var bx0 := min_x - 1; var bx1 := max_x + 1
	var by0 := min_y - 1; var by1 := max_y + 1
	var outer: Dictionary = {}
	var start := Vector2i(bx0, by0)
	var q: Array[Vector2i] = [start]
	outer[start] = true
	var head := 0
	while head < q.size():
		var cur := q[head]
		head += 1
		for d: Vector2i in CARDINAL_DIRS:
			var nxt := cur + d
			if nxt.x < bx0 or nxt.x > bx1 or nxt.y < by0 or nxt.y > by1:
				continue
			if outer.has(nxt) or floor_set.has(nxt):
				continue
			outer[nxt] = true
			q.append(nxt)
	return outer


static func _extract_unprotected_components(
	obs_set: Dictionary,
	protected_set: Dictionary,
	outer_void: Dictionary,
	orig_holes: Dictionary
) -> Array[Dictionary]:
	var visited: Dictionary = {}
	var comps: Array[Dictionary] = []
	var sorted_obs := _dict_keys_sorted(obs_set)
	for start: Vector2i in sorted_obs:
		if visited.has(start) or protected_set.has(start):
			continue
		var cells: Array[Vector2i] = []
		var q: Array[Vector2i] = [start]
		visited[start] = true
		var head := 0
		var touches_outer := false
		var touches_hole := false
		var c_min_x := start.x; var c_max_x := start.x
		var c_min_y := start.y; var c_max_y := start.y
		var comp_set: Dictionary = {}
		while head < q.size():
			var cur := q[head]
			head += 1
			cells.append(cur)
			comp_set[cur] = true
			c_min_x = mini(c_min_x, cur.x); c_max_x = maxi(c_max_x, cur.x)
			c_min_y = mini(c_min_y, cur.y); c_max_y = maxi(c_max_y, cur.y)
			for d: Vector2i in CARDINAL_DIRS:
				var nb := cur + d
				if outer_void.has(nb):
					touches_outer = true
				elif orig_holes.has(nb):
					touches_hole = true
				elif obs_set.has(nb) and not protected_set.has(nb) and not visited.has(nb):
					visited[nb] = true
					q.append(nb)

		var w := c_max_x - c_min_x + 1
		var h := c_max_y - c_min_y + 1
		var has_2x2 := false
		for p: Vector2i in cells:
			if comp_set.has(p + Vector2i(1, 0)) and comp_set.has(p + Vector2i(0, 1)) and comp_set.has(p + Vector2i(1, 1)):
				has_2x2 = true
				break
		var is_rect := (w * h == cells.size())
		var aspect := float(maxi(w, h)) / float(maxi(mini(w, h), 1))
		var shape := "pillar"
		if touches_outer:
			shape = "edge_block"
		elif has_2x2 or cells.size() >= 4:
			shape = "megablock" if (has_2x2 or aspect < 2.2) else "wall_strip"
		elif (w == 1 or h == 1) and cells.size() >= 3:
			shape = "wall_strip"
		elif cells.size() >= 3:
			shape = "corner"

		comps.append({
			"cells": cells,
			"size": cells.size(),
			"bounds": Rect2i(c_min_x, c_min_y, w, h),
			"center": Vector2(float(c_min_x + c_max_x) * 0.5, float(c_min_y + c_max_y) * 0.5),
			"has_2x2": has_2x2,
			"is_rect": is_rect,
			"aspect": aspect,
			"shape": shape,
			"touches_outer": touches_outer,
			"touches_orig_hole": touches_hole,
		})
	return comps


## 迭代剥离贴外缘的厚边/外角内凹格：只吃掉 4 邻域中至少有 2 个非地板格（外虚空或已剥离格）
## 且不紧邻既有内部洞口的格子，防止伸入棋盘内部的 1 格宽薄半岛墙被误吃成 1m 悬崖。
static func _select_thick_edge_erosion(
	cells: Array[Vector2i],
	floor_set: Dictionary,
	outer_void: Dictionary,
	orig_holes: Dictionary
) -> Array[Vector2i]:
	var remaining: Dictionary = {}
	for c: Vector2i in cells:
		remaining[c] = true
	var eroded_set: Dictionary = {}
	var changed := true
	while changed:
		changed = false
		var to_erode: Array[Vector2i] = []
		for c_v: Variant in remaining.keys():
			var c: Vector2i = c_v as Vector2i
			var non_floor_nbs := 0
			var touches_hole := false
			for d: Vector2i in CARDINAL_DIRS:
				var nb := c + d
				if orig_holes.has(nb):
					touches_hole = true
					break
				if not floor_set.has(nb) or outer_void.has(nb) or eroded_set.has(nb):
					non_floor_nbs += 1
			if not touches_hole and non_floor_nbs >= 2:
				to_erode.append(c)
		if not to_erode.is_empty():
			changed = true
			for ec: Vector2i in to_erode:
				remaining.erase(ec)
				eroded_set[ec] = true
	return _dict_keys_sorted(eroded_set)


static func _choose_interior_primitive(
	comp: Dictionary,
	theme_id: String,
	theme: Dictionary,
	board_center: Vector2,
	seed_salt: int
) -> String:
	var b: Rect2i = comp["bounds"]
	var sz: int = int(comp["size"])
	var is_rect: bool = bool(comp["is_rect"])
	var has_2x2: bool = bool(comp["has_2x2"])
	var aspect: float = float(comp["aspect"])
	var h := DecorPreset.hash_01(b.position.x * 19 + sz, b.position.y * 23 + b.size.x, seed_salt ^ 0x4A1D)

	match theme_id:
		SceneTheme3D.THEME_FOREST_GLADE:
			return "void" if (not has_2x2 and sz >= 3 and h < 0.24) else "massing"
		SceneTheme3D.THEME_FOREST_CREEK:
			return "massing" if (has_2x2 and sz <= 4 and h < 0.36) else "void"
		SceneTheme3D.THEME_OVERPASS_DECK:
			return "massing" if (sz <= 3 and not has_2x2 and h < 0.25) else "void"
		SceneTheme3D.THEME_CITY_STREET:
			# 废弃街区绝不悬空挖无底洞：主选红砖街心花坛绿岛（massing），极少数浅管井
			return "void" if (not has_2x2 and sz == 3 and h < 0.14) else "massing"
		SceneTheme3D.THEME_SUNKEN_METRO:
			if is_rect and has_2x2 and sz <= 4:
				return "massing"
			return "void" if (sz >= 4 or aspect >= 2.0) else "massing"
		SceneTheme3D.THEME_GLASS_CONSERVATORY:
			return "void" if (sz >= 4 and h < 0.30) else "massing"
		SceneTheme3D.THEME_ARCHIVE_HALL:
			if is_rect and has_2x2 and sz <= 4:
				return "massing"
			return "void" if (sz >= 5 or aspect >= 2.2) else "massing"
		SceneTheme3D.THEME_CORE_SANCTUARY:
			var c_pos: Vector2 = comp["center"]
			var near_axis := absf(c_pos.x - board_center.x) <= 1.2
			if is_rect and has_2x2 and sz <= 4 and near_axis:
				return "massing"
			return "void"
		_:
			return str(theme.get("center_primitive", "massing"))


static func _find_main_flow(
	floor_set: Dictionary,
	obs_set: Dictionary,
	spawn_cell: Vector2i,
	goal_cell: Vector2i
) -> Array[Vector2i]:
	var path: Array[Vector2i] = []
	if not floor_set.has(spawn_cell) or not floor_set.has(goal_cell):
		return path
	var prev: Dictionary = {spawn_cell: spawn_cell}
	var q: Array[Vector2i] = [spawn_cell]
	var head := 0
	var found := false
	while head < q.size():
		var cur := q[head]
		head += 1
		if cur == goal_cell:
			found = true
			break
		for d: Vector2i in CARDINAL_DIRS:
			var nxt := cur + d
			if prev.has(nxt) or not floor_set.has(nxt) or obs_set.has(nxt):
				continue
			prev[nxt] = cur
			q.append(nxt)
	if not found:
		return path
	var node := goal_cell
	while true:
		path.append(node)
		if node == spawn_cell:
			break
		node = prev[node] as Vector2i
	path.reverse()
	return path


static func _infer_topology(floor_set: Dictionary, obs_set: Dictionary, orig_holes: Dictionary) -> String:
	if orig_holes.size() >= 3:
		return "ring_island"
	var walkable_total := 0
	var narrow_count := 0
	for c_v: Variant in floor_set.keys():
		var c: Vector2i = c_v as Vector2i
		if obs_set.has(c):
			continue
		walkable_total += 1
		var deg := 0
		for d: Vector2i in CARDINAL_DIRS:
			var nb := c + d
			if floor_set.has(nb) and not obs_set.has(nb):
				deg += 1
		if deg <= 2:
			narrow_count += 1
	if walkable_total <= 0:
		return "cluster_pillar"
	var narrow_ratio := float(narrow_count) / float(walkable_total)
	if narrow_ratio >= 0.45:
		return "pocket_corridor"
	if narrow_ratio >= 0.25:
		return "twin_chamber"
	return "cluster_pillar"


static func _compute_cell_tags(
	c: Vector2i,
	render_floor_set: Dictionary,
	obs_set: Dictionary,
	final_holes: Dictionary,
	perspective: String,
	main_flow_set: Dictionary
) -> Array[String]:
	var tags: Array[String] = []
	var north_out := not render_floor_set.has(c + Vector2i(0, -1))
	var south_out := not render_floor_set.has(c + Vector2i(0, 1))
	var west_out := not render_floor_set.has(c + Vector2i(-1, 0))
	var east_out := not render_floor_set.has(c + Vector2i(1, 0))

	if north_out and not final_holes.has(c + Vector2i(0, -1)):
		tags.append("near_cliff" if perspective == "elevated" else "near_north_wall")
	if (west_out and not final_holes.has(c + Vector2i(-1, 0))) or (east_out and not final_holes.has(c + Vector2i(1, 0))) or (south_out and not final_holes.has(c + Vector2i(0, 1))):
		tags.append("near_cliff" if perspective == "elevated" else "near_side_wall")

	var near_hole := false
	var near_flow := false
	var walk_nbs := 0
	for d: Vector2i in CARDINAL_DIRS:
		var nb := c + d
		if final_holes.has(nb):
			near_hole = true
		if main_flow_set.has(nb):
			near_flow = true
		if render_floor_set.has(nb) and not obs_set.has(nb):
			walk_nbs += 1
	if near_hole:
		tags.append("near_hole")
	if near_flow:
		tags.append("near_main_flow")
	if walk_nbs == 2 and (
		(render_floor_set.has(c + Vector2i(1, 0)) and not obs_set.has(c + Vector2i(1, 0)) and render_floor_set.has(c + Vector2i(-1, 0)) and not obs_set.has(c + Vector2i(-1, 0)))
		or (render_floor_set.has(c + Vector2i(0, 1)) and not obs_set.has(c + Vector2i(0, 1)) and render_floor_set.has(c + Vector2i(0, -1)) and not obs_set.has(c + Vector2i(0, -1)))
	):
		tags.append("chokepoint")
	elif walk_nbs >= 3:
		tags.append("open_plaza")
	return tags


## 计算现实朝向向量：优先面向主干流线 / 可走通道，背靠外墙或障碍；圣殿模式向中轴对称收束。
static func _compute_facing_dir(
	c: Vector2i,
	render_floor_set: Dictionary,
	obs_set: Dictionary,
	main_flow_set: Dictionary,
	board_center: Vector2,
	theme_id: String
) -> Vector2i:
	if theme_id == SceneTheme3D.THEME_CORE_SANCTUARY:
		var dx := board_center.x - float(c.x)
		if absf(dx) > 0.6:
			return Vector2i(1, 0) if dx > 0.0 else Vector2i(-1, 0)

	var best_dir := Vector2i(0, 1)
	var best_score := -999
	for d: Vector2i in CARDINAL_DIRS:
		var front := c + d
		var back := c - d
		var score := 0
		if render_floor_set.has(front) and not obs_set.has(front):
			score += 4
			if main_flow_set.has(front):
				score += 3
		elif not render_floor_set.has(front):
			score -= 3
		if not render_floor_set.has(back) or obs_set.has(back):
			score += 2
		# 略微偏好朝南/朝东，提升 48° 俯视镜头下的正面可读性
		if d == Vector2i(0, 1):
			score += 1
		if score > best_score:
			best_score = score
			best_dir = d
	return best_dir


static func _dir_to_yaw(d: Vector2i) -> float:
	if d == Vector2i(0, 1):
		return 0.0
	if d == Vector2i(1, 0):
		return PI * 0.5
	if d == Vector2i(0, -1):
		return PI
	return -PI * 0.5


static func _detect_edge_portals(
	render_floor_set: Dictionary,
	obs_set: Dictionary,
	main_flow: Array[Vector2i],
	spawn_cell: Vector2i,
	goal_cell: Vector2i
) -> Array[Dictionary]:
	var portals: Array[Dictionary] = []
	var used_dirs: Dictionary = {}
	var candidates: Array[Vector2i] = []
	if render_floor_set.has(spawn_cell):
		candidates.append(spawn_cell)
	if render_floor_set.has(goal_cell):
		candidates.append(goal_cell)
	for fc: Vector2i in main_flow:
		candidates.append(fc)

	for c: Vector2i in candidates:
		if obs_set.has(c):
			continue
		for d: Vector2i in CARDINAL_DIRS:
			var out_c := c + d
			if render_floor_set.has(out_c):
				continue
			var key := "%d,%d" % [d.x, d.y]
			if used_dirs.has(key):
				continue
			used_dirs[key] = true
			portals.append({
				"cell": c,
				"outer_cell": out_c,
				"dir": d,
				"kind": "spawn" if c == spawn_cell else ("goal" if c == goal_cell else "corridor"),
			})
			if portals.size() >= 4:
				return portals
	return portals


static func _dict_keys_sorted(dict: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for k: Variant in dict.keys():
		out.append(k as Vector2i)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.y < b.y if a.y != b.y else a.x < b.x
	)
	return out
