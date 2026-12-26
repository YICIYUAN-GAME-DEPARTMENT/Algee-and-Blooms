class_name DecorProps
extends RefCounted
## ============================================================================
## DecorProps — Layer 4 ObstacleProps：多格覆盖栈匹配、稀有度令牌桶、占位、遮挡虚化
## ----------------------------------------------------------------------------
## 职责：
##   1. 2x2 -> L 型 -> 3x1 -> 2x1 -> 1x2 -> 1x1 有序规则多格覆盖栈 + 4 级稀有度令牌桶 + 2D 最小排斥间距；
##   2. ObstacleProps 节点装配（Y-Sort、接触投影、树冠包围盒与北侧遮挡登记）与遮挡平滑虚化；
##   3. 规则 id / 贴图 / 占位等纯静态工具（通用邻接判定在 DecorPreset）。
## 由 LevelDecorator 组合调用，共享 DecorState 的快照与缓存；不负责地表贴花、外缘与全局氛围层。
## ============================================================================

var _state: DecorState


func _init(state: DecorState) -> void:
	_state = state

## 有序规则多格覆盖栈 + 4 级稀有度灵活令牌桶冷却 + 2D 最小排斥间距 + 确定性乱序扫描。
func match_obstacle_props(
	obstacle_cells: Array,
	seed_salt: int,
	act_id: int = 1,
	protected_beacons: Dictionary = {},
	special_rules: Dictionary = {},
	mech_center_set: Dictionary = {},
	surface_zones: Dictionary = {}
) -> Array[Dictionary]:
	var low_props_only: bool = bool(special_rules.get("low_props_only", false))
	var preset: Dictionary = DecorPreset.get_act_preset(act_id)
	var specs: Array = preset.get("prop_specs", [])
	var spec_2x2: Dictionary = _find_prop_spec(specs, Vector2i(2, 2), "prop_2x2")
	var spec_2x1: Dictionary = _find_prop_spec(specs, Vector2i(2, 1), "prop_2x1")
	var spec_1x1_fallback: Dictionary = _find_prop_spec(specs, Vector2i(1, 1), "prop_1x1")
	var pool_l: Array = _filter_existing_specs(preset.get("prop_pool_l", []))
	var pool_3x1: Array = _filter_existing_specs(preset.get("prop_pool_3x1", []))
	var pool_2x1: Array = _filter_existing_specs(preset.get("prop_pool_2x1", []))
	var pool_1x2: Array = _filter_existing_specs(preset.get("prop_pool_1x2", []))
	var pool_tall_1x1: Array = _filter_existing_specs(preset.get("prop_tall_1x1", []))
	var pool_1x1: Array = preset.get("prop_pool_1x1", [])
	var landmark_1x1: Dictionary = preset.get("prop_landmark_1x1", {})

	var obs_set: Dictionary = {}
	var sorted_cells: Array[Vector2i] = []
	for raw: Variant in obstacle_cells:
		var c: Vector2i = raw as Vector2i
		if not obs_set.has(c):
			obs_set[c] = true
			sorted_cells.append(c)
	sorted_cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)

	var occupied: Dictionary = {}
	var results: Array[Dictionary] = []
	var has_2x2_tex: bool = _spec_tex_exists(spec_2x2)

	# 灵活令牌桶全局状态（100% 确定性纯局部变量，按占地格数累加全局积分）
	var bucket_state: Dictionary = {
		"total_score": 0.0,
		"last_score": {},
		"placed_positions": {},
		"placed_count": {},
	}

	# Pass 1: 满底 2x2 盘根巨石阵（冷却未满时自动让位给更小形态）
	if has_2x2_tex:
		var pool_2x2: Array = [spec_2x2]
		for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x1001):
			var fp: Array[Vector2i] = [c, c + Vector2i(1, 0), c + Vector2i(0, 1), c + Vector2i(1, 1)]
			if _footprint_hits_set(fp, mech_center_set):
				continue
			if not _can_place_footprint(fp, obs_set, occupied):
				continue
			var center_v := Vector2(c) + Vector2(0.5, 0.5)
			var z_2x2: String = _resolve_footprint_zone(fp, surface_zones)
			var zpool_2x2: Array = _filter_pool_by_zone(pool_2x2, z_2x2, false)
			if zpool_2x2.is_empty():
				continue
			var chosen_2x2: Dictionary = _pick_prop_token_bucket(zpool_2x2, center_v, bucket_state, seed_salt ^ 0x1100, true)
			if chosen_2x2.is_empty():
				continue
			_mark_occupied(fp, occupied)
			_commit_prop_bucket(chosen_2x2, center_v, fp.size(), bucket_state)
			results.append({
				"size": Vector2i(2, 2),
				"origin_cell": c,
				"rule_id": str(chosen_2x2.get("id", "prop_2x2")),
				"tier": int(chosen_2x2.get("tier", 3)),
				"tex": str(chosen_2x2.get("tex", "")),
				"overhang_px": clampf(float(chosen_2x2.get("overhang_px", 20.0)), 16.0, 140.0),
				"flip_h": DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x1111) > 0.5,
				"scale_var": 0.98 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x1122) * 0.06,
				"jitter": Vector2((DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x1133) - 0.5) * 4.0, 0.0),
				"footprint": fp,
			})

	# Pass 2: L 型 3 格拐角（BL / BR，保持顶光一致仅做 flip_h）
	if not pool_l.is_empty():
		for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x1401):
			var fp_bl: Array[Vector2i] = [c, c + Vector2i(0, 1), c + Vector2i(1, 1)]
			var fp_br: Array[Vector2i] = [c + Vector2i(1, 0), c + Vector2i(0, 1), c + Vector2i(1, 1)]
			var matched_fp: Array[Vector2i] = []
			var flip_l: bool = false
			if _can_place_footprint(fp_bl, obs_set, occupied) and not obs_set.has(c + Vector2i(1, 0)) and not _footprint_hits_set(fp_bl, mech_center_set):
				matched_fp = fp_bl
				flip_l = false
			elif _can_place_footprint(fp_br, obs_set, occupied) and not obs_set.has(c) and not _footprint_hits_set(fp_br, mech_center_set):
				matched_fp = fp_br
				flip_l = true
			if matched_fp.is_empty():
				continue
			var center_l := Vector2(c) + Vector2(0.5, 0.5)
			var z_l: String = _resolve_footprint_zone(matched_fp, surface_zones)
			var zpool_l: Array = _filter_pool_by_zone(pool_l, z_l, false)
			if zpool_l.is_empty():
				continue
			var chosen_l: Dictionary = _pick_prop_token_bucket(zpool_l, center_l, bucket_state, seed_salt ^ 0x1500, true)
			if chosen_l.is_empty():
				continue
			_mark_occupied(matched_fp, occupied)
			_commit_prop_bucket(chosen_l, center_l, matched_fp.size(), bucket_state)
			results.append({
				"size": Vector2i(2, 2),
				"origin_cell": c,
				"rule_id": str(chosen_l.get("id", "prop_l")),
				"tier": int(chosen_l.get("tier", 2)),
				"tex": str(chosen_l.get("tex", "")),
				"overhang_px": clampf(float(chosen_l.get("overhang_px", 20.0)), 16.0, 140.0),
				"flip_h": flip_l,
				"scale_var": 0.98 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x1515) * 0.05,
				"jitter": Vector2.ZERO,
				"footprint": matched_fp,
			})

	# Pass 3: 3x1 横向长倒木
	if not pool_3x1.is_empty():
		for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x1701):
			var fp_3x1: Array[Vector2i] = [c, c + Vector2i(1, 0), c + Vector2i(2, 0)]
			if _footprint_hits_set(fp_3x1, mech_center_set):
				continue
			if not _can_place_footprint(fp_3x1, obs_set, occupied):
				continue
			var center_3 := Vector2(c) + Vector2(1.0, 0.0)
			var z_3: String = _resolve_footprint_zone(fp_3x1, surface_zones)
			var zpool_3: Array = _filter_pool_by_zone(pool_3x1, z_3, false)
			if zpool_3.is_empty():
				continue
			var chosen_3: Dictionary = _pick_prop_token_bucket(zpool_3, center_3, bucket_state, seed_salt ^ 0x1800, true)
			if chosen_3.is_empty():
				continue
			_mark_occupied(fp_3x1, occupied)
			_commit_prop_bucket(chosen_3, center_3, fp_3x1.size(), bucket_state)
			results.append({
				"size": Vector2i(3, 1),
				"origin_cell": c,
				"rule_id": str(chosen_3.get("id", "prop_3x1")),
				"tier": int(chosen_3.get("tier", 3)),
				"tex": str(chosen_3.get("tex", "")),
				"overhang_px": clampf(float(chosen_3.get("overhang_px", 18.0)), 16.0, 140.0),
				"flip_h": DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x1818) > 0.5,
				"scale_var": 0.98 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x1828) * 0.05,
				"jitter": Vector2(0.0, (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x1838) - 0.5) * 3.0),
				"footprint": fp_3x1,
			})

	# Pass 4: 2x1 横向（大树桩改绑 2x1 / 双树冠高树 / 横倒木，令牌桶控频 + 防正交连拼）
	var wide_2x1_cells: Dictionary = {}
	var eff_pool_2x1: Array = pool_2x1 if not pool_2x1.is_empty() else [spec_2x1]
	for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x2101):
		var fp_2x1: Array[Vector2i] = [c, c + Vector2i(1, 0)]
		if _footprint_hits_set(fp_2x1, mech_center_set):
			continue
		if not _can_place_footprint(fp_2x1, obs_set, occupied):
			continue
		if DecorPreset.has_adjacent_in_set(fp_2x1, wide_2x1_cells):
			continue
		var center_2 := Vector2(c) + Vector2(0.5, 0.0)
		var avail_2x1: Array = []
		for raw_s: Variant in eff_pool_2x1:
			var sd: Dictionary = raw_s as Dictionary
			var s_oh: float = float(sd.get("overhang_px", 18.0))
			if s_oh >= 48.0 and (low_props_only or _prop_overhang_hits_beacons(c, Vector2i(2, 1), s_oh, protected_beacons)):
				continue
			avail_2x1.append(sd)
		if avail_2x1.is_empty():
			continue
		var z_2x1: String = _resolve_footprint_zone(fp_2x1, surface_zones)
		avail_2x1 = _filter_pool_by_zone(avail_2x1, z_2x1, false)
		if avail_2x1.is_empty():
			continue
		var chosen_2x1: Dictionary = _pick_prop_token_bucket(avail_2x1, center_2, bucket_state, seed_salt ^ 0x2200, true)
		if chosen_2x1.is_empty():
			continue
		_mark_occupied(fp_2x1, occupied)
		_mark_occupied(fp_2x1, wide_2x1_cells)
		_commit_prop_bucket(chosen_2x1, center_2, fp_2x1.size(), bucket_state)
		var oh_2x1: float = float(chosen_2x1.get("overhang_px", 18.0))
		results.append({
			"size": Vector2i(2, 1),
			"origin_cell": c,
			"rule_id": str(chosen_2x1.get("id", "prop_2x1")),
			"tier": int(chosen_2x1.get("tier", 2)),
			"tex": str(chosen_2x1.get("tex", "")),
			"overhang_px": clampf(oh_2x1, 16.0, 140.0),
			"flip_h": DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2222) > 0.5,
			"scale_var": 0.96 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2233) * 0.07,
			"jitter": Vector2((DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2244) - 0.5) * 5.0, 0.0 if oh_2x1 >= 48.0 else (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2255) - 0.5) * 3.0),
			"footprint": fp_2x1,
		})

	# Pass 5: 1x2 纵向倒木/苔岩脊
	if not pool_1x2.is_empty():
		for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x2801):
			var fp_1x2: Array[Vector2i] = [c, c + Vector2i(0, 1)]
			if _footprint_hits_set(fp_1x2, mech_center_set):
				continue
			if not _can_place_footprint(fp_1x2, obs_set, occupied):
				continue
			var center_v := Vector2(c) + Vector2(0.0, 0.5)
			var z_1x2: String = _resolve_footprint_zone(fp_1x2, surface_zones)
			var zpool_1x2: Array = _filter_pool_by_zone(pool_1x2, z_1x2, false)
			if zpool_1x2.is_empty():
				continue
			var chosen_v: Dictionary = _pick_prop_token_bucket(zpool_1x2, center_v, bucket_state, seed_salt ^ 0x2900, true)
			if chosen_v.is_empty():
				continue
			_mark_occupied(fp_1x2, occupied)
			_commit_prop_bucket(chosen_v, center_v, fp_1x2.size(), bucket_state)
			results.append({
				"size": Vector2i(1, 2),
				"origin_cell": c,
				"rule_id": str(chosen_v.get("id", "prop_1x2")),
				"tier": int(chosen_v.get("tier", 2)),
				"tex": str(chosen_v.get("tex", "")),
				"overhang_px": clampf(float(chosen_v.get("overhang_px", 18.0)), 16.0, 140.0),
				"flip_h": DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2929) > 0.5,
				"scale_var": 0.96 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2939) * 0.07,
				"jitter": Vector2((DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2949) - 0.5) * 4.0, 0.0),
				"footprint": fp_1x2,
			})

	# Pass 6: 1x1 统一令牌桶池（合并 T1 普通石/苔石、T2 树墩、T3 高树防相邻、T4 稀有路牌<=2）
	var tall_cells: Dictionary = {}
	var sign_count: int = 0
	var sign_id: String = str(landmark_1x1.get("id", ""))
	var tall_id_set: Dictionary = {}
	for tspec: Variant in pool_tall_1x1:
		tall_id_set[str((tspec as Dictionary).get("id", ""))] = true

	for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x3101):
		var fp_1x1: Array[Vector2i] = [c]
		if not _can_place_footprint(fp_1x1, obs_set, occupied):
			continue
		_mark_occupied(fp_1x1, occupied)

		var is_mech_cell: bool = mech_center_set.has(c)
		var candidates_1x1: Array = []
		for base_spec: Variant in pool_1x1:
			candidates_1x1.append(base_spec)
		if not is_mech_cell and not low_props_only and not DecorPreset.has_adjacent_in_set(fp_1x1, tall_cells) and not _prop_overhang_hits_beacons(c, Vector2i(1, 1), 104.0, protected_beacons):
			for t_spec: Variant in pool_tall_1x1:
				candidates_1x1.append(t_spec)
		if not is_mech_cell and not landmark_1x1.is_empty() and sign_count < 2:
			candidates_1x1.append(landmark_1x1)
		var z_1x1: String = _resolve_footprint_zone(fp_1x1, surface_zones)
		candidates_1x1 = _filter_pool_by_zone(candidates_1x1, z_1x1, true)
		if candidates_1x1.is_empty():
			candidates_1x1.append(spec_1x1_fallback)

		var center_1 := Vector2(c)
		var chosen: Dictionary = _pick_prop_token_bucket(candidates_1x1, center_1, bucket_state, seed_salt ^ 0x3300, false)
		if chosen.is_empty():
			chosen = spec_1x1_fallback

		var rule_id: String = str(chosen.get("id", "prop_1x1"))
		if not sign_id.is_empty() and rule_id == sign_id:
			sign_count += 1
		if tall_id_set.has(rule_id):
			tall_cells[c] = true
		_commit_prop_bucket(chosen, center_1, 1, bucket_state)

		var oh_1x1: float = float(chosen.get("overhang_px", 16.0))
		var jitter_y: float = 0.0 if (is_mech_cell or oh_1x1 >= 48.0) else (DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x3355) - 0.5) * 4.0
		results.append({
			"size": Vector2i(1, 1),
			"origin_cell": c,
			"rule_id": rule_id,
			"tier": int(chosen.get("tier", 1)),
			"tex": str(chosen.get("tex", "")),
			"overhang_px": clampf(oh_1x1, 16.0, 140.0),
			"flip_h": DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x3322) > 0.5,
			"scale_var": 0.94 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x3333) * 0.10,
			"jitter": Vector2((DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x3344) - 0.5) * 6.0, jitter_y),
			"footprint": fp_1x1,
		})

	return results


static func _deterministic_shuffle_cells(cells: Array[Vector2i], salt: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = cells.duplicate()
	var n: int = out.size()
	for i: int in range(n - 1, 0, -1):
		var r: float = DecorPreset.hash_01(out[i].x + i, out[i].y, salt ^ (i * 2654435761))
		var j: int = clampi(int(floor(r * float(i + 1))), 0, i)
		var tmp: Vector2i = out[i]
		out[i] = out[j]
		out[j] = tmp
	return out


func _get_prop_bucket_params(spec: Dictionary) -> Dictionary:
	var tier: int = clampi(int(spec.get("tier", 1)), 1, 4)
	var base: Dictionary = DecorPreset.RARITY_TIERS.get(tier, DecorPreset.RARITY_TIERS[1])
	return {
		"tier": tier,
		"cooldown": float(spec.get("cooldown", base["cooldown"])),
		"min_dist": float(spec.get("min_dist", base["min_dist"])),
		"weight": float(spec.get("weight", base["weight"])),
		"soft_ratio": float(spec.get("soft_ratio", base["soft_ratio"])),
		"count_decay": float(spec.get("count_decay", base["count_decay"])),
	}


func _nearest_same_prop_dist(rule_id: String, pos: Vector2, placed_positions: Dictionary) -> float:
	if not placed_positions.has(rule_id):
		return 9999.0
	var arr: Array = placed_positions[rule_id]
	var min_d: float = 9999.0
	for raw_p: Variant in arr:
		var d: float = pos.distance_to(raw_p as Vector2)
		if d < min_d:
			min_d = d
	return min_d


## 3 档弹性令牌桶抽样：1) 完全就绪加权抽样 → 2) 柔化半就绪加权抽样 → 3) 多格让位或单格最远最久兜底
func _pick_prop_token_bucket(
	pool: Array,
	pos: Vector2,
	state: Dictionary,
	salt: int,
	allow_skip_when_cooled: bool
) -> Dictionary:
	if pool.is_empty():
		return {}
	var total_score: float = float(state["total_score"])
	var last_score: Dictionary = state["last_score"]
	var placed_positions: Dictionary = state["placed_positions"]
	var placed_count: Dictionary = state["placed_count"]

	var ready_entries: Array[Dictionary] = []
	var soft_entries: Array[Dictionary] = []
	var best_fallback: Dictionary = {}
	var best_fallback_score: float = -9999.0

	for i: int in range(pool.size()):
		var spec: Dictionary = pool[i] as Dictionary
		var rid: String = str(spec.get("id", ""))
		var params: Dictionary = _get_prop_bucket_params(spec)
		var base_cd: float = float(params["cooldown"])
		var min_dist: float = float(params["min_dist"])
		var soft_ratio: float = float(params["soft_ratio"])
		var jitter_mul: float = 0.88 + 0.24 * DecorPreset.hash_01(int(round(pos.x * 2.0)) + i, int(round(pos.y * 2.0)), salt ^ 0x5A17)
		var eff_cd: float = maxf(0.5, base_cd * jitter_mul)
		var prev_s: float = float(last_score.get(rid, -999.0))
		var elapsed: float = total_score - prev_s
		var dist: float = _nearest_same_prop_dist(rid, pos, placed_positions)
		var count: int = int(placed_count.get(rid, 0))
		var eff_weight: float = maxf(0.01, float(params["weight"]) * pow(float(params["count_decay"]), float(count)))

		if elapsed >= eff_cd and dist >= min_dist:
			ready_entries.append({"spec": spec, "w": eff_weight})
		elif elapsed >= eff_cd * soft_ratio and dist >= maxf(1.5, min_dist * 0.65):
			var ramp: float = clampf(elapsed / maxf(eff_cd, 0.1), 0.25, 1.0)
			soft_entries.append({"spec": spec, "w": eff_weight * ramp})

		var fb_score: float = minf(dist, 12.0) / maxf(min_dist, 1.0) + 0.65 * clampf(elapsed / maxf(eff_cd, 1.0), 0.0, 2.0)
		fb_score += DecorPreset.hash_01(int(round(pos.x * 2.0)) + i, int(round(pos.y * 2.0)), salt ^ 0x9B31) * 0.12
		if fb_score > best_fallback_score:
			best_fallback_score = fb_score
			best_fallback = spec

	var chosen_pool: Array[Dictionary] = ready_entries if not ready_entries.is_empty() else soft_entries
	if not chosen_pool.is_empty():
		var w_sum: float = 0.0
		for e: Dictionary in chosen_pool:
			w_sum += float(e["w"])
		var pick_val: float = DecorPreset.hash_01(int(round(pos.x * 2.0)), int(round(pos.y * 2.0)), salt ^ 0x77E1) * w_sum
		var acc: float = 0.0
		for e: Dictionary in chosen_pool:
			acc += float(e["w"])
			if pick_val <= acc:
				return e["spec"] as Dictionary
		return chosen_pool[chosen_pool.size() - 1]["spec"] as Dictionary

	if allow_skip_when_cooled:
		return {}
	return best_fallback


static func _commit_prop_bucket(spec: Dictionary, pos: Vector2, tile_cost: int, state: Dictionary) -> void:
	var rid: String = str(spec.get("id", ""))
	var new_total: float = float(state["total_score"]) + float(maxi(1, tile_cost))
	state["total_score"] = new_total
	var last_score: Dictionary = state["last_score"]
	last_score[rid] = new_total
	var placed_count: Dictionary = state["placed_count"]
	placed_count[rid] = int(placed_count.get(rid, 0)) + 1
	var placed_positions: Dictionary = state["placed_positions"]
	var arr: Array = placed_positions.get(rid, [])
	arr.append(pos)
	placed_positions[rid] = arr


func build_obstacle_props(world: Node2D, obstacles: TileMapLayer, slots: Array[Dictionary], preset: Dictionary) -> bool:
	var props_root: Node2D = Node2D.new()
	props_root.name = "ObstacleProps"
	props_root.y_sort_enabled = true
	world.add_child(props_root)
	world.move_child(props_root, obstacles.get_index() + 1)

	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))
	var shadow_tint: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 0.68)
	var shadow_tex: ImageTexture = DecorTextures.oval_shadow(_state)
	var want_props_only: bool = bool(preset.get("hide_obstacle_tiles_when_props_ready", false))
	var all_loaded: bool = not slots.is_empty()

	for slot: Dictionary in slots:
		var tex_path: String = str(slot.get("tex", ""))
		if tex_path.is_empty() or not ResourceLoader.exists(tex_path):
			all_loaded = false
			continue
		var tex: Texture2D = load(tex_path) as Texture2D
		if tex == null:
			all_loaded = false
			continue
		var origin: Vector2i = slot["origin_cell"]
		var sz: Vector2i = slot["size"]
		var overhang: float = clampf(float(slot.get("overhang_px", 18.0)), 16.0, 140.0)
		var foot_px: Vector2 = Vector2(sz) * float(GridMetrics.CELL_PX)
		var base_center: Vector2 = GridMetrics.cell_to_pos(origin) + foot_px * 0.5
		var jitter: Vector2 = slot.get("jitter", Vector2.ZERO)
		var scale_var: float = float(slot.get("scale_var", 1.0))

		var sp: Sprite2D = Sprite2D.new()
		sp.texture = tex
		sp.position = base_center + Vector2(0.0, foot_px.y * 0.36) + jitter
		sp.offset = Vector2(0.0, -foot_px.y * 0.36 - overhang * 0.34)
		sp.flip_h = bool(slot.get("flip_h", false))
		sp.scale = Vector2(scale_var, scale_var)
		props_root.add_child(sp)

		var sh: Sprite2D = Sprite2D.new()
		sh.name = "PropShadow"
		sh.texture = shadow_tex
		sh.modulate = shadow_tint
		sh.show_behind_parent = true
		sh.position = Vector2(0.0, 0.0)
		sh.scale = Vector2(float(sz.x) * 1.48, float(sz.y) * 1.25)
		sp.add_child(sh)

		# 高大物件（2x1 大树桩 / 场内 1x1 与 2x1 高树）登记真实树冠包围盒与北侧遮挡区
		if overhang >= 48.0:
			var occlude_set: Dictionary = {}
			var rows_up: int = 2 if overhang >= 100.0 else 1
			for dy: int in range(1, rows_up + 1):
				for dx: int in range(0, sz.x):
					occlude_set[origin + Vector2i(dx, -dy)] = true
			if overhang >= 100.0:
				occlude_set[origin + Vector2i(-1, -1)] = true
				occlude_set[origin + Vector2i(sz.x, -1)] = true
			_state.occludable_props.append({
				"sprite": sp,
				"world_rect": compute_sprite_canopy_rect(sp),
				"sort_y": sp.position.y,
				"cells": occlude_set,
				"faded": false,
				"tween": null,
			})

	return want_props_only and all_loaded


static func compute_sprite_canopy_rect(sp: Sprite2D) -> Rect2:
	if sp == null or sp.texture == null:
		return Rect2()
	var sz: Vector2 = sp.texture.get_size() * sp.scale.abs()
	var center: Vector2 = sp.position + sp.offset * sp.scale
	var top_left: Vector2 = center - sz * 0.5
	var max_bottom: float = sp.position.y + 8.0
	var bottom: float = minf(top_left.y + sz.y, max_bottom)
	var h: float = maxf(0.0, bottom - top_left.y)
	return Rect2(top_left.x, top_left.y, sz.x, h)


static func register_occludable_rim_sprite(occludable_props: Array[Dictionary], sp: Sprite2D) -> void:
	if sp == null or sp.texture == null:
		return
	var canopy: Rect2 = compute_sprite_canopy_rect(sp)
	if canopy.size.y < 18.0:
		return
	occludable_props.append({
		"sprite": sp,
		"world_rect": canopy,
		"sort_y": sp.position.y,
		"cells": {},
		"faded": false,
		"tween": null,
	})


## 高大障碍与外围灌木遮挡平滑虚化：支持传入 Vector2i 格或 {"rect": Rect2, "sort_y": float}
## 仅当活跃实体位于精灵排序基准线北侧（item_sort_y < entry_sort_y）且实际像素包围盒重叠时淡出至 0.36
func update_occlusion_reveal(active_items: Array, reduced_motion: bool = false) -> void:
	if _state.occludable_props.is_empty():
		return
	var norm_items: Array[Dictionary] = []
	var half_cell: float = float(GridMetrics.CELL_PX) * 0.42
	for raw: Variant in active_items:
		if raw is Dictionary:
			var d: Dictionary = raw as Dictionary
			if d.has("rect"):
				norm_items.append({"rect": d["rect"] as Rect2, "sort_y": float(d.get("sort_y", 0.0))})
		elif raw is Vector2i:
			var c: Vector2i = raw as Vector2i
			var cc: Vector2 = GridMetrics.cell_center(c)
			norm_items.append({
				"rect": Rect2(cc.x - half_cell, cc.y - half_cell, half_cell * 2.0, half_cell * 2.0),
				"sort_y": cc.y,
			})
	for entry: Dictionary in _state.occludable_props:
		var sp: Sprite2D = entry.get("sprite") as Sprite2D
		if sp == null or not is_instance_valid(sp):
			continue
		var entry_rect: Rect2 = entry.get("world_rect", Rect2()) as Rect2
		var entry_sort_y: float = float(entry.get("sort_y", sp.position.y))
		var hit_rect: Rect2 = entry_rect.grow(-6.0) if (entry_rect.size.x > 16.0 and entry_rect.size.y > 16.0) else entry_rect
		var hit: bool = false
		for item: Dictionary in norm_items:
			if float(item["sort_y"]) < entry_sort_y and hit_rect.size.x > 0.0 and hit_rect.size.y > 0.0:
				if hit_rect.intersects(item["rect"] as Rect2):
					hit = true
					break
		if hit == bool(entry["faded"]):
			continue
		entry["faded"] = hit
		var target_a: float = 0.36 if hit else 1.0
		var prev_tw: Tween = entry.get("tween") as Tween
		if prev_tw != null and prev_tw.is_valid():
			prev_tw.kill()
		if reduced_motion:
			sp.self_modulate = Color(1.0, 1.0, 1.0, target_a)
			entry["tween"] = null
		else:
			var tw: Tween = sp.create_tween()
			tw.tween_property(sp, "self_modulate:a", target_a, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			entry["tween"] = tw


static func _prop_overhang_hits_beacons(origin: Vector2i, sz: Vector2i, overhang: float, beacons: Dictionary) -> bool:
	if overhang < 48.0 or beacons.is_empty():
		return false
	var rows_up: int = 2 if overhang >= 100.0 else 1
	for dy: int in range(1, rows_up + 1):
		for dx: int in range(0, sz.x):
			if beacons.has(origin + Vector2i(dx, -dy)):
				return true
	if overhang >= 100.0:
		if beacons.has(origin + Vector2i(-1, -1)) or beacons.has(origin + Vector2i(sz.x, -1)):
			return true
	return false


static func _resolve_footprint_zone(fp: Array[Vector2i], surface_zones: Dictionary) -> String:
	if surface_zones.is_empty() or fp.is_empty():
		return ""
	var first: String = str(surface_zones.get(fp[0], "sidewalk"))
	for i: int in range(1, fp.size()):
		var cur: String = str(surface_zones.get(fp[i], "sidewalk"))
		if cur != first:
			return "curb"
	return first


static func _filter_pool_by_zone(pool: Array, zone: String, allow_fallback: bool) -> Array:
	if zone.is_empty() or pool.is_empty():
		return pool
	var matched: Array = []
	for raw: Variant in pool:
		var spec: Dictionary = raw as Dictionary
		var zlist: Array = spec.get("zones", [])
		if zlist.is_empty() or zlist.has(zone):
			matched.append(spec)
	if not matched.is_empty():
		return matched
	return pool if allow_fallback else []


static func _footprint_hits_set(fp: Array[Vector2i], cell_set: Dictionary) -> bool:
	if cell_set.is_empty():
		return false
	for c: Vector2i in fp:
		if cell_set.has(c):
			return true
	return false


static func _spec_tex_exists(spec: Dictionary) -> bool:
	var p: String = str(spec.get("tex", ""))
	return not p.is_empty() and ResourceLoader.exists(p)


static func _filter_existing_specs(raw_pool: Array) -> Array:
	var out: Array = []
	for raw: Variant in raw_pool:
		var spec: Dictionary = raw as Dictionary
		if _spec_tex_exists(spec):
			out.append(spec)
	return out


static func _find_prop_spec(specs: Array, target_size: Vector2i, fallback_id: String) -> Dictionary:
	for raw: Variant in specs:
		var spec: Dictionary = raw as Dictionary
		if spec.get("size", Vector2i.ZERO) == target_size:
			return spec
	return {"id": fallback_id, "size": target_size, "tex": "", "overhang_px": 18.0}


static func _can_place_footprint(footprint: Array[Vector2i], obs_set: Dictionary, occupied: Dictionary) -> bool:
	for c: Vector2i in footprint:
		if not obs_set.has(c) or occupied.has(c):
			return false
	return true


static func _mark_occupied(footprint: Array[Vector2i], occupied: Dictionary) -> void:
	for c: Vector2i in footprint:
		occupied[c] = true
