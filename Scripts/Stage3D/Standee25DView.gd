class_name Standee25DView
extends RefCounted
## ============================================================================
## Standee25DView — V3 2.5D 纸艺希望阵营 5 部件视图（投受分离 + 形状法线）
## ----------------------------------------------------------------------------
## 职责：
##   · 直接复用现有 Algee-all.png / Charlie-Default.png / Goal-Flower.png / pental.png；
##   · 按定案倾斜角防穿北墙：阿吉 12°、终点蓝花 12°、查理 28°、花瓣 XZ 平铺；
##   · 严格执行投受分离（立牌本体 cast_shadow=OFF，独立低模代理体 SHADOWS_ONLY）；
##   · 省电档自动隐藏代理体并切换为贴地偏色接触影；
##   · 内嵌连续管道 UmbilicalRibbon3D 统一调度。
## 不负责：
##   · 任何玩法规则判定。
## 对外入口：attach / setup_entities / sync_player / remove_food / update_idle
##           set_quality_preset / set_reduced_motion / get_shared_materials / dispose
## ============================================================================

const STANDEE_SHADER := preload("res://Resources/Shaders/V3/Standee25D.gdshader")
const ALGEE_TEX := preload("res://Art/Sprites/Algee-all.png")
const CHARLIE_TEX := preload("res://Art/Sprites/Charlie-Default.png")
const GOAL_TEX := preload("res://Art/Sprites/Goal-Flower.png")
const PETAL_TEX := preload("res://Art/Sprites/pental.png")

const ALGEE_TILT_DEG := -20.0
const GOAL_TILT_DEG := -24.0
const CHARLIE_TILT_DEG := -28.0
const TACTICAL_STANDEE_TILT_DEG := -72.0
const ALGEE_HEIGHT_COMP := 1.15
const GOAL_HEIGHT_COMP := 1.09
const ALGEE_Z_FRONT_OF_PIPE := 0.28
const ALGEE_Z_BEHIND_PIPE := -0.06
const WALK_TWEEN_SEC := 0.11
const FLIP_TWEEN_SEC := 0.10
const IDLE_FRAME_DELAY := 0.35

var _host: Node = null
var _root: Node3D = null
var _shadow_tint: Color = Color("#2A3328")
var _use_shadow_proxies := true
var _reduced_motion := false

var _algee_pivot: Node3D = null
var _algee_face: Node3D = null
var _algee_mesh: MeshInstance3D = null
var _algee_proxy: MeshInstance3D = null
var _algee_blob: MeshInstance3D = null
var _algee_mat: ShaderMaterial = null
var _algee_dir_row: int = 0
var _algee_col: int = 2
var _algee_idle_seq: int = 0
var _algee_move_tween: Tween = null
var _algee_flip_tween: Tween = null

var _charlie_pivot: Node3D = null
var _charlie_face: Node3D = null
var _charlie_mesh: MeshInstance3D = null
var _charlie_proxy: MeshInstance3D = null
var _charlie_blob: MeshInstance3D = null
var _charlie_mat: ShaderMaterial = null
var _charlie_recoil_tween: Tween = null

var _goal_pivot: Node3D = null
var _goal_face: Node3D = null
var _goal_mesh: MeshInstance3D = null
var _goal_proxy: MeshInstance3D = null
var _goal_blob: MeshInstance3D = null
var _goal_mat: ShaderMaterial = null

var _petal_mat: ShaderMaterial = null
var _petal_nodes: Dictionary = {} # Vector2i -> Node3D
var _petal_blobs: Array[MeshInstance3D] = []
var _blob_mat: StandardMaterial3D = null
var _ribbon := UmbilicalRibbon3D.new()
var _idle_time := 0.0
var _tactical_blend := 0.0


func attach(host: Node, root: Node3D, shadow_tint: Color) -> void:
	dispose()
	_host = host
	_root = root
	_shadow_tint = shadow_tint
	if _root == null:
		return
	_ensure_materials()
	_build_algee()
	_build_charlie()
	_build_goal()
	_ribbon.attach(_root, shadow_tint)


func setup_entities(spawn_cell: Vector2i, goal_cell: Vector2i, food_cells: Array[Vector2i]) -> void:
	if _root == null:
		return
	if _charlie_pivot != null:
		_charlie_pivot.position = Board3DAssembler.cell_to_world(spawn_cell, 0.0)
		_charlie_pivot.visible = true
	if _goal_pivot != null:
		_goal_pivot.position = Board3DAssembler.cell_to_world(goal_cell, 0.0)
		_goal_pivot.visible = true
	_clear_petals()
	for fc: Vector2i in food_cells:
		var node := _create_petal_node(fc)
		_root.add_child(node)
		_petal_nodes[fc] = node
	_apply_shadow_mode()
	update_camera_facing()


func sync_player(
	trail: Array[Vector2i],
	animate: bool,
	urgency: float = 0.0,
	reduced_motion: bool = false
) -> void:
	_reduced_motion = reduced_motion
	_ribbon.sync_trail(trail, urgency, reduced_motion)
	if trail.is_empty() or _algee_pivot == null:
		return

	var head := trail[trail.size() - 1]
	var face := head - trail[trail.size() - 2] if trail.size() > 1 else Vector2i.RIGHT
	var new_row := _row_for_dir(face)
	var flipped_lr: bool = (_algee_dir_row in [0, 1]) and (new_row in [0, 1]) and (new_row != _algee_dir_row)
	_algee_dir_row = new_row
	_algee_mat.set_shader_parameter("frame_coord", Vector2(float(_algee_col), float(_algee_dir_row)))
	_algee_mat.set_shader_parameter("urgency", urgency)
	_algee_mat.set_shader_parameter("reduced_motion", 1.0 if reduced_motion else 0.0)
	if _charlie_mat != null:
		_charlie_mat.set_shader_parameter("urgency", urgency)
		_charlie_mat.set_shader_parameter("reduced_motion", 1.0 if reduced_motion else 0.0)
	if _goal_mat != null:
		_goal_mat.set_shader_parameter("reduced_motion", 1.0 if reduced_motion else 0.0)
	if _petal_mat != null:
		_petal_mat.set_shader_parameter("reduced_motion", 1.0 if reduced_motion else 0.0)

	# 按朝向与管道精确分层：面朝左右/下时立牌位于本格管道之前(+0.28)，仅面朝上时位于管道之后(-0.06)让管道自然接入背包，绝不穿插管道中间或北墙
	var z_off := ALGEE_Z_BEHIND_PIPE if face == Vector2i.UP else ALGEE_Z_FRONT_OF_PIPE
	var target := Board3DAssembler.cell_to_world(head, 0.0) + Vector3(0.0, 0.0, z_off)
	if _charlie_face != null and is_instance_valid(_charlie_face):
		if trail.size() <= 1:
			_charlie_face.position.z = 0.18
		else:
			var tail_dir := trail[1] - trail[0]
			_charlie_face.position.z = -0.04 if tail_dir == Vector2i.DOWN else 0.26
	if _algee_move_tween != null and _algee_move_tween.is_valid():
		_algee_move_tween.kill()
	if animate and not reduced_motion and _host != null:
		_algee_move_tween = _host.create_tween().set_parallel(true)
		_algee_move_tween.tween_property(_algee_pivot, "position", target, WALK_TWEEN_SEC).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_algee_move_tween.tween_property(_algee_mesh, "position:y", 0.14, WALK_TWEEN_SEC * 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_algee_move_tween.tween_property(_algee_mesh, "position:y", 0.0, WALK_TWEEN_SEC * 0.55).set_delay(WALK_TWEEN_SEC * 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		_advance_walk_frame()
		_play_charlie_recoil()
		if flipped_lr:
			_play_paper_flip()
	else:
		_algee_pivot.position = target
		_algee_mesh.position.y = 0.0
		_algee_mesh.scale = Vector3.ONE
	update_camera_facing()


func spawn_truncation_dissolve(prev_trail: Array[Vector2i], new_len: int) -> void:
	_ribbon.spawn_truncation_dissolve(_host, _root, prev_trail, new_len, _reduced_motion)


func remove_food(cell: Vector2i, reduced_motion: bool = false) -> void:
	_ribbon.play_recharge_wave(reduced_motion)
	if not _petal_nodes.has(cell):
		return
	var node := _petal_nodes[cell] as Node3D
	_petal_nodes.erase(cell)
	if node == null or not is_instance_valid(node):
		return
	if reduced_motion or _host == null:
		node.queue_free()
		return
	var dst := (_algee_pivot.position + Vector3(0.0, 0.36, 0.0)) if (_algee_pivot != null and is_instance_valid(_algee_pivot)) else (node.position + Vector3(0.0, 0.42, 0.0))
	var tw := node.create_tween().set_parallel(true)
	tw.tween_property(node, "position", dst, 0.22).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(node, "rotation_degrees:y", 360.0, 0.22)
	tw.tween_property(node, "scale", Vector3.ONE * 0.05, 0.22)
	tw.chain().tween_callback(node.queue_free)


## 撞墙 / 禁步时的 3D 顶撞回弹手感（阿吉朝阻挡方向前倾顶一下再回弹 + 碰撞小火花）。
func play_rejected_move(dir: Vector2i, reduced_motion: bool) -> void:
	if reduced_motion or _algee_mesh == null or not is_instance_valid(_algee_mesh):
		return
	var world_bump := Vector3(float(dir.x) * 0.16, 0.03, float(dir.y) * 0.16)
	var bump := (_algee_face.basis.inverse() * world_bump) if (_algee_face != null and is_instance_valid(_algee_face)) else world_bump
	var tw := _algee_mesh.create_tween()
	tw.tween_property(_algee_mesh, "position", bump, 0.055).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(_algee_mesh, "position", Vector3.ZERO, 0.095).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if _root != null and _algee_pivot != null:
		var sp := MeshInstance3D.new()
		var sph := SphereMesh.new()
		sph.radius = 0.07; sph.height = 0.14; sph.radial_segments = 6; sph.rings = 3
		sp.mesh = sph
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color("#F5C484")
		sp.material_override = mat
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sp.position = _algee_pivot.position + Vector3(float(dir.x) * 0.36, 0.34, float(dir.y) * 0.36)
		_root.add_child(sp)
		var stw := sp.create_tween()
		stw.tween_property(sp, "scale", Vector3.ONE * 0.01, 0.16)
		stw.tween_callback(sp.queue_free)


## 抵达蓝花胜利时的 3D 希望青光柱 + 14 枚青金花瓣螺旋升空庆典。
func play_win_fx(reduced_motion: bool) -> void:
	if reduced_motion or _root == null or _goal_pivot == null or not is_instance_valid(_goal_pivot):
		return
	var origin := _goal_pivot.position
	# 1. 半透希望青光柱缓缓升展
	var pillar := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.42; cyl.bottom_radius = 0.30; cyl.height = 3.2; cyl.radial_segments = 16
	pillar.mesh = cyl
	var pmat := StandardMaterial3D.new()
	pmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	pmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	pmat.albedo_color = Color(0.28, 0.88, 0.96, 0.42)
	pillar.material_override = pmat
	pillar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pillar.position = origin + Vector3(0.0, 1.5, 0.0)
	pillar.scale = Vector3(0.25, 0.10, 0.25)
	_root.add_child(pillar)
	var ptw := pillar.create_tween().set_parallel(true)
	ptw.tween_property(pillar, "scale", Vector3(1.25, 1.15, 1.25), 0.72).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	ptw.tween_property(pmat, "albedo_color:a", 0.0, 0.80).set_delay(0.12)
	ptw.chain().tween_callback(pillar.queue_free)

	# 2. 14 枚希望青/暖金微光瓣螺旋升腾
	var spark_mesh := SphereMesh.new()
	spark_mesh.radius = 0.068; spark_mesh.height = 0.136; spark_mesh.radial_segments = 6; spark_mesh.rings = 3
	var cyan_mat := StandardMaterial3D.new()
	cyan_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cyan_mat.albedo_color = Color("#6CECF8")
	var gold_mat := StandardMaterial3D.new()
	gold_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gold_mat.albedo_color = Color("#FFE28A")
	for i in range(14):
		var ang := TAU * float(i) / 14.0
		var sp := MeshInstance3D.new()
		sp.mesh = spark_mesh
		sp.material_override = cyan_mat if (i % 3 != 0) else gold_mat
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sp.position = origin + Vector3(cos(ang) * 0.16, 0.22, sin(ang) * 0.16)
		_root.add_child(sp)
		var r := 0.55 + float(i % 4) * 0.16
		var dst := origin + Vector3(cos(ang + 1.1) * r, 1.25 + float(i % 3) * 0.35, sin(ang + 1.1) * r)
		var dur := 0.62 + float(i % 3) * 0.10
		var stw := sp.create_tween().set_parallel(true)
		stw.tween_property(sp, "position", dst, dur).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		stw.tween_property(sp, "scale", Vector3.ONE * 0.01, dur).set_delay(0.10)
		stw.chain().tween_callback(sp.queue_free)


func update_idle(delta: float) -> void:
	update_camera_facing()
	if _reduced_motion:
		return
	_idle_time += delta
	for key: Variant in _petal_nodes.keys():
		var c: Vector2i = key as Vector2i
		var node := _petal_nodes[c] as Node3D
		if node != null and is_instance_valid(node):
			var phase := float(c.x) * 1.1 + float(c.y) * 1.7
			node.position.y = 0.24 + 0.032 * sin(_idle_time * 2.2 + phase)
			node.rotation_degrees.y = 4.0 * sin(_idle_time * 1.3 + phase)


## 让全部直立 2.5D 纸艺立牌（阿吉/查理/终点蓝花）水平朝向始终平行于相机平面（正交与透视统一对齐，消除边缘径向偏转与歪斜）。
func update_camera_facing(cam: Camera3D = null) -> void:
	if _root == null or not _root.is_inside_tree():
		return
	var active_cam := cam
	if active_cam == null:
		var vp := _root.get_viewport()
		active_cam = vp.get_camera_3d() if vp != null else null
	if active_cam == null or not active_cam.is_inside_tree():
		return
	var dir := active_cam.global_transform.basis.z
	if dir.x * dir.x + dir.z * dir.z <= 0.0001:
		return
	var yaw := atan2(dir.x, dir.z)
	for face: Node3D in [_algee_face, _charlie_face, _goal_face]:
		if face == null or not is_instance_valid(face) or not face.is_inside_tree():
			continue
		face.rotation.y = yaw


func set_quality_preset(preset: int) -> void:
	var cfg := Stage3DQuality.get_preset_config(preset)
	_use_shadow_proxies = bool(cfg["realtime_shadows"])
	_apply_shadow_mode()
	update_camera_facing()


func set_reduced_motion(enabled: bool) -> void:
	_reduced_motion = enabled
	for mat: ShaderMaterial in [_algee_mat, _charlie_mat, _goal_mat, _petal_mat]:
		if mat != null:
			mat.set_shader_parameter("reduced_motion", 1.0 if enabled else 0.0)
	_ribbon.set_reduced_motion(enabled)
	if enabled:
		for key: Variant in _petal_nodes.keys():
			var node := _petal_nodes[key] as Node3D
			if node != null and is_instance_valid(node):
				node.position.y = 0.24
				node.rotation_degrees.y = 0.0


func set_shadow_tint(tint: Color) -> void:
	_shadow_tint = tint
	for mat: ShaderMaterial in [_algee_mat, _charlie_mat, _goal_mat, _petal_mat]:
		if mat != null:
			mat.set_shader_parameter("shadow_tint", tint)
	_ribbon.set_shadow_tint(tint)
	if _blob_mat != null:
		_blob_mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.34)


## 立牌着色器已关闭外部阴影接收（receive_shadow_rate=0），代理体直接居中贴合脚底让地面投影严丝合缝。
func set_light_direction(light_forward_world: Vector3) -> void:
	var horiz := Vector3(light_forward_world.x, 0.0, light_forward_world.z)
	if horiz.length_squared() < 0.0001:
		horiz = Vector3(-0.45, 0.0, -0.54)
	horiz = horiz.normalized()
	if _algee_proxy != null:
		_algee_proxy.position = Vector3(horiz.x * 0.04, 0.39, horiz.z * 0.04)
	if _charlie_proxy != null:
		_charlie_proxy.position = Vector3(horiz.x * 0.04, 0.19, horiz.z * 0.04 + 0.12)
	if _goal_proxy != null:
		_goal_proxy.position = Vector3(horiz.x * 0.04, 0.36, horiz.z * 0.04 + 0.06)


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_algee_mat, _charlie_mat, _goal_mat, _petal_mat, _ribbon.get_material()]:
		if m != null:
			out.append(m)
	return out


## 80° 垂直战术俯视混合权重（0 = 默认绘本角，1 = 近垂直仰躺正对镜头，防纸片变细线）。
func set_tactical_blend(t: float) -> void:
	_tactical_blend = clampf(t, 0.0, 1.0)
	if _algee_mesh != null:
		_algee_mesh.rotation_degrees.x = lerpf(ALGEE_TILT_DEG, TACTICAL_STANDEE_TILT_DEG, _tactical_blend)
	if _charlie_mesh != null:
		_charlie_mesh.rotation_degrees.x = lerpf(CHARLIE_TILT_DEG, TACTICAL_STANDEE_TILT_DEG, _tactical_blend)
	if _goal_mesh != null:
		_goal_mesh.rotation_degrees.x = lerpf(GOAL_TILT_DEG, TACTICAL_STANDEE_TILT_DEG, _tactical_blend)


func dispose() -> void:
	_tactical_blend = 0.0
	_clear_petals()
	_ribbon.dispose()
	for node: Node in [_algee_pivot, _charlie_pivot, _goal_pivot]:
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	_algee_pivot = null
	_algee_face = null
	_algee_mesh = null
	_algee_proxy = null
	_algee_blob = null
	_charlie_pivot = null
	_charlie_face = null
	_charlie_mesh = null
	_charlie_proxy = null
	_charlie_blob = null
	_goal_pivot = null
	_goal_face = null
	_goal_mesh = null
	_goal_proxy = null
	_goal_blob = null


func _ensure_materials() -> void:
	if _algee_mat == null:
		_algee_mat = ShaderMaterial.new()
		_algee_mat.shader = STANDEE_SHADER
		_algee_mat.set_shader_parameter("albedo_tex", ALGEE_TEX)
		_algee_mat.set_shader_parameter("shape_mode", 0)
		_algee_mat.set_shader_parameter("atlas_grid", Vector2(3.0, 4.0))
		_algee_mat.set_shader_parameter("frame_coord", Vector2(2.0, 0.0))
		_algee_mat.set_shader_parameter("emission_strength", 0.28)
		_algee_mat.set_shader_parameter("boil_amp", 0.0018)
		_algee_mat.set_shader_parameter("uv_pad", 0.095)
		_algee_mat.set_shader_parameter("paper_border_width", 0.058)
		_algee_mat.set_shader_parameter("paper_rim_width", 0.011)
		_algee_mat.set_shader_parameter("border_aspect", 120.0 / 176.0)
	_algee_mat.set_shader_parameter("shadow_tint", _shadow_tint)

	if _charlie_mat == null:
		_charlie_mat = ShaderMaterial.new()
		_charlie_mat.shader = STANDEE_SHADER
		_charlie_mat.set_shader_parameter("albedo_tex", CHARLIE_TEX)
		_charlie_mat.set_shader_parameter("shape_mode", 1)
		_charlie_mat.set_shader_parameter("shape_normal_tex", Stage3DTextures.get_charlie_box_normal_texture())
		_charlie_mat.set_shader_parameter("emission_strength", 0.42)
		_charlie_mat.set_shader_parameter("boil_amp", 0.0018)
		_charlie_mat.set_shader_parameter("uv_pad", 0.095)
		_charlie_mat.set_shader_parameter("paper_border_width", 0.056)
		_charlie_mat.set_shader_parameter("paper_rim_width", 0.011)
		_charlie_mat.set_shader_parameter("border_aspect", 1.0)
	_charlie_mat.set_shader_parameter("shadow_tint", _shadow_tint)

	if _goal_mat == null:
		_goal_mat = ShaderMaterial.new()
		_goal_mat.shader = STANDEE_SHADER
		_goal_mat.set_shader_parameter("albedo_tex", GOAL_TEX)
		_goal_mat.set_shader_parameter("shape_mode", 2)
		_goal_mat.set_shader_parameter("emission_strength", 0.46)
		_goal_mat.set_shader_parameter("boil_amp", 0.0022)
		_goal_mat.set_shader_parameter("uv_pad", 0.095)
		_goal_mat.set_shader_parameter("paper_border_width", 0.054)
		_goal_mat.set_shader_parameter("paper_rim_width", 0.011)
		_goal_mat.set_shader_parameter("border_aspect", 136.0 / 172.0)
	_goal_mat.set_shader_parameter("shadow_tint", _shadow_tint)

	if _petal_mat == null:
		_petal_mat = ShaderMaterial.new()
		_petal_mat.shader = STANDEE_SHADER
		_petal_mat.set_shader_parameter("albedo_tex", PETAL_TEX)
		_petal_mat.set_shader_parameter("shape_mode", 3)
		_petal_mat.set_shader_parameter("emission_strength", 0.42)
		_petal_mat.set_shader_parameter("boil_amp", 0.0015)
		_petal_mat.set_shader_parameter("uv_pad", 0.05)
		_petal_mat.set_shader_parameter("paper_border_width", 0.034)
		_petal_mat.set_shader_parameter("paper_rim_width", 0.007)
		_petal_mat.set_shader_parameter("border_aspect", 1.0)
	_petal_mat.set_shader_parameter("shadow_tint", _shadow_tint)

	if _blob_mat == null:
		_blob_mat = StandardMaterial3D.new()
		_blob_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_blob_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_blob_mat.albedo_color = Color(_shadow_tint.r, _shadow_tint.g, _shadow_tint.b, 0.34)


func _build_algee() -> void:
	var w := 0.94 * 1.19
	var h := w * (176.0 / 120.0) * ALGEE_HEIGHT_COMP
	_algee_pivot = Node3D.new()
	_algee_pivot.name = "AlgeeStandee"
	_algee_face = Node3D.new()
	_algee_face.name = "BillboardYaw"
	_algee_pivot.add_child(_algee_face)
	_algee_mesh = _make_bottom_pivot_quad(w, h, _algee_mat)
	_algee_mesh.rotation_degrees.x = lerpf(ALGEE_TILT_DEG, TACTICAL_STANDEE_TILT_DEG, _tactical_blend)
	_algee_face.add_child(_algee_mesh)

	var cap := CapsuleMesh.new()
	cap.radius = 0.18
	cap.height = 0.78
	cap.radial_segments = 10
	cap.rings = 4
	_algee_proxy = _make_shadow_proxy(cap, Vector3(-0.18, 0.38, -0.26))
	_algee_pivot.add_child(_algee_proxy)

	_algee_blob = _make_contact_blob(0.36)
	_algee_pivot.add_child(_algee_blob)
	_root.add_child(_algee_pivot)


func _build_charlie() -> void:
	var size := 0.92 * 1.19
	_charlie_pivot = Node3D.new()
	_charlie_pivot.name = "CharlieStandee"
	_charlie_face = Node3D.new()
	_charlie_face.name = "BillboardYaw"
	_charlie_face.position = Vector3(0.0, 0.02, 0.20)
	_charlie_pivot.add_child(_charlie_face)
	_charlie_mesh = _make_bottom_pivot_quad(size, size, _charlie_mat)
	_charlie_mesh.rotation_degrees.x = lerpf(CHARLIE_TILT_DEG, TACTICAL_STANDEE_TILT_DEG, _tactical_blend)
	_charlie_face.add_child(_charlie_mesh)

	var box := BoxMesh.new()
	box.size = Vector3(0.52, 0.38, 0.40)
	_charlie_proxy = _make_shadow_proxy(box, Vector3(-0.20, 0.19, -0.18))
	_charlie_pivot.add_child(_charlie_proxy)

	_charlie_blob = _make_contact_blob(0.42)
	_charlie_pivot.add_child(_charlie_blob)
	_root.add_child(_charlie_pivot)


func _build_goal() -> void:
	var w := 0.96 * 1.19
	var h := w * (172.0 / 136.0) * GOAL_HEIGHT_COMP
	_goal_pivot = Node3D.new()
	_goal_pivot.name = "GoalStandee"
	_goal_face = Node3D.new()
	_goal_face.name = "BillboardYaw"
	_goal_face.position = Vector3(0.0, 0.02, 0.14)
	_goal_pivot.add_child(_goal_face)
	_goal_mesh = _make_bottom_pivot_quad(w, h, _goal_mat)
	_goal_mesh.rotation_degrees.x = lerpf(GOAL_TILT_DEG, TACTICAL_STANDEE_TILT_DEG, _tactical_blend)
	_goal_face.add_child(_goal_mesh)

	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.12
	cyl.bottom_radius = 0.28
	cyl.height = 0.72
	cyl.radial_segments = 10
	_goal_proxy = _make_shadow_proxy(cyl, Vector3(-0.16, 0.36, -0.22))
	_goal_pivot.add_child(_goal_proxy)

	_goal_blob = _make_contact_blob(0.44)
	_goal_pivot.add_child(_goal_blob)
	_root.add_child(_goal_pivot)


func _create_petal_node(cell: Vector2i) -> Node3D:
	var pivot := Node3D.new()
	pivot.name = "Petal_%d_%d" % [cell.x, cell.y]
	pivot.position = Board3DAssembler.cell_to_world(cell, 0.24)
	var quad := QuadMesh.new()
	quad.size = Vector2(0.78, 0.78)
	var mi := MeshInstance3D.new()
	mi.mesh = quad
	mi.material_override = _petal_mat
	mi.rotation_degrees.x = -56.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pivot.add_child(mi)
	# 地面柔和青光投影环（定位花瓣所属棋格）
	var halo_cyl := CylinderMesh.new()
	halo_cyl.top_radius = 0.26
	halo_cyl.bottom_radius = 0.26
	halo_cyl.height = 0.008
	halo_cyl.radial_segments = 16
	var halo_mat := StandardMaterial3D.new()
	halo_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	halo_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	halo_mat.albedo_color = Color(0.271, 0.847, 0.910, 0.26)
	var halo := MeshInstance3D.new()
	halo.mesh = halo_cyl
	halo.position = Vector3(0.0, 0.018 - 0.24, 0.0)
	halo.material_override = halo_mat
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pivot.add_child(halo)
	var blob := _make_contact_blob(0.22)
	blob.position.y = 0.014 - 0.24
	blob.visible = not _use_shadow_proxies
	pivot.add_child(blob)
	_petal_blobs.append(blob)
	return pivot


func _make_bottom_pivot_quad(w: float, h: float, mat: Material) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2(w, h)
	quad.center_offset = Vector3(0.0, h * 0.42, 0.0)
	var mi := MeshInstance3D.new()
	mi.mesh = quad
	mi.material_override = mat
	# 投受分离铁律：立牌本体绝不写入阴影贴图
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _make_shadow_proxy(mesh: Mesh, offset: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = offset
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	return mi


func _make_contact_blob(radius: float) -> MeshInstance3D:
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 0.01
	cyl.radial_segments = 16
	var mi := MeshInstance3D.new()
	mi.mesh = cyl
	mi.position = Vector3(0.0, 0.012, 0.0)
	mi.material_override = _blob_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


func _apply_shadow_mode() -> void:
	for proxy: MeshInstance3D in [_algee_proxy, _charlie_proxy, _goal_proxy]:
		if proxy != null:
			proxy.visible = _use_shadow_proxies
	for blob: MeshInstance3D in [_algee_blob, _charlie_blob, _goal_blob]:
		if blob != null:
			blob.visible = not _use_shadow_proxies
	var alive_blobs: Array[MeshInstance3D] = []
	for blob: MeshInstance3D in _petal_blobs:
		if blob != null and is_instance_valid(blob):
			blob.visible = not _use_shadow_proxies
			alive_blobs.append(blob)
	_petal_blobs = alive_blobs


func _clear_petals() -> void:
	for key: Variant in _petal_nodes.keys():
		var node := _petal_nodes[key] as Node3D
		if node != null and is_instance_valid(node):
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
	_petal_nodes.clear()
	_petal_blobs.clear()


func _row_for_dir(face: Vector2i) -> int:
	match face:
		Vector2i.LEFT: return 1
		Vector2i.DOWN: return 2
		Vector2i.UP: return 3
	return 0


func _advance_walk_frame() -> void:
	if _host == null or _algee_mat == null:
		return
	_algee_col = 0
	_algee_mat.set_shader_parameter("frame_coord", Vector2(0.0, float(_algee_dir_row)))
	_algee_idle_seq += 1
	var seq := _algee_idle_seq
	var tree := _host.get_tree()
	if tree == null:
		return
	tree.create_timer(0.14).timeout.connect(func() -> void:
		if seq == _algee_idle_seq and _algee_mat != null:
			_algee_col = 1
			_algee_mat.set_shader_parameter("frame_coord", Vector2(1.0, float(_algee_dir_row)))
	)
	tree.create_timer(IDLE_FRAME_DELAY).timeout.connect(func() -> void:
		if seq == _algee_idle_seq and _algee_mat != null:
			_algee_col = 2
			_algee_mat.set_shader_parameter("frame_coord", Vector2(2.0, float(_algee_dir_row)))
	)


func _play_paper_flip() -> void:
	if _host == null or _algee_mesh == null:
		return
	if _algee_flip_tween != null and _algee_flip_tween.is_valid():
		_algee_flip_tween.kill()
	_algee_mesh.scale = Vector3(0.45, 1.04, 1.0)
	_algee_flip_tween = _host.create_tween()
	_algee_flip_tween.tween_property(_algee_mesh, "scale", Vector3.ONE, FLIP_TWEEN_SEC).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _play_charlie_recoil() -> void:
	if _host == null or _charlie_mesh == null or _reduced_motion:
		return
	if _charlie_recoil_tween != null and _charlie_recoil_tween.is_valid():
		_charlie_recoil_tween.kill()
	_charlie_recoil_tween = _charlie_mesh.create_tween().set_parallel(true)
	_charlie_recoil_tween.tween_property(_charlie_mesh, "rotation_degrees:z", 3.8, 0.05)
	_charlie_recoil_tween.tween_property(_charlie_mesh, "scale", Vector3(1.06, 0.93, 1.0), 0.05)
	_charlie_recoil_tween.chain().set_parallel(true)
	_charlie_recoil_tween.tween_property(_charlie_mesh, "rotation_degrees:z", 0.0, 0.12).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_charlie_recoil_tween.tween_property(_charlie_mesh, "scale", Vector3.ONE, 0.12).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
