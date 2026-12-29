class_name Props3DView
extends RefCounted
## ============================================================================
## Props3DView — 4 幕通用 3D 分区障碍 MultiMesh 与北侧 Dither 遮挡透视
## ----------------------------------------------------------------------------
## 职责：
##   · 沿用有序多格覆盖栈（2x2 -> 2x1 -> 1x2 -> 1x1），按 act_id (1..4) 分发到对应章节资产包；
##   · 按品类加载 Art3D/Act{1..4}_*/*.glb 低模并合并入 MultiMeshInstance3D（每类 1 DrawCall）；
##   · 挂载 MToonProp + UV2 平滑法线炭墨描边，严守静态障碍禁大朵珊瑚粉花与零动物红线；
##   · 当活跃实体位于高障碍（密林树/路灯/断墙/钢架/服务器柜/2x2大残骸）北侧 1-2 格时，触发 Dither 虚化。
## 不负责：
##   · 任何可走/障碍玩法规则判定（由 C# RuleState 唯一决定）。
## 对外入口：build / update_occlusion / get_shared_materials / get_prop_count / dispose
## ============================================================================

# 第 1 幕：密林与旧日遗迹（7 件）
const GLB_ACT1_MEGAROCKS_2X2 := "res://Art3D/Act1_Forest/PROP_Act1_MegaRocks_2x2.glb"
const GLB_ACT1_LOG_2X1 := "res://Art3D/Act1_Forest/PROP_Act1_Log_2x1.glb"
const GLB_ACT1_STUMP_2X1 := "res://Art3D/Act1_Forest/PROP_Act1_Stump_2x1.glb"
const GLB_ACT1_TREE_1X1 := "res://Art3D/Act1_Forest/PROP_Act1_Tree_1x1.glb"
const GLB_ACT1_STUMP_1X1 := "res://Art3D/Act1_Forest/PROP_Act1_Stump_1x1.glb"
const GLB_ACT1_BOULDER_1X1 := "res://Art3D/Act1_Forest/PROP_Act1_Boulder_1x1.glb"
const GLB_ACT1_SIGN_1X1 := "res://Art3D/Act1_Forest/PROP_Act1_Sign_1x1.glb"

# 第 2 幕：破碎高架公路（8 件）
const GLB_RUIN_2X2 := "res://Art3D/Act2_Overpass/PROP_Act2_Ruin_2x2.glb"
const GLB_BARRIER_2X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Barrier_2x1.glb"
const GLB_GUARDRAIL_2X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Guardrail_2x1.glb"
const GLB_RUINWALL_2X1 := "res://Art3D/Act2_Overpass/PROP_Act2_RuinWall_2x1.glb"
const GLB_LAMP_1X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Lamp_1x1.glb"
const GLB_BARRIER_1X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Barrier_1x1.glb"
const GLB_PILLAR_1X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Pillar_1x1.glb"
const GLB_EBOX_1X1 := "res://Art3D/Act2_Overpass/PROP_Act2_EBox_1x1.glb"

# 第 3 幕：倾颓地铁与温室（6 件）
const GLB_ACT3_GREENHOUSE_2X2 := "res://Art3D/Act3_Metro/PROP_Act3_Greenhouse_2x2.glb"
const GLB_ACT3_TURNSTILE_2X1 := "res://Art3D/Act3_Metro/PROP_Act3_Turnstile_2x1.glb"
const GLB_ACT3_BENCH_2X1 := "res://Art3D/Act3_Metro/PROP_Act3_Bench_2x1.glb"
const GLB_ACT3_STEEL_1X1 := "res://Art3D/Act3_Metro/PROP_Act3_Steel_1x1.glb"
const GLB_ACT3_GRATE_1X1 := "res://Art3D/Act3_Metro/PROP_Act3_Grate_1x1.glb"
const GLB_ACT3_PILLAR_1X1 := "res://Art3D/Act3_Metro/PROP_Act3_Pillar_1x1.glb"

# 第 4 幕：静谧植物档案库（6 件）
const GLB_ACT4_POD_2X2 := "res://Art3D/Act4_Archive/PROP_Act4_Pod_2x2.glb"
const GLB_ACT4_CABINET_2X1 := "res://Art3D/Act4_Archive/PROP_Act4_Cabinet_2x1.glb"
const GLB_ACT4_INCUBATOR_2X1 := "res://Art3D/Act4_Archive/PROP_Act4_Incubator_2x1.glb"
const GLB_ACT4_SERVER_1X1 := "res://Art3D/Act4_Archive/PROP_Act4_Server_1x1.glb"
const GLB_ACT4_TERMINAL_1X1 := "res://Art3D/Act4_Archive/PROP_Act4_Terminal_1x1.glb"
const GLB_ACT4_CRATE_1X1 := "res://Art3D/Act4_Archive/PROP_Act4_Crate_1x1.glb"

const OCCLUDED_ALPHA := 0.18

var _prop_mat: ShaderMaterial = null
var _container: Node3D = null
var _tall_entries: Array[Dictionary] = []
var _placed_count := 0


## 按障碍格、章节 act_id 与地表分区确定性装配 3D MultiMesh 障碍；返回 {prop_count, draw_batches, tall_count}。
func build(root: Node3D, config: Dictionary) -> Dictionary:
	dispose(root)
	if root == null:
		return {"prop_count": 0, "draw_batches": 0, "tall_count": 0}

	var obstacle_cells: Array[Vector2i] = []
	obstacle_cells.assign(config.get("obstacle_cells", []))
	if obstacle_cells.is_empty():
		return {"prop_count": 0, "draw_batches": 0, "tall_count": 0}

	var floor_cells: Array[Vector2i] = []
	floor_cells.assign(config.get("floor_cells", []))
	var act_id: int = clampi(int(config.get("act_id", 2)), 1, 4)
	var theme: Dictionary = config.get("theme", {})
	var theme_id: String = str(theme.get("id", SceneTheme3D.default_theme_for_act(act_id)))
	var surface_zones: Dictionary = config.get("surface_zones", {})
	var mech_center_set: Dictionary = config.get("mech_center_set", {})
	var facing_yaws: Dictionary = config.get("facing_yaws", {})
	var massing_cells: Dictionary = config.get("massing_cells", {})
	var seed_salt: int = int(config.get("seed_salt", 1))
	var shadow_tint: Color = config.get("shadow_tint", Color("#1F2D3A"))
	var low_props_only: bool = bool(config.get("low_props_only", false))

	_ensure_materials(shadow_tint, theme)
	var slots := _match_slots(act_id, theme_id, obstacle_cells, floor_cells, surface_zones, mech_center_set,
			facing_yaws, massing_cells, seed_salt, low_props_only)

	_container = Node3D.new()
	_container.name = "Props3DContainer"
	root.add_child(_container)

	var buckets: Dictionary = {}
	for slot: Dictionary in slots:
		var path: String = str(slot["glb"])
		if not buckets.has(path):
			buckets[path] = []
		(buckets[path] as Array).append(slot)

	var fallback_box := BoxMesh.new()
	fallback_box.size = Vector3(0.78, 0.72, 0.78)
	var batch_idx := 0
	for path_v: Variant in buckets.keys():
		var glb_path: String = str(path_v)
		var items: Array = buckets[glb_path]
		var mesh := Stage3DMeshLib.get_mesh(glb_path, fallback_box)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh
		mm.instance_count = items.size()

		var mmi := MultiMeshInstance3D.new()
		mmi.name = "PropsMMI_%d" % batch_idx
		mmi.multimesh = mm
		mmi.material_override = _prop_mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_container.add_child(mmi)

		for i in range(items.size()):
			var slot: Dictionary = items[i]
			var pos: Vector3 = slot["pos"]
			var yaw: float = float(slot["yaw"])
			var scale_v: Vector3 = slot["scale"]
			var xf := Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled(scale_v), pos)
			mm.set_instance_transform(i, xf)
			var base_col: Color = slot["color"]
			mm.set_instance_color(i, base_col)
			var is_tall := bool(slot["tall"])
			if is_tall or scale_v.y >= 0.45:
				_tall_entries.append({
					"mmi": mmi,
					"index": i,
					"footprint": slot["footprint"],
					"base_color": base_col,
					"tall": is_tall,
					"faded": false,
				})
		batch_idx += 1

	_placed_count = slots.size()
	return {
		"prop_count": _placed_count,
		"draw_batches": batch_idx,
		"tall_count": _tall_entries.size(),
	}


## 当活跃实体位于障碍北侧时触发屏幕空间 Dither 淡出，返回当前虚化的障碍件数。
## 高立面障碍检测北侧 1-2 格且左右 ±1 格；已压矮低件仅检测正北紧邻 1 格。
func update_occlusion(active_cells: Array[Vector2i]) -> int:
	var faded_count := 0
	for entry: Dictionary in _tall_entries:
		var mmi := entry["mmi"] as MultiMeshInstance3D
		if mmi == null or not is_instance_valid(mmi) or mmi.multimesh == null:
			continue
		var fp: Array = entry["footprint"]
		var is_tall := bool(entry.get("tall", true))
		var should_fade := false
		for ac: Vector2i in active_cells:
			for oc_v: Variant in fp:
				var oc: Vector2i = oc_v as Vector2i
				var dy := oc.y - ac.y
				var dx := absi(oc.x - ac.x)
				if (is_tall and dy >= 1 and dy <= 2 and dx <= 1) or (not is_tall and dy == 1 and dx == 0):
					should_fade = true
					break
			if should_fade:
				break
		if should_fade:
			faded_count += 1
		if should_fade != bool(entry["faded"]):
			entry["faded"] = should_fade
			var bc: Color = entry["base_color"]
			var alpha := OCCLUDED_ALPHA if should_fade else 1.0
			mmi.multimesh.set_instance_color(int(entry["index"]), Color(bc.r, bc.g, bc.b, alpha))
	return faded_count


func get_prop_count() -> int:
	return _placed_count


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	if _prop_mat != null:
		out.append(_prop_mat)
	return out


func dispose(root: Node3D = null) -> void:
	_tall_entries.clear()
	_placed_count = 0
	if _container != null and is_instance_valid(_container):
		if _container.get_parent() != null:
			_container.get_parent().remove_child(_container)
		_container.queue_free()
	_container = null
	if root != null:
		var old := root.get_node_or_null("Props3DContainer")
		if old != null:
			root.remove_child(old)
			old.queue_free()


func _ensure_materials(shadow_tint: Color, theme: Dictionary = {}) -> void:
	if _prop_mat == null:
		_prop_mat = Stage3DMToon.make_material({
			"shadow_tint": shadow_tint,
			"receive_shadow_rate": 1.0,
			"shading_grade_rate": 0.45,
			"shading_grade_tex": Stage3DTextures.get_default_prop_struct_texture(),
			"shade_toony": 0.96,
			"shade_shift": 0.02,
			"outline_width": Stage3DMToon.OUTLINE_PROP,
			"use_uv2_normal": true,
			"use_vertex_color": true,
			"use_dither": true,
		})
	else:
		Stage3DMToon.set_shade_tint(_prop_mat, shadow_tint)
	var brush_tex := Stage3DTextures.load_optional_texture(str(theme.get("prop_brush_tex_path", "")))
	var matcap_tex := Stage3DTextures.load_optional_texture(str(theme.get("matcap_tex_path", "")))
	var matcap_col: Color = theme.get("matcap_color", Color(0.0, 0.0, 0.0, 1.0))
	Stage3DMToon.set_surface_textures(_prop_mat, brush_tex, brush_tex, matcap_tex, matcap_col)


func _match_slots(
	act_id: int,
	theme_id: String,
	obstacle_cells: Array[Vector2i],
	floor_cells: Array[Vector2i],
	surface_zones: Dictionary,
	mech_center_set: Dictionary,
	facing_yaws: Dictionary,
	massing_cells: Dictionary,
	seed_salt: int,
	low_props_only: bool
) -> Array[Dictionary]:
	var obs_set: Dictionary = {}
	var sorted: Array[Vector2i] = []
	for c: Vector2i in obstacle_cells:
		if not obs_set.has(c):
			obs_set[c] = true
			sorted.append(c)
	sorted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.y < b.y if a.y != b.y else a.x < b.x
	)
	var walkable_set: Dictionary = {}
	for fc: Vector2i in floor_cells:
		if not obs_set.has(fc):
			walkable_set[fc] = true

	# 移植 V2 的确定性 Fisher-Yates 洗牌 + 4 档稀有度令牌桶 + 2D 空间排斥，消除左上角扎堆
	var shuffled_2x2 := _deterministic_shuffle(sorted, seed_salt ^ 0x4F22)
	var shuffled_2x1 := _deterministic_shuffle(sorted, seed_salt ^ 0x4F21)
	var shuffled_1x2 := _deterministic_shuffle(sorted, seed_salt ^ 0x4F12)
	var shuffled_1x1 := _deterministic_shuffle(sorted, seed_salt ^ 0x4F11)

	var occupied: Dictionary = {}
	var slots: Array[Dictionary] = []
	var placed_by_glb: Dictionary = {} # String -> Array[Vector2i]
	var tall_placed: Array[Vector2i] = []
	var t4_tokens := 1.2
	var t3_tokens := 1.4

	# Pass 1: 2x2 大型地标障碍（舞台阶梯原则：正北 1-2 格有可走地板时跳过，留给低矮件）
	for c: Vector2i in shuffled_2x2:
		var fp: Array[Vector2i] = [c, c + Vector2i(1, 0), c + Vector2i(0, 1), c + Vector2i(1, 1)]
		if not _can_use(fp, obs_set, occupied, mech_center_set, massing_cells):
			continue
		if _north_walkable_clearance(fp, walkable_set) > 0:
			continue
		var zone := _zone_of(fp, surface_zones)
		if act_id == 2 and zone == "asphalt":
			continue
		var glb := _pick_2x2(act_id, theme_id)
		if glb.is_empty():
			continue
		if t4_tokens < 1.0 or not _far_enough(c, placed_by_glb.get(glb, []), 4.2):
			t4_tokens = minf(t4_tokens + 0.35, 2.0)
			continue
		_mark(fp, occupied)
		_record_placement(placed_by_glb, glb, c)
		tall_placed.append(c)
		t4_tokens = maxf(0.0, t4_tokens - 1.0)
		var base_y: float = float(massing_cells.get(c, 0.0))
		var yaw: float = float(facing_yaws.get(c, _pick_cardinal_yaw(c, seed_salt)))
		slots.append(_make_slot(glb, Vector3(float(c.x) + 0.5, base_y, float(c.y) + 0.5),
				yaw, Vector3.ONE, fp, true, c, seed_salt))

	# Pass 2: 2x1 横向障碍（北侧有可走格时强制低矮并压低高度）
	for c: Vector2i in shuffled_2x1:
		var fp: Array[Vector2i] = [c, c + Vector2i(1, 0)]
		if not _can_use(fp, obs_set, occupied, mech_center_set, massing_cells):
			continue
		var clearance := _north_walkable_clearance(fp, walkable_set)
		var zone := _zone_of(fp, surface_zones)
		var allow_tall_2x1 := (clearance == 0) and (not low_props_only) and t3_tokens >= 1.0 and _far_enough(c, tall_placed, 3.0)
		var pick := _pick_2x1(act_id, theme_id, zone, c, seed_salt ^ 0x2010, low_props_only or clearance > 0, allow_tall_2x1, placed_by_glb)
		var glb := str(pick["glb"])
		_mark(fp, occupied)
		_record_placement(placed_by_glb, glb, c)
		if bool(pick["tall"]):
			tall_placed.append(c)
			t3_tokens = maxf(0.0, t3_tokens - 0.8)
		else:
			t3_tokens = minf(t3_tokens + 0.45, 2.2)
		var base_y: float = float(massing_cells.get(c, 0.0))
		var yaw := _resolve_strip_yaw(c, true, facing_yaws, seed_salt ^ 0x2015)
		slots.append(_make_slot(glb, Vector3(float(c.x) + 0.5, base_y, float(c.y)),
				yaw, _clearance_scale(clearance), fp, bool(pick["tall"]), c, seed_salt))

	# Pass 3: 1x2 纵向障碍（旋转 90° 复用 2x1 资产 + 北侧净空压矮）
	for c: Vector2i in shuffled_1x2:
		var fp: Array[Vector2i] = [c, c + Vector2i(0, 1)]
		if not _can_use(fp, obs_set, occupied, mech_center_set, massing_cells):
			continue
		var clearance := _north_walkable_clearance(fp, walkable_set)
		var zone := _zone_of(fp, surface_zones)
		var allow_tall_1x2 := (clearance == 0) and (not low_props_only) and t3_tokens >= 1.0 and _far_enough(c, tall_placed, 3.0)
		var pick := _pick_2x1(act_id, theme_id, zone, c, seed_salt ^ 0x2120, low_props_only or clearance > 0, allow_tall_1x2, placed_by_glb)
		var glb := str(pick["glb"])
		_mark(fp, occupied)
		_record_placement(placed_by_glb, glb, c)
		if bool(pick["tall"]):
			tall_placed.append(c)
			t3_tokens = maxf(0.0, t3_tokens - 0.8)
		else:
			t3_tokens = minf(t3_tokens + 0.45, 2.2)
		var base_y: float = float(massing_cells.get(c, 0.0))
		var yaw := _resolve_strip_yaw(c, false, facing_yaws, seed_salt ^ 0x2125)
		slots.append(_make_slot(glb, Vector3(float(c.x), base_y, float(c.y) + 0.5),
				yaw, _clearance_scale(clearance), fp, bool(pick["tall"]), c, seed_salt))

	# Pass 4: 1x1 单格障碍（北侧净空压矮 + 100% 覆盖）
	for c: Vector2i in shuffled_1x1:
		if occupied.has(c):
			continue
		var fp: Array[Vector2i] = [c]
		_mark(fp, occupied)
		var clearance := _north_walkable_clearance(fp, walkable_set)
		var zone := str(surface_zones.get(c, "sidewalk"))
		var allow_tall := (clearance == 0) and (not low_props_only) and (not mech_center_set.has(c)) and t3_tokens >= 1.0 and _far_enough(c, tall_placed, 3.2)
		var pick := _pick_1x1(act_id, theme_id, zone, c, seed_salt ^ 0x2111, allow_tall, placed_by_glb)
		var glb := str(pick["glb"])
		_record_placement(placed_by_glb, glb, c)
		if bool(pick["tall"]):
			tall_placed.append(c)
			t3_tokens = maxf(0.0, t3_tokens - 1.0)
		else:
			t3_tokens = minf(t3_tokens + 0.48, 2.4)
		var base_y: float = float(massing_cells.get(c, 0.0))
		var yaw: float = float(facing_yaws.get(c, _pick_cardinal_yaw(c, seed_salt ^ 0x3333)))
		slots.append(_make_slot(glb, Vector3(float(c.x), base_y, float(c.y)),
				yaw, _clearance_scale(clearance), fp, bool(pick["tall"]), c, seed_salt))

	return slots


## 返回占格正北 1-2 格内最近可走地板的距离：1=紧邻正北可走，2=北 2 格可走，0=北侧安全无路。
static func _north_walkable_clearance(fp: Array[Vector2i], walkable_set: Dictionary) -> int:
	if walkable_set.is_empty():
		return 0
	var has_d2 := false
	for oc: Vector2i in fp:
		if walkable_set.has(oc + Vector2i(0, -1)):
			return 1
		if walkable_set.has(oc + Vector2i(0, -2)):
			has_d2 = true
	return 2 if has_d2 else 0


static func _clearance_scale(clearance: int) -> Vector3:
	if clearance == 1:
		return Vector3(1.0, 0.50, 1.0)
	if clearance == 2:
		return Vector3(1.0, 0.68, 1.0)
	return Vector3.ONE


static func _deterministic_shuffle(src: Array[Vector2i], salt: int) -> Array[Vector2i]:
	var arr: Array[Vector2i] = src.duplicate()
	var n := arr.size()
	for i in range(n - 1, 0, -1):
		var h := DecorPreset.hash_01(i, n, salt ^ (i * 2654435761))
		var j := int(floor(h * float(i + 1))) % (i + 1)
		var tmp := arr[i]
		arr[i] = arr[j]
		arr[j] = tmp
	return arr


static func _far_enough(c: Vector2i, list: Array, min_dist: float) -> bool:
	var min_sq := min_dist * min_dist
	for p_v: Variant in list:
		var p: Vector2i = p_v as Vector2i
		var dx := float(p.x - c.x)
		var dy := float(p.y - c.y)
		if dx * dx + dy * dy < min_sq:
			return false
	return true


static func _record_placement(bucket: Dictionary, glb: String, c: Vector2i) -> void:
	if not bucket.has(glb):
		var arr: Array[Vector2i] = [c]
		bucket[glb] = arr
	else:
		(bucket[glb] as Array[Vector2i]).append(c)


static func _pick_2x2(act_id: int, theme_id: String = "") -> String:
	match theme_id:
		SceneTheme3D.THEME_SUNKEN_METRO:
			return ""
		SceneTheme3D.THEME_GLASS_CONSERVATORY:
			return GLB_ACT3_GREENHOUSE_2X2
		SceneTheme3D.THEME_OVERPASS_DECK:
			return GLB_RUIN_2X2
		SceneTheme3D.THEME_CITY_STREET:
			return GLB_RUIN_2X2
	match act_id:
		1:
			return GLB_ACT1_MEGAROCKS_2X2
		3:
			return GLB_ACT3_GREENHOUSE_2X2
		4:
			return GLB_ACT4_POD_2X2
		_:
			return GLB_RUIN_2X2


static func _pick_2x1(
	act_id: int,
	theme_id: String,
	zone: String,
	c: Vector2i,
	salt: int,
	low_props_only: bool,
	allow_tall: bool,
	placed_by_glb: Dictionary
) -> Dictionary:
	var r := DecorPreset.hash_01(c.x, c.y, salt)
	match act_id:
		1:
			if allow_tall and r < 0.46 and _far_enough(c, placed_by_glb.get(GLB_ACT1_STUMP_2X1, []), 2.4):
				return {"glb": GLB_ACT1_STUMP_2X1, "tall": true}
			return {"glb": GLB_ACT1_LOG_2X1, "tall": false}
		3:
			if theme_id == SceneTheme3D.THEME_GLASS_CONSERVATORY:
				return {"glb": GLB_ACT3_BENCH_2X1, "tall": false}
			var prefer_ts := r < 0.52
			if prefer_ts and not _far_enough(c, placed_by_glb.get(GLB_ACT3_TURNSTILE_2X1, []), 2.2):
				prefer_ts = false
			return {"glb": GLB_ACT3_TURNSTILE_2X1 if prefer_ts else GLB_ACT3_BENCH_2X1, "tall": false}
		4:
			var prefer_cab := r < 0.54
			if prefer_cab and not _far_enough(c, placed_by_glb.get(GLB_ACT4_CABINET_2X1, []), 2.2):
				prefer_cab = false
			return {"glb": GLB_ACT4_CABINET_2X1 if prefer_cab else GLB_ACT4_INCUBATOR_2X1, "tall": false}
		_:
			if theme_id == SceneTheme3D.THEME_OVERPASS_DECK or zone == "asphalt":
				var prefer_gr := r < 0.52
				if prefer_gr and not _far_enough(c, placed_by_glb.get(GLB_GUARDRAIL_2X1, []), 2.2):
					prefer_gr = false
				return {"glb": GLB_GUARDRAIL_2X1 if prefer_gr else GLB_BARRIER_2X1, "tall": false}
			if low_props_only or not allow_tall:
				return {"glb": GLB_BARRIER_2X1, "tall": false}
			return {"glb": GLB_RUINWALL_2X1, "tall": true}


static func _pick_1x1(
	act_id: int,
	theme_id: String,
	zone: String,
	c: Vector2i,
	salt: int,
	allow_tall: bool,
	placed_by_glb: Dictionary
) -> Dictionary:
	var r := DecorPreset.hash_01(c.x, c.y, salt)
	match act_id:
		1:
			if allow_tall and r < 0.34:
				return {"glb": GLB_ACT1_TREE_1X1, "tall": true}
			if theme_id == SceneTheme3D.THEME_FOREST_GLADE and r >= 0.84 and _far_enough(c, placed_by_glb.get(GLB_ACT1_SIGN_1X1, []), 4.0):
				return {"glb": GLB_ACT1_SIGN_1X1, "tall": false}
			if r < 0.52 and _far_enough(c, placed_by_glb.get(GLB_ACT1_STUMP_1X1, []), 1.6):
				return {"glb": GLB_ACT1_STUMP_1X1, "tall": false}
			return {"glb": GLB_ACT1_BOULDER_1X1, "tall": false}
		3:
			if theme_id == SceneTheme3D.THEME_GLASS_CONSERVATORY:
				return {"glb": GLB_ACT3_PILLAR_1X1 if r < 0.62 else GLB_ACT3_GRATE_1X1, "tall": false}
			if allow_tall and r < 0.30:
				return {"glb": GLB_ACT3_STEEL_1X1, "tall": true}
			if r < 0.58 and _far_enough(c, placed_by_glb.get(GLB_ACT3_PILLAR_1X1, []), 1.6):
				return {"glb": GLB_ACT3_PILLAR_1X1, "tall": false}
			return {"glb": GLB_ACT3_GRATE_1X1, "tall": false}
		4:
			if allow_tall and r < 0.32:
				return {"glb": GLB_ACT4_SERVER_1X1, "tall": true}
			if r < 0.60 and _far_enough(c, placed_by_glb.get(GLB_ACT4_TERMINAL_1X1, []), 2.2):
				return {"glb": GLB_ACT4_TERMINAL_1X1, "tall": false}
			return {"glb": GLB_ACT4_CRATE_1X1, "tall": false}
		_:
			if zone == "asphalt":
				return {"glb": GLB_BARRIER_1X1 if r < 0.62 else GLB_PILLAR_1X1, "tall": false}
			if allow_tall and r < 0.28:
				return {"glb": GLB_LAMP_1X1, "tall": true}
			if r < 0.52 and _far_enough(c, placed_by_glb.get(GLB_EBOX_1X1, []), 2.2):
				return {"glb": GLB_EBOX_1X1, "tall": false}
			if r < 0.78:
				return {"glb": GLB_PILLAR_1X1, "tall": false}
			return {"glb": GLB_BARRIER_1X1, "tall": false}


static func _make_slot(
	glb: String,
	pos: Vector3,
	yaw: float,
	scale_v: Vector3,
	fp: Array[Vector2i],
	is_tall: bool,
	c: Vector2i,
	seed_salt: int
) -> Dictionary:
	var tint := 0.94 + DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x9911) * 0.12
	return {
		"glb": glb,
		"pos": pos,
		"yaw": yaw,
		"scale": scale_v,
		"footprint": fp,
		"tall": is_tall,
		"color": Color(tint, tint, tint, 1.0),
	}


static func _can_use(
	fp: Array[Vector2i],
	obs_set: Dictionary,
	occupied: Dictionary,
	mech_center_set: Dictionary,
	massing_cells: Dictionary = {}
) -> bool:
	var ref_h: float = float(massing_cells.get(fp[0], 0.0))
	for c: Vector2i in fp:
		if not obs_set.has(c) or occupied.has(c) or mech_center_set.has(c):
			return false
		if absf(float(massing_cells.get(c, 0.0)) - ref_h) > 0.01:
			return false
	return true


static func _resolve_strip_yaw(c: Vector2i, is_horizontal: bool, facing_yaws: Dictionary, salt: int) -> float:
	if facing_yaws.has(c):
		var fy := float(facing_yaws[c])
		if is_horizontal:
			return PI if absf(fy - PI) < 0.5 else 0.0
		return -PI * 0.5 if fy < 0.0 else PI * 0.5
	if is_horizontal:
		return 0.0 if DecorPreset.hash_01(c.x, c.y, salt) > 0.5 else PI
	return PI * 0.5 if DecorPreset.hash_01(c.x, c.y, salt) > 0.5 else -PI * 0.5


static func _mark(fp: Array[Vector2i], occupied: Dictionary) -> void:
	for c: Vector2i in fp:
		occupied[c] = true


static func _zone_of(fp: Array[Vector2i], surface_zones: Dictionary) -> String:
	var asphalt_n := 0
	for c: Vector2i in fp:
		if str(surface_zones.get(c, "sidewalk")) == "asphalt":
			asphalt_n += 1
	return "asphalt" if asphalt_n * 2 >= fp.size() else "sidewalk"


static func _pick_cardinal_yaw(c: Vector2i, seed_salt: int) -> float:
	var q := int(floor(DecorPreset.hash_01(c.x, c.y, seed_salt) * 4.0)) % 4
	return float(q) * (PI * 0.5)
