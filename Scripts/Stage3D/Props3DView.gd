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

const PROP_SHADER := preload("res://Resources/Shaders/V3/MToonProp.gdshader")
const OUTLINE_SHADER := preload("res://Resources/Shaders/V3/MToonOutline.gdshader")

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

const OCCLUDED_ALPHA := 0.36

var _prop_mat: ShaderMaterial = null
var _outline_mat: ShaderMaterial = null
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

	var act_id: int = clampi(int(config.get("act_id", 2)), 1, 4)
	var surface_zones: Dictionary = config.get("surface_zones", {})
	var mech_center_set: Dictionary = config.get("mech_center_set", {})
	var seed_salt: int = int(config.get("seed_salt", 1))
	var shadow_tint: Color = config.get("shadow_tint", Color("#1F2D3A"))
	var low_props_only: bool = bool(config.get("low_props_only", false))

	_ensure_materials(shadow_tint)
	var slots := _match_slots(act_id, obstacle_cells, surface_zones, mech_center_set, seed_salt, low_props_only)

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
			if bool(slot["tall"]):
				_tall_entries.append({
					"mmi": mmi,
					"index": i,
					"footprint": slot["footprint"],
					"base_color": base_col,
					"faded": false,
				})
		batch_idx += 1

	_placed_count = slots.size()
	return {
		"prop_count": _placed_count,
		"draw_batches": batch_idx,
		"tall_count": _tall_entries.size(),
	}


## 当活跃实体位于高障碍北侧 1-2 格时触发屏幕空间 Dither 淡出，返回当前虚化的障碍件数。
func update_occlusion(active_cells: Array[Vector2i]) -> int:
	var faded_count := 0
	for entry: Dictionary in _tall_entries:
		var mmi := entry["mmi"] as MultiMeshInstance3D
		if mmi == null or not is_instance_valid(mmi) or mmi.multimesh == null:
			continue
		var fp: Array = entry["footprint"]
		var should_fade := false
		for ac: Vector2i in active_cells:
			for oc_v: Variant in fp:
				var oc: Vector2i = oc_v as Vector2i
				var dy := oc.y - ac.y
				if dy >= 1 and dy <= 2 and absi(oc.x - ac.x) <= 1:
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
	for m: Material in [_prop_mat, _outline_mat]:
		if m != null:
			out.append(m)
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


func _ensure_materials(shadow_tint: Color) -> void:
	if _outline_mat == null:
		_outline_mat = ShaderMaterial.new()
		_outline_mat.shader = OUTLINE_SHADER
		_outline_mat.set_shader_parameter("outline_width", 0.018)
		_outline_mat.set_shader_parameter("use_uv2_normal", true)

	if _prop_mat == null:
		_prop_mat = ShaderMaterial.new()
		_prop_mat.shader = PROP_SHADER
		_prop_mat.set_shader_parameter("base_color", Color.WHITE)
		_prop_mat.set_shader_parameter("struct_tex", Stage3DTextures.get_default_prop_struct_texture())
		_prop_mat.set_shader_parameter("noise_tex", Stage3DTextures.get_seamless_noise_texture())
		_prop_mat.set_shader_parameter("use_vertex_color", true)
		_prop_mat.next_pass = _outline_mat
	_prop_mat.set_shader_parameter("shadow_tint", shadow_tint)


func _match_slots(
	act_id: int,
	obstacle_cells: Array[Vector2i],
	surface_zones: Dictionary,
	mech_center_set: Dictionary,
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

	var occupied: Dictionary = {}
	var slots: Array[Dictionary] = []

	# Pass 1: 2x2 大型结构障碍
	for c: Vector2i in sorted:
		var fp: Array[Vector2i] = [c, c + Vector2i(1, 0), c + Vector2i(0, 1), c + Vector2i(1, 1)]
		if not _can_use(fp, obs_set, occupied, mech_center_set):
			continue
		var zone := _zone_of(fp, surface_zones)
		if act_id == 2 and zone == "asphalt":
			continue
		if DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2022) > 0.65:
			continue
		_mark(fp, occupied)
		var glb := _pick_2x2(act_id)
		slots.append(_make_slot(glb, Vector3(float(c.x) + 0.5, 0.0, float(c.y) + 0.5),
				_pick_cardinal_yaw(c, seed_salt), Vector3.ONE, fp, true, c, seed_salt))

	# Pass 2: 2x1 横向障碍
	for c: Vector2i in sorted:
		var fp: Array[Vector2i] = [c, c + Vector2i(1, 0)]
		if not _can_use(fp, obs_set, occupied, mech_center_set):
			continue
		var zone := _zone_of(fp, surface_zones)
		var pick := _pick_2x1(act_id, zone, c, seed_salt ^ 0x2010, low_props_only)
		_mark(fp, occupied)
		var yaw := 0.0 if DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2015) > 0.5 else PI
		slots.append(_make_slot(str(pick["glb"]), Vector3(float(c.x) + 0.5, 0.0, float(c.y)),
				yaw, Vector3.ONE, fp, bool(pick["tall"]), c, seed_salt))

	# Pass 3: 1x2 纵向障碍（旋转 90° 复用 2x1 资产）
	for c: Vector2i in sorted:
		var fp: Array[Vector2i] = [c, c + Vector2i(0, 1)]
		if not _can_use(fp, obs_set, occupied, mech_center_set):
			continue
		var zone := _zone_of(fp, surface_zones)
		var pick := _pick_2x1(act_id, zone, c, seed_salt ^ 0x2120, low_props_only)
		_mark(fp, occupied)
		var yaw := PI * 0.5 if DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2125) > 0.5 else -PI * 0.5
		slots.append(_make_slot(str(pick["glb"]), Vector3(float(c.x), 0.0, float(c.y) + 0.5),
				yaw, Vector3.ONE, fp, bool(pick["tall"]), c, seed_salt))

	# Pass 4: 1x1 单格障碍（稀疏高障碍留足间距，保持版面透气并可体验北侧 Dither）
	var tall_placed: Array[Vector2i] = []
	for c: Vector2i in sorted:
		if occupied.has(c):
			continue
		var fp: Array[Vector2i] = [c]
		_mark(fp, occupied)
		var zone := str(surface_zones.get(c, "sidewalk"))
		var far_from_tall := true
		for tp: Vector2i in tall_placed:
			if (tp - c).length() < 3.2:
				far_from_tall = false
				break
		var allow_tall := (not low_props_only) and (not mech_center_set.has(c)) and far_from_tall
		var pick := _pick_1x1(act_id, zone, c, seed_salt ^ 0x2111, allow_tall)
		if bool(pick["tall"]):
			tall_placed.append(c)
		var yaw := _pick_cardinal_yaw(c, seed_salt ^ 0x3333)
		slots.append(_make_slot(str(pick["glb"]), Vector3(float(c.x), 0.0, float(c.y)),
				yaw, Vector3.ONE, fp, bool(pick["tall"]), c, seed_salt))

	return slots


static func _pick_2x2(act_id: int) -> String:
	match act_id:
		1:
			return GLB_ACT1_MEGAROCKS_2X2
		3:
			return GLB_ACT3_GREENHOUSE_2X2
		4:
			return GLB_ACT4_POD_2X2
		_:
			return GLB_RUIN_2X2


static func _pick_2x1(act_id: int, zone: String, c: Vector2i, salt: int, low_props_only: bool) -> Dictionary:
	var r := DecorPreset.hash_01(c.x, c.y, salt)
	match act_id:
		1:
			if not low_props_only and r < 0.42:
				return {"glb": GLB_ACT1_STUMP_2X1, "tall": true}
			return {"glb": GLB_ACT1_LOG_2X1, "tall": false}
		3:
			return {"glb": GLB_ACT3_TURNSTILE_2X1 if r < 0.52 else GLB_ACT3_BENCH_2X1, "tall": false}
		4:
			return {"glb": GLB_ACT4_CABINET_2X1 if r < 0.54 else GLB_ACT4_INCUBATOR_2X1, "tall": false}
		_:
			if zone == "asphalt":
				return {"glb": GLB_GUARDRAIL_2X1 if r < 0.48 else GLB_BARRIER_2X1, "tall": false}
			if low_props_only:
				return {"glb": GLB_BARRIER_2X1, "tall": false}
			return {"glb": GLB_RUINWALL_2X1, "tall": true}


static func _pick_1x1(act_id: int, zone: String, c: Vector2i, salt: int, allow_tall: bool) -> Dictionary:
	var r := DecorPreset.hash_01(c.x, c.y, salt)
	match act_id:
		1:
			if allow_tall and r < 0.28:
				return {"glb": GLB_ACT1_TREE_1X1, "tall": true}
			if r < 0.56:
				return {"glb": GLB_ACT1_STUMP_1X1, "tall": false}
			if r < 0.84:
				return {"glb": GLB_ACT1_BOULDER_1X1, "tall": false}
			return {"glb": GLB_ACT1_SIGN_1X1, "tall": false}
		3:
			if allow_tall and r < 0.26:
				return {"glb": GLB_ACT3_STEEL_1X1, "tall": true}
			if r < 0.62:
				return {"glb": GLB_ACT3_PILLAR_1X1, "tall": false}
			return {"glb": GLB_ACT3_GRATE_1X1, "tall": false}
		4:
			if allow_tall and r < 0.28:
				return {"glb": GLB_ACT4_SERVER_1X1, "tall": true}
			if r < 0.64:
				return {"glb": GLB_ACT4_TERMINAL_1X1, "tall": false}
			return {"glb": GLB_ACT4_CRATE_1X1, "tall": false}
		_:
			if zone == "asphalt":
				return {"glb": GLB_BARRIER_1X1 if r < 0.62 else GLB_PILLAR_1X1, "tall": false}
			if allow_tall and r < 0.24:
				return {"glb": GLB_LAMP_1X1, "tall": true}
			if r < 0.52:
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


static func _can_use(fp: Array[Vector2i], obs_set: Dictionary, occupied: Dictionary, mech_center_set: Dictionary) -> bool:
	for c: Vector2i in fp:
		if not obs_set.has(c) or occupied.has(c) or mech_center_set.has(c):
			return false
	return true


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
