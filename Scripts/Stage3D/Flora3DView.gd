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
const GLB_MECHB_INTACT := "res://Art3D/Flora/FLORA_MechB_Intact_01.glb"
const GLB_MECHB_WILTED := "res://Art3D/Flora/FLORA_MechB_Wilted_01.glb"

var _host: Node = null
var _root: Node3D = null
var _shadow_tint := Color("#1F2D3A")
var _reduced_motion := false

var _flora_mat: ShaderMaterial = null
var _bud_mat: ShaderMaterial = null
var _range_mat: ShaderMaterial = null
var _aura_mat: StandardMaterial3D = null
var _urgent_halo_mat: StandardMaterial3D = null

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


func set_excluded_cells(excluded: Dictionary) -> void:
	_excluded_cells = excluded.duplicate()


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
	_fill_mmi(_range_mmi, filtered_future, 0.005, 1.0, false)
	_fill_mmi(_next_mmi, filtered_next, 0.0, 1.08 if is_urgent else 1.0, true)
	var empty_u: Array[Vector2i] = []
	_fill_mmi(_urgent_halo_mmi, filtered_next if is_urgent else empty_u, 0.015, 0.96, false)
	_fill_mmi(_claimed_mmi, claimed_cells, 0.0, 1.0, true)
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


## 同步 3D 花核视觉（休眠/负阶段染蓝缩苞 + 弧形露珠轮数指示；已占格盛放花核）。
func sync_mech_cores(centers: Array[Vector2i], levels: Array, claimed_cells: Array[Vector2i]) -> void:
	if _core_root == null:
		return
	var claimed_set: Dictionary = {}
	for c: Vector2i in claimed_cells:
		claimed_set[c] = true
	if _core_entries.size() != centers.size():
		_rebuild_core_nodes(centers)

	var bud_mesh := Stage3DMeshLib.get_mesh(GLB_PINK_BUD, SphereMesh.new())
	var bloom_mesh := Stage3DMeshLib.get_mesh(GLB_PINK_BLOOM, SphereMesh.new())
	for i in range(centers.size()):
		var entry: Dictionary = _core_entries[i]
		var lv: int = int(levels[i]) if i < levels.size() else 0
		var is_claimed: bool = claimed_set.has(centers[i])
		var body := entry["body"] as MeshInstance3D
		var pips_root := entry["pips"] as Node3D
		if is_claimed and lv >= 0:
			body.mesh = bloom_mesh
			body.scale = Vector3.ONE * 1.14
			body.material_override = _flora_mat
			pips_root.visible = false
		else:
			body.mesh = bud_mesh
			body.scale = Vector3.ONE * 1.05
			var dorm_mat := entry["dorm_mat"] as ShaderMaterial
			var cool_t := clampf(float(absi(mini(lv, 0))) / 5.0, 0.25, 1.0)
			var base_tint := Color(1.0, 0.92, 0.94).lerp(Color(0.56, 0.72, 0.96), cool_t)
			Stage3DMToon.set_base_color(dorm_mat, base_tint)
			body.material_override = dorm_mat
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
	var dur := maxf(grow_anim_sec, 0.14)
	var bloom_mesh := Stage3DMeshLib.get_mesh(GLB_PINK_BLOOM, SphereMesh.new())
	var max_pops := mini(cells.size(), 12)
	for i in range(max_pops):
		var c: Vector2i = cells[i] as Vector2i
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
	for m: Material in [_flora_mat, _bud_mat, _range_mat, _aura_mat, _urgent_halo_mat]:
		if m != null:
			out.append(m)
	return out


func dispose() -> void:
	_core_entries.clear()
	_last_intact_count = 0
	_last_wilted_count = 0
	_idle_time = 0.0
	for node: Node in [_range_mmi, _next_mmi, _urgent_halo_mmi, _claimed_mmi, _wilting_intact_mmi, _wilting_aura_mmi, _wilting_wilted_mmi, _core_root]:
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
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
