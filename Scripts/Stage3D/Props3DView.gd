class_name Props3DView
extends RefCounted
## ============================================================================
## Props3DView — 第 2 幕 3D 分区无机障碍 MultiMesh 与北侧 Dither 遮挡透视
## ----------------------------------------------------------------------------
## 职责：
##   · 沿用有序多格覆盖栈（2x2 -> 2x1 -> 1x2 -> 1x1）与地表分区（asphalt / curb / sidewalk）；
##   · 按品类从 Art3D/Act2_Overpass/*.glb 加载低模并合并入 MultiMeshInstance3D（每类 1 DrawCall）；
##   · 挂载 MToonProp + UV2 平滑法线炭墨描边，严守静态障碍禁大朵珊瑚粉花与零动物红线；
##   · 当活跃实体位于高障碍（路灯/断墙/2x2残骸）北侧 1-2 格时，通过实例 COLOR.a=0.36 触发 Dither 虚化。
## 不负责：
##   · 任何可走/障碍玩法规则判定（由 C# RuleState 唯一决定）。
## 对外入口：build / update_occlusion / get_shared_materials / get_prop_count / dispose
## ============================================================================

const PROP_SHADER := preload("res://Resources/Shaders/V3/MToonProp.gdshader")
const OUTLINE_SHADER := preload("res://Resources/Shaders/V3/MToonOutline.gdshader")

const GLB_RUIN_2X2 := "res://Art3D/Act2_Overpass/PROP_Act2_Ruin_2x2.glb"
const GLB_BARRIER_2X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Barrier_2x1.glb"
const GLB_GUARDRAIL_2X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Guardrail_2x1.glb"
const GLB_RUINWALL_2X1 := "res://Art3D/Act2_Overpass/PROP_Act2_RuinWall_2x1.glb"
const GLB_LAMP_1X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Lamp_1x1.glb"
const GLB_BARRIER_1X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Barrier_1x1.glb"
const GLB_PILLAR_1X1 := "res://Art3D/Act2_Overpass/PROP_Act2_Pillar_1x1.glb"
const GLB_EBOX_1X1 := "res://Art3D/Act2_Overpass/PROP_Act2_EBox_1x1.glb"

const OCCLUDED_ALPHA := 0.36

var _prop_mat: ShaderMaterial = null
var _outline_mat: ShaderMaterial = null
var _container: Node3D = null
var _tall_entries: Array[Dictionary] = []
var _placed_count := 0


## 按障碍格与地表分区确定性装配 3D MultiMesh 障碍；返回 {prop_count, draw_batches, tall_count}。
func build(root: Node3D, config: Dictionary) -> Dictionary:
	dispose(root)
	if root == null:
		return {"prop_count": 0, "draw_batches": 0, "tall_count": 0}

	var obstacle_cells: Array[Vector2i] = []
	obstacle_cells.assign(config.get("obstacle_cells", []))
	if obstacle_cells.is_empty():
		return {"prop_count": 0, "draw_batches": 0, "tall_count": 0}

	var surface_zones: Dictionary = config.get("surface_zones", {})
	var mech_center_set: Dictionary = config.get("mech_center_set", {})
	var seed_salt: int = int(config.get("seed_salt", 1))
	var shadow_tint: Color = config.get("shadow_tint", Color("#1F2D3A"))
	var low_props_only: bool = bool(config.get("low_props_only", false))

	_ensure_materials(shadow_tint)
	var slots := _match_slots(obstacle_cells, surface_zones, mech_center_set, seed_salt, low_props_only)

	_container = Node3D.new()
	_container.name = "Props3DContainer"
	root.add_child(_container)

	var buckets: Dictionary = {} # glb_path -> Array[Dictionary]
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

	# Pass 1: 2x2 桥面倾塌残骸（人行道区优先，且不压在机关核心格上）
	for c: Vector2i in sorted:
		var fp: Array[Vector2i] = [c, c + Vector2i(1, 0), c + Vector2i(0, 1), c + Vector2i(1, 1)]
		if not _can_use(fp, obs_set, occupied, mech_center_set):
			continue
		var zone := _zone_of(fp, surface_zones)
		if zone == "asphalt":
			continue
		if DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2022) > 0.65:
			continue
		_mark(fp, occupied)
		slots.append(_make_slot(GLB_RUIN_2X2, Vector3(float(c.x) + 0.5, 0.0, float(c.y) + 0.5),
				_pick_cardinal_yaw(c, seed_salt), Vector3.ONE, fp, true, c, seed_salt))

	# Pass 2: 2x1 横向障碍（柏油→隔离墩/护栏；人行道→断墙）
	for c: Vector2i in sorted:
		var fp: Array[Vector2i] = [c, c + Vector2i(1, 0)]
		if not _can_use(fp, obs_set, occupied, mech_center_set):
			continue
		var zone := _zone_of(fp, surface_zones)
		var r := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2010)
		var glb := GLB_RUINWALL_2X1
		var is_tall := true
		if zone == "asphalt":
			glb = GLB_GUARDRAIL_2X1 if r < 0.48 else GLB_BARRIER_2X1
			is_tall = false
		elif low_props_only:
			glb = GLB_BARRIER_2X1
			is_tall = false
		_mark(fp, occupied)
		var yaw := 0.0 if DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2015) > 0.5 else PI
		slots.append(_make_slot(glb, Vector3(float(c.x) + 0.5, 0.0, float(c.y)), yaw, Vector3.ONE, fp, is_tall, c, seed_salt))

	# Pass 3: 1x2 纵向障碍（旋转 90° 复用 2x1 资产）
	for c: Vector2i in sorted:
		var fp: Array[Vector2i] = [c, c + Vector2i(0, 1)]
		if not _can_use(fp, obs_set, occupied, mech_center_set):
			continue
		var zone := _zone_of(fp, surface_zones)
		var glb := GLB_BARRIER_2X1 if (zone == "asphalt" or low_props_only) else GLB_RUINWALL_2X1
		var is_tall := (glb == GLB_RUINWALL_2X1)
		_mark(fp, occupied)
		var yaw := PI * 0.5 if DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2125) > 0.5 else -PI * 0.5
		slots.append(_make_slot(glb, Vector3(float(c.x), 0.0, float(c.y) + 0.5), yaw, Vector3.ONE, fp, is_tall, c, seed_salt))

	# Pass 4: 1x1 单格障碍（路灯低频稀疏出现在人行道/路沿，触发 Dither 透视体验）
	var lamp_placed: Array[Vector2i] = []
	for c: Vector2i in sorted:
		if occupied.has(c):
			continue
		var fp: Array[Vector2i] = [c]
		_mark(fp, occupied)
		var zone := str(surface_zones.get(c, "sidewalk"))
		var r := DecorPreset.hash_01(c.x, c.y, seed_salt ^ 0x2111)
		var glb := GLB_PILLAR_1X1
		var is_tall := false
		if zone == "asphalt":
			glb = GLB_BARRIER_1X1 if r < 0.62 else GLB_PILLAR_1X1
		else:
			var far_from_lamp := true
			for lp: Vector2i in lamp_placed:
				if (lp - c).length() < 3.5:
					far_from_lamp = false
					break
			if not low_props_only and not mech_center_set.has(c) and far_from_lamp and r < 0.24:
				glb = GLB_LAMP_1X1
				is_tall = true
				lamp_placed.append(c)
			elif r < 0.52:
				glb = GLB_EBOX_1X1
			elif r < 0.78:
				glb = GLB_PILLAR_1X1
			else:
				glb = GLB_BARRIER_1X1
		var yaw := _pick_cardinal_yaw(c, seed_salt ^ 0x3333)
		slots.append(_make_slot(glb, Vector3(float(c.x), 0.0, float(c.y)), yaw, Vector3.ONE, fp, is_tall, c, seed_salt))

	return slots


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
