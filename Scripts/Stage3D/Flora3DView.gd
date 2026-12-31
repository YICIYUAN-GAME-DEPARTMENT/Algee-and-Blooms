class_name Flora3DView
extends RefCounted
## ============================================================================
## Flora3DView — V3 3D 动态植物机关视图（疯长粉花 3 阶段 + 花核 + 机关 B 绒冠惊羞花）
## ----------------------------------------------------------------------------
## 职责：
##   · 加载 Art3D/Flora/ 下 Blender 导出的半球法线 .glb，按品类走 MultiMeshInstance3D；
##   · 疯长粉花三阶段：row 0 最终范围微芽 / row 1 下次预警粉苞 / row 2 珊瑚粉 5 瓣花海；
##   · 3D 花核多态：未激活/负阶段蓝染缩苞 + 露珠轮数指示；已占格饱满盛放；
##   · 机关 B · 绒冠惊羞花（对齐 SHEET_06）：完整态暖乳白绒冠 + 暖白排斥光环 → 踩踏绒絮炸散 → 失效灰绿空萼。
## 不负责：
##   · 任何玩法规则/扩张/凋谢判定（由 Level 读 LevelState 派生格集传入）。
## 对外入口：attach / sync_mechanisms / sync_mech_cores / sync_wilting / pop_mech_cells
##           play_wilt_fx / set_reduced_motion / get_shared_materials / dispose
## ============================================================================

const GLB_PINK_RANGE := "res://Art3D/Flora/FLORA_Pink_Range_01.glb"
const GLB_PINK_BUD := "res://Art3D/Flora/FLORA_Pink_Bud_01.glb"
const GLB_PINK_BLOOM := "res://Art3D/Flora/FLORA_Pink_Bloom_01.glb"
const GLB_PINK_CORE_FLOOR := "res://Art3D/Flora/FLORA_Pink_CoreFloor_01.glb"
const GLB_PINK_CORE_OBS := "res://Art3D/Flora/FLORA_Pink_CoreObstacle_01.glb"
const GLB_PINK_CORE_DORMANT := "res://Art3D/Flora/FLORA_Pink_CoreDormant_01.glb"
const GLB_PINK_CORE_OBS_DORMANT := "res://Art3D/Flora/FLORA_Pink_CoreObstacleDormant_01.glb"
const GLB_MECHB_INTACT := "res://Art3D/Flora/FLORA_MechB_Intact_01.glb"
const GLB_MECHB_WILTED := "res://Art3D/Flora/FLORA_MechB_Wilted_01.glb"

var _host: Node = null
var _root: Node3D = null
var _shadow_tint := Color("#1F2D3A")
var _reduced_motion := false

var _flora_mat: ShaderMaterial = null
var _bud_mat: ShaderMaterial = null
var _range_mat: ShaderMaterial = null
var _vine_mat: ShaderMaterial = null
var _aura_mat: StandardMaterial3D = null
var _urgent_halo_mat: StandardMaterial3D = null

var _vine_mesh_node: MeshInstance3D = null
var _range_mmi: MultiMeshInstance3D = null
var _next_mmi: MultiMeshInstance3D = null
var _urgent_halo_mmi: MultiMeshInstance3D = null
var _claimed_mmi: MultiMeshInstance3D = null
var _wilting_intact_mmi: MultiMeshInstance3D = null
var _wilting_aura_mmi: MultiMeshInstance3D = null
var _wilting_wilted_mmi: MultiMeshInstance3D = null

var _core_root: Node3D = null
var _core_entries: Array[Dictionary] = []
var _last_intact_count := 0
var _last_wilted_count := 0
var _idle_time := 0.0
var _excluded_cells: Dictionary = {}
var _mech_centers: Array[Vector2i] = []
var _obstacle_heights: Dictionary = {}


func set_excluded_cells(excluded: Dictionary) -> void:
	_excluded_cells = excluded.duplicate()


func set_mech_centers(centers: Array[Vector2i]) -> void:
	_mech_centers = centers.duplicate()


func set_obstacle_heights(heights: Dictionary) -> void:
	_obstacle_heights = heights.duplicate()


func get_vine_vertex_count() -> int:
	if _vine_mesh_node == null or _vine_mesh_node.mesh == null:
		return 0
	var am := _vine_mesh_node.mesh as ArrayMesh
	if am == null or am.get_surface_count() == 0:
		return 0
	return am.surface_get_array_len(0)


func get_core_heights() -> Array[float]:
	var out: Array[float] = []
	for entry: Dictionary in _core_entries:
		var pivot := entry.get("pivot") as Node3D
		if pivot != null and is_instance_valid(pivot):
			out.append(pivot.position.y)
	return out


func attach(host: Node, root: Node3D, shadow_tint: Color) -> void:
	dispose()
	_host = host
	_root = root
	_shadow_tint = shadow_tint
	if _root == null:
		return
	_ensure_materials()

	var fallback_disc := CylinderMesh.new()
	fallback_disc.top_radius = 0.25; fallback_disc.bottom_radius = 0.26; fallback_disc.height = 0.04
	var fallback_sph := SphereMesh.new()
	fallback_sph.radius = 0.34; fallback_sph.height = 0.56

	_vine_mesh_node = MeshInstance3D.new()
	_vine_mesh_node.name = "FloraVineNetworkMesh"
	_vine_mesh_node.material_override = _vine_mat
	_vine_mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(_vine_mesh_node)

	_range_mmi = _create_mmi("FloraRangeMMI", Stage3DMeshLib.get_mesh(GLB_PINK_RANGE, fallback_disc), _range_mat, false)
	_next_mmi = _create_mmi("FloraNextMMI", Stage3DMeshLib.get_mesh(GLB_PINK_BUD, fallback_sph), _bud_mat, true)
	_claimed_mmi = _create_mmi("FloraClaimedMMI", Stage3DMeshLib.get_mesh(GLB_PINK_BLOOM, fallback_sph), _flora_mat, true)

	_wilting_intact_mmi = _create_mmi("WiltingIntactMMI", Stage3DMeshLib.get_mesh(GLB_MECHB_INTACT, fallback_sph), _flora_mat, true)
	_wilting_wilted_mmi = _create_mmi("WiltingWiltedMMI", Stage3DMeshLib.get_mesh(GLB_MECHB_WILTED, fallback_disc), _range_mat, false)

	var ring := TorusMesh.new()
	ring.inner_radius = 0.34
	ring.outer_radius = 0.44
	ring.rings = 16
	ring.ring_segments = 6
	_wilting_aura_mmi = _create_mmi("WiltingAuraMMI", ring, _aura_mat, false)
	_urgent_halo_mmi = _create_mmi("UrgencyHaloMMI", ring, _urgent_halo_mat, false)

	_core_root = Node3D.new()
	_core_root.name = "MechCores3D"
	_root.add_child(_core_root)


func sync_mechanisms(
	future_cells: Array[Vector2i],
	next_cells: Array[Vector2i],
	claimed_cells: Array[Vector2i],
	is_urgent: bool,
	reduced_motion: bool
) -> void:
	_reduced_motion = reduced_motion
	var filtered_future := _filter_excluded(future_cells)
	var filtered_next := _filter_excluded(next_cells)
	var filtered_claimed := _filter_excluded(claimed_cells)
	var center_set: Dictionary = {}
	for mc: Vector2i in _mech_centers:
		center_set[mc] = true
	var bloom_only: Array[Vector2i] = []
	for cc: Vector2i in filtered_claimed:
		if not center_set.has(cc):
			bloom_only.append(cc)
	_fill_mmi(_range_mmi, filtered_future, 0.005, 1.0, false)
	_fill_mmi(_next_mmi, filtered_next, 0.0, 1.08 if is_urgent else 1.0, true)
	var empty_u: Array[Vector2i] = []
	_fill_mmi(_urgent_halo_mmi, filtered_next if is_urgent else empty_u, 0.015, 0.96, false)
	_fill_mmi(_claimed_mmi, bloom_only, 0.0, 1.0, true)
	_rebuild_vine_network(filtered_future, filtered_next, filtered_claimed)
	sync_urgency(is_urgent, reduced_motion)


func _filter_excluded(cells: Array[Vector2i]) -> Array[Vector2i]:
	if _excluded_cells.is_empty():
		return cells
	var out: Array[Vector2i] = []
	for c: Vector2i in cells:
		if not _excluded_cells.has(c):
			out.append(c)
	return out


## 休眠花核露珠轻柔公转（减少动效时完全静止）。
func update_idle(delta: float, reduced_motion: bool) -> void:
	_reduced_motion = reduced_motion
	if reduced_motion or _core_entries.is_empty():
		return
	_idle_time += delta
	for entry: Dictionary in _core_entries:
		var pips := entry["pips"] as Node3D
		if pips != null and is_instance_valid(pips) and pips.visible:
			pips.rotation.y = _idle_time * 0.95
			pips.position.y = sin(_idle_time * 2.4) * 0.028


func sync_urgency(is_urgent: bool, reduced_motion: bool) -> void:
	_reduced_motion = reduced_motion
	Stage3DMToon.set_sway(_bud_mat, 0.045 if is_urgent else 0.020, 3.4 if is_urgent else 1.6, reduced_motion)
	Stage3DMToon.set_reduced_motion(_flora_mat, reduced_motion)


## 同步 3D 主花序视觉（地板版 vs 障碍寄生抱石垂藤版；休眠/负阶段染蓝缩苞 + 弧形露珠轮数指示）。
func sync_mech_cores(centers: Array[Vector2i], levels: Array, claimed_cells: Array[Vector2i]) -> void:
	if _core_root == null:
		return
	_mech_centers = centers.duplicate()
	var claimed_set: Dictionary = {}
	for c: Vector2i in claimed_cells:
		claimed_set[c] = true
	if _core_entries.size() != centers.size():
		_rebuild_core_nodes(centers)

	var fallback_sph := SphereMesh.new()
	var core_floor := Stage3DMeshLib.get_mesh(GLB_PINK_CORE_FLOOR, Stage3DMeshLib.get_mesh(GLB_PINK_BLOOM, fallback_sph))
	var core_obs := Stage3DMeshLib.get_mesh(GLB_PINK_CORE_OBS, core_floor)
	var dorm_floor := Stage3DMeshLib.get_mesh(GLB_PINK_CORE_DORMANT, Stage3DMeshLib.get_mesh(GLB_PINK_BUD, fallback_sph))
	var dorm_obs := Stage3DMeshLib.get_mesh(GLB_PINK_CORE_OBS_DORMANT, dorm_floor)
	for i in range(centers.size()):
		var entry: Dictionary = _core_entries[i]
		var c: Vector2i = centers[i]
		var on_obs: bool = _obstacle_heights.has(c)
		var base_y: float = maxf(float(_obstacle_heights[c]) - 0.04, 0.12) if on_obs else 0.0
		var pivot := entry["pivot"] as Node3D
		pivot.position = Board3DAssembler.cell_to_world(c, base_y)
		var lv: int = int(levels[i]) if i < levels.size() else 0
		var is_awake: bool = (lv >= 0) if on_obs else (claimed_set.has(c) and lv >= 0)
		var body := entry["body"] as MeshInstance3D
		var pips_root := entry["pips"] as Node3D
		if is_awake:
			body.mesh = core_obs if on_obs else core_floor
			body.scale = Vector3.ONE
			body.material_override = _flora_mat
			pips_root.visible = false
		else:
			body.mesh = dorm_obs if on_obs else dorm_floor
			body.scale = Vector3.ONE
			var dorm_mat := entry["dorm_mat"] as ShaderMaterial
			var cool_t := clampf(float(absi(mini(lv, 0))) / 5.0, 0.28, 1.0)
			var base_tint := Color(1.0, 0.92, 0.94).lerp(Color(0.56, 0.72, 0.96), cool_t)
			Stage3DMToon.set_base_color(dorm_mat, base_tint)
			body.material_override = dorm_mat
			pips_root.position.y = 0.22 if on_obs else 0.08
			_sync_dormant_pips(pips_root, absi(mini(lv, 0)))


## 同步机关 B · 绒冠惊羞花双 MultiMesh（完好暖乳白绒冠+排斥光环 vs 失效灰绿空花萼）。
func sync_wilting(initial_cells: Array[Vector2i], wilted_cells: Array[Vector2i]) -> void:
	var wilted_set: Dictionary = {}
	for c: Vector2i in wilted_cells:
		wilted_set[c] = true
	var intact: Array[Vector2i] = []
	var wilted: Array[Vector2i] = []
	for c: Vector2i in initial_cells:
		if wilted_set.has(c):
			wilted.append(c)
		else:
			intact.append(c)
	_last_intact_count = intact.size()
	_last_wilted_count = wilted.size()
	_fill_mmi(_wilting_intact_mmi, intact, 0.0, 1.0, true)
	_fill_mmi(_wilting_aura_mmi, intact, 0.014, 1.0, false)
	_fill_mmi(_wilting_wilted_mmi, wilted, 0.004, 1.0, true)


## 新增占格 3D 弹性弹出反馈与轻珊瑚粉孢子粒子。
func pop_mech_cells(cells: Array, grow_anim_sec: float, reduced_motion: bool) -> void:
	if cells.is_empty() or _root == null or _host == null or reduced_motion:
		return
	var filtered: Array[Vector2i] = []
	for raw_c: Variant in cells:
		var cv: Vector2i = raw_c as Vector2i
		if not _excluded_cells.has(cv):
			filtered.append(cv)
	if filtered.is_empty():
		return
	var dur := maxf(grow_anim_sec, 0.14)
	var bloom_mesh := Stage3DMeshLib.get_mesh(GLB_PINK_BLOOM, SphereMesh.new())
	var max_pops := mini(filtered.size(), 12)
	for i in range(max_pops):
		var c: Vector2i = filtered[i]
		var pop := MeshInstance3D.new()
		pop.mesh = bloom_mesh
		pop.material_override = _flora_mat
		pop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		pop.position = Board3DAssembler.cell_to_world(c, 0.02)
		pop.scale = Vector3.ONE * 0.25
		_root.add_child(pop)
		var tw := pop.create_tween()
		tw.tween_property(pop, "scale", Vector3.ONE * 1.16, dur * 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		tw.tween_property(pop, "scale", Vector3.ONE, dur * 0.5)
		tw.tween_callback(pop.queue_free)


## 机关 B 踩踏惊散瞬间：暖乳白绒絮 + 淡鹅黄护瓣 3D 粒子向外炸散。
func play_wilt_fx(cell: Vector2i, reduced_motion: bool) -> void:
	if reduced_motion or _root == null or _host == null:
		return
	var origin := Board3DAssembler.cell_to_world(cell, 0.28)
	var puff_mesh := SphereMesh.new()
	puff_mesh.radius = 0.065
	puff_mesh.height = 0.13
	puff_mesh.radial_segments = 6
	puff_mesh.rings = 3
	var puff_mat := StandardMaterial3D.new()
	puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff_mat.albedo_color = Color("#F5E6D0")
	var petal_mat := StandardMaterial3D.new()
	petal_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	petal_mat.albedo_color = Color("#F7E8B5")

	for i in range(16):
		var ang := TAU * float(i) / 16.0 + float(i % 3) * 0.14
		var p := MeshInstance3D.new()
		p.mesh = puff_mesh
		p.material_override = puff_mat if (i % 3 != 0) else petal_mat
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var r0 := 0.08 + float(i % 4) * 0.04
		var start_p := origin + Vector3(cos(ang) * r0, float(i % 3) * 0.05, sin(ang) * r0)
		p.position = start_p
		p.scale = Vector3.ONE * (0.72 + float(i % 4) * 0.18)
		_root.add_child(p)
		var dist := 0.44 + float(i % 4) * 0.15
		var swirl_ang := ang + (0.65 if (i % 2 == 0) else -0.55)
		var target := origin + Vector3(cos(swirl_ang) * dist, 0.42 + float(i % 3) * 0.18, sin(swirl_ang) * dist)
		var dur := 0.36 + float(i % 3) * 0.08
		var tw := p.create_tween().set_parallel(true)
		tw.tween_property(p, "position", target, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(p, "scale", Vector3.ONE * 0.01, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		tw.chain().tween_callback(p.queue_free)


func set_reduced_motion(enabled: bool) -> void:
	_reduced_motion = enabled
	for mat: ShaderMaterial in [_flora_mat, _bud_mat, _range_mat]:
		Stage3DMToon.set_reduced_motion(mat, enabled)


func get_wilting_counts() -> Vector2i:
	return Vector2i(_last_intact_count, _last_wilted_count)


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_flora_mat, _bud_mat, _range_mat, _vine_mat, _aura_mat, _urgent_halo_mat]:
		if m != null:
			out.append(m)
	return out


func dispose() -> void:
	_core_entries.clear()
	_last_intact_count = 0
	_last_wilted_count = 0
	_idle_time = 0.0
	for node: Node in [_vine_mesh_node, _range_mmi, _next_mmi, _urgent_halo_mmi, _claimed_mmi, _wilting_intact_mmi, _wilting_aura_mmi, _wilting_wilted_mmi, _core_root]:
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	_vine_mesh_node = null
	_range_mmi = null
	_next_mmi = null
	_urgent_halo_mmi = null
	_claimed_mmi = null
	_wilting_intact_mmi = null
	_wilting_aura_mmi = null
	_wilting_wilted_mmi = null
	_core_root = null


func _ensure_materials() -> void:
	# 活体 3D 植物使用真 MToon 管线：关闭自收影（_ReceiveShadowRate=0）根除穿插子面黑斑，仍投射干净硬影，
	# 并与 next_pass 描边严格同步摇曳，彻底杜绝摇曳穿模。
	if _flora_mat == null:
		_flora_mat = Stage3DMToon.make_material({
			"shadow_tint": _shadow_tint,
			"receive_shadow_rate": 0.0,
			"shading_grade_rate": 0.35,
			"shade_toony": 0.96,
			"shade_shift": 0.02,
			"rim_color": Color(0.24, 0.21, 0.19, 1.0),
			"rim_power": 3.5,
			"rim_mix": 0.65,
			"outline_width": Stage3DMToon.OUTLINE_FLORA,
			"use_uv2_normal": true,
			"sway_amp": 0.018,
			"sway_speed": 1.6,
			"reduced_motion": _reduced_motion,
		})
	else:
		Stage3DMToon.set_shade_tint(_flora_mat, _shadow_tint)

	if _bud_mat == null:
		_bud_mat = Stage3DMToon.make_material({
			"shadow_tint": _shadow_tint,
			"receive_shadow_rate": 0.0,
			"shading_grade_rate": 0.35,
			"shade_toony": 0.96,
			"shade_shift": 0.02,
			"rim_color": Color(0.26, 0.22, 0.20, 1.0),
			"rim_power": 3.2,
			"rim_mix": 0.65,
			"outline_width": Stage3DMToon.OUTLINE_SUBTLE,
			"use_uv2_normal": true,
			"sway_amp": 0.020,
			"sway_speed": 1.6,
			"reduced_motion": _reduced_motion,
		})
	else:
		Stage3DMToon.set_shade_tint(_bud_mat, _shadow_tint)

	var petal_tex := Stage3DTextures.load_optional_texture(SceneTheme3D.TEX_BRUSH_PETAL)
	Stage3DMToon.set_surface_textures(_flora_mat, petal_tex, petal_tex)
	Stage3DMToon.set_surface_textures(_bud_mat, petal_tex, petal_tex)

	if _range_mat == null:
		_range_mat = Stage3DMToon.make_material({
			"shadow_tint": _shadow_tint,
			"receive_shadow_rate": 0.25,
			"shading_grade_rate": 0.25,
			"outline_width": 0.0,
			"use_uv2_normal": true,
			"sway_amp": 0.0,
			"reduced_motion": _reduced_motion,
		})
	else:
		Stage3DMToon.set_shade_tint(_range_mat, _shadow_tint)

	if _vine_mat == null:
		_vine_mat = Stage3DMToon.make_material({
			"color": Color.WHITE,
			"shadow_tint": _shadow_tint,
			"receive_shadow_rate": 0.35,
			"shading_grade_rate": 0.25,
			"outline_width": 0.0,
			"use_uv2_normal": false,
			"use_vertex_color": true,
			"use_dither": false,
			"sway_amp": 0.0,
			"reduced_motion": _reduced_motion,
		})
	else:
		Stage3DMToon.set_shade_tint(_vine_mat, _shadow_tint)

	if _aura_mat == null:
		_aura_mat = StandardMaterial3D.new()
		_aura_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_aura_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_aura_mat.albedo_color = Color(0.96, 0.91, 0.78, 0.28)

	if _urgent_halo_mat == null:
		_urgent_halo_mat = StandardMaterial3D.new()
		_urgent_halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_urgent_halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_urgent_halo_mat.albedo_color = Color(0.95, 0.36, 0.44, 0.44)


func _create_mmi(node_name: String, mesh: Mesh, mat: Material, cast_shadow: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(mmi)
	return mmi


func _fill_mmi(mmi: MultiMeshInstance3D, cells: Array[Vector2i], y_pos: float, scale_s: float, random_yaw: bool) -> void:
	if mmi == null or mmi.multimesh == null:
		return
	var mm := mmi.multimesh
	mm.instance_count = cells.size()
	for i in range(cells.size()):
		var c := cells[i]
		var yaw := DecorPreset.hash_01(c.x, c.y, 0x51A9) * TAU if random_yaw else 0.0
		var s := scale_s * (0.94 + DecorPreset.hash_01(c.x, c.y, 0x7713) * 0.12)
		var xf := Transform3D(Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled(Vector3.ONE * s), Board3DAssembler.cell_to_world(c, y_pos))
		mm.set_instance_transform(i, xf)


func _rebuild_core_nodes(centers: Array[Vector2i]) -> void:
	for ch in _core_root.get_children():
		ch.queue_free()
	_core_entries.clear()
	for i in range(centers.size()):
		var c := centers[i]
		var pivot := Node3D.new()
		pivot.name = "Core_%d" % i
		pivot.position = Board3DAssembler.cell_to_world(c, 0.02)
		var body := MeshInstance3D.new()
		body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		pivot.add_child(body)
		var pips := Node3D.new()
		pips.name = "DormantPips"
		pivot.add_child(pips)
		_core_root.add_child(pivot)
		var dorm_mat := Stage3DMToon.make_material({
			"shadow_tint": _shadow_tint,
			"receive_shadow_rate": 0.0,
			"outline_width": Stage3DMToon.OUTLINE_FLORA,
			"use_uv2_normal": true,
			"sway_amp": 0.016,
			"reduced_motion": _reduced_motion,
		})
		_core_entries.append({"pivot": pivot, "body": body, "pips": pips, "dorm_mat": dorm_mat})


func _sync_dormant_pips(pips_root: Node3D, remaining: int) -> void:
	for ch in pips_root.get_children():
		ch.queue_free()
	if remaining <= 0:
		pips_root.visible = false
		return
	pips_root.visible = true
	var count := mini(remaining, 5)
	var pip_mesh := SphereMesh.new()
	pip_mesh.radius = 0.055
	pip_mesh.height = 0.11
	pip_mesh.radial_segments = 6
	pip_mesh.rings = 3
	var pip_mat := StandardMaterial3D.new()
	pip_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pip_mat.albedo_color = Color("#F0928E") if remaining == 1 else Color("#6FA8DC")
	for i in range(count):
		var t := (float(i) - float(count - 1) * 0.5) * 0.42
		var mi := MeshInstance3D.new()
		mi.mesh = pip_mesh
		mi.material_override = pip_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3(sin(t) * 0.36, 0.08, cos(t) * 0.36)
		pips_root.add_child(mi)


## 从主花序出发沿蔓延格与预警格 BFS 构建连续贴地 3D 藤蔓网（1 DrawCall）。
func _rebuild_vine_network(
	future_cells: Array[Vector2i],
	next_cells: Array[Vector2i],
	claimed_cells: Array[Vector2i]
) -> void:
	if _vine_mesh_node == null:
		return
	var spread_set: Dictionary = {}
	for c: Vector2i in future_cells:
		spread_set[c] = true
	for c: Vector2i in next_cells:
		spread_set[c] = true
	if spread_set.is_empty():
		_vine_mesh_node.mesh = null
		return

	var traversable: Dictionary = spread_set.duplicate()
	for c: Vector2i in claimed_cells:
		traversable[c] = true
	for mc: Vector2i in _mech_centers:
		traversable[mc] = true

	var dist: Dictionary = {}
	var queue: Array[Vector2i] = []
	for mc: Vector2i in _mech_centers:
		if not dist.has(mc):
			dist[mc] = 0
			queue.append(mc)
	for cc: Vector2i in claimed_cells:
		if not dist.has(cc):
			dist[cc] = 1
			queue.append(cc)

	var dirs: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]
	var head := 0
	while head < queue.size():
		var cur: Vector2i = queue[head]
		head += 1
		var nd: int = int(dist[cur]) + 1
		for d: Vector2i in dirs:
			var nb: Vector2i = cur + d
			if traversable.has(nb) and not dist.has(nb):
				dist[nb] = nd
				queue.append(nb)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var has_geom := false
	var col_edge := Color("#355B40")
	var col_ridge := Color("#55865E")
	var col_tip := Color("#6C9B70")
	var y_base := 0.018

	for raw_c: Variant in spread_set.keys():
		var c: Vector2i = raw_c as Vector2i
		var my_d: int = int(dist.get(c, 999))
		var best_parent := c
		var best_pd := my_d
		var best_hash := 999.0
		for d: Vector2i in dirs:
			var nb: Vector2i = c + d
			if dist.has(nb):
				var pd: int = int(dist[nb])
				var h := DecorPreset.hash_01(nb.x, nb.y, c.x * 31 + c.y * 17)
				if pd < best_pd or (pd == best_pd and pd < my_d and h < best_hash):
					best_pd = pd
					best_parent = nb
					best_hash = h
		if best_parent != c:
			var p0 := Board3DAssembler.cell_to_world(best_parent, y_base)
			var p1 := Board3DAssembler.cell_to_world(c, y_base)
			var chord := p1 - p0
			var perp := Vector3(-chord.z, 0.0, chord.x).normalized()
			var bend := (DecorPreset.hash_01(c.x, c.y, 0x71E1) - 0.5) * 0.28
			_add_vine_ribbon(st, p0, p1, perp * bend, 0.095, 0.056, 0.032, col_edge, col_ridge, col_tip)
			has_geom = true
		# 格内两根纤细岔须增强手绘匍匐植物感
		var origin := Board3DAssembler.cell_to_world(c, y_base + 0.002)
		for k in range(2):
			var ang := DecorPreset.hash_01(c.x, c.y, 0x82A0 + k * 13) * TAU
			var len_t := 0.26 + DecorPreset.hash_01(c.x, c.y, 0x91C3 + k * 7) * 0.16
			var end_p := origin + Vector3(cos(ang) * len_t, 0.0, sin(ang) * len_t)
			var tperp := Vector3(-sin(ang), 0.0, cos(ang)) * (0.075 if k == 0 else -0.075)
			_add_vine_ribbon(st, origin, end_p, tperp, 0.048, 0.022, 0.020, col_edge, col_ridge, col_tip)
			has_geom = true

	_vine_mesh_node.mesh = st.commit() if has_geom else null


static func _emit_up_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color, n_hint: Vector3) -> void:
	# Godot 4 默认顺时针（CW）为正面：(c - a) × (b - a) 与 +Y/外法线同向才不会被背面剔除
	if (c - a).cross(b - a).y >= 0.0:
		st.set_color(ca); st.set_normal(n_hint); st.add_vertex(a)
		st.set_color(cb); st.set_normal(n_hint); st.add_vertex(b)
		st.set_color(cc); st.set_normal(n_hint); st.add_vertex(c)
	else:
		st.set_color(ca); st.set_normal(n_hint); st.add_vertex(a)
		st.set_color(cc); st.set_normal(n_hint); st.add_vertex(c)
		st.set_color(cb); st.set_normal(n_hint); st.add_vertex(b)


static func _add_vine_ribbon(
	st: SurfaceTool,
	p0: Vector3,
	p1: Vector3,
	bend_vec: Vector3,
	w0: float,
	w1: float,
	arch_h: float,
	c_edge: Color,
	c_ridge: Color,
	c_tip: Color
) -> void:
	# 3 段拱形贴地藤蔓半管（左脚 -> 左肩 -> 右肩 -> 右脚），立体饱满且全部严格朝上（CW +Y）
	var prof_x: Array[float] = [-1.0, -0.45, 0.45, 1.0]
	var prof_y: Array[float] = [0.0, 0.90, 0.90, 0.0]
	var segs := 5
	for i in range(segs):
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var a := p0.lerp(p1, t0) + bend_vec * sin(t0 * PI)
		var b := p0.lerp(p1, t1) + bend_vec * sin(t1 * PI)
		var dir := b - a
		dir.y = 0.0
		if dir.length_squared() < 0.00001:
			continue
		var side := Vector3(-dir.z, 0.0, dir.x).normalized()
		var wa := lerpf(w0, w1, t0) * 0.5
		var wb := lerpf(w0, w1, t1) * 0.5
		var ha := lerpf(arch_h, arch_h * 0.68, t0)
		var hb := lerpf(arch_h, arch_h * 0.68, t1)
		var ridge_a := c_ridge.lerp(c_tip, t0)
		var ridge_b := c_ridge.lerp(c_tip, t1)
		for k in range(3):
			var p00 := a + side * (wa * prof_x[k]) + Vector3(0.0, ha * prof_y[k], 0.0)
			var p01 := a + side * (wa * prof_x[k + 1]) + Vector3(0.0, ha * prof_y[k + 1], 0.0)
			var p10 := b + side * (wb * prof_x[k]) + Vector3(0.0, hb * prof_y[k], 0.0)
			var p11 := b + side * (wb * prof_x[k + 1]) + Vector3(0.0, hb * prof_y[k + 1], 0.0)
			var col_a0 := c_edge if (k == 0) else ridge_a
			var col_a1 := c_edge if (k + 1 == 3) else ridge_a
			var col_b0 := c_edge if (k == 0) else ridge_b
			var col_b1 := c_edge if (k + 1 == 3) else ridge_b
			var n_hint := Vector3.UP if k == 1 else (Vector3.UP + side * (-0.38 if k == 0 else 0.38)).normalized()
			_emit_up_tri(st, p00, p01, p11, col_a0, col_a1, col_b1, n_hint)
			_emit_up_tri(st, p00, p11, p10, col_a0, col_b1, col_b0, n_hint)
