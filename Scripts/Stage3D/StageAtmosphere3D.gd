class_name StageAtmosphere3D
extends RefCounted
## ============================================================================
## StageAtmosphere3D — V3 分幕 3D 光学氛围（丁达尔光柱 + 植物浮尘 + 全屏水彩定调）
## ----------------------------------------------------------------------------
## 职责：
##   · 为第 1 幕（林间暖金光柱）与第 3 幕（玻璃温室冷青天窗光束）装配 3D 斜向半透光柱（1 DrawCall）；
##   · 全 4 幕统一装配 1 组 20 枚植物浮尘/孢子 MultiMeshInstance3D（1 DrawCall，严守零动物红线）；
##   · 挂载轻量全屏 CanvasLayer(layer=5) + ActColorGrade.gdshader，柔顺统一 3D 模型与 2.5D 立牌色调；
##   · 严格响应画质档位（省电档自动关闭光柱）与减少动效（reduced_motion 时浮尘完全静止）。
## 不负责：
##   · 任何玩法规则或光照阴影主光源设置。
## 对外入口：build / update / apply_settings / get_shared_materials / dispose
## ============================================================================

const COLOR_GRADE_SHADER := preload("res://Resources/Shaders/ActColorGrade.gdshader")
const MOTE_COUNT := 20

var _container: Node3D = null
var _shafts_node: MeshInstance3D = null
var _motes_mmi: MultiMeshInstance3D = null
var _grade_layer: CanvasLayer = null
var _grade_mat: ShaderMaterial = null
var _shaft_mat: StandardMaterial3D = null
var _mote_mat: StandardMaterial3D = null

var _mote_seeds: Array[Dictionary] = []
var _time := 0.0
var _reduced_motion := false
var _shafts_enabled := true


func build(host_stage: Node3D, board_root: Node3D, config: Dictionary) -> void:
	dispose(host_stage, board_root)
	if host_stage == null or board_root == null:
		return

	var act_id: int = clampi(int(config.get("act_id", 1)), 1, 4)
	var theme: Dictionary = config.get("theme", {})
	var has_shafts: bool = bool(theme.get("has_shafts", act_id == 1 or act_id == 3))
	var origin: Vector2i = config.get("board_origin", Vector2i.ZERO)
	var board_size: Vector2i = config.get("board_size", Vector2i(8, 8))
	var seed_salt: int = int(config.get("seed_salt", 1))
	_reduced_motion = bool(config.get("reduced_motion", false))
	_shafts_enabled = bool(config.get("enable_shafts", true))

	_container = Node3D.new()
	_container.name = "StageAtmosphere3DContainer"
	board_root.add_child(_container)

	var center := Board3DAssembler.board_center_world(origin, board_size)
	_build_light_shafts(act_id, has_shafts, center, board_size, seed_salt)
	_build_floating_motes(act_id, center, board_size, seed_salt)
	_build_color_grade_layer(host_stage, act_id)


func update(delta: float, reduced_motion: bool) -> void:
	_reduced_motion = reduced_motion
	if reduced_motion or _motes_mmi == null or _motes_mmi.multimesh == null or _mote_seeds.is_empty():
		return
	_time += delta
	var mm := _motes_mmi.multimesh
	for i in range(_mote_seeds.size()):
		var s: Dictionary = _mote_seeds[i]
		var base: Vector3 = s["base"]
		var phase: float = float(s["phase"])
		var amp: float = float(s["amp"])
		var spd: float = float(s["speed"])
		var pos := Vector3(
			base.x + sin(_time * spd + phase) * amp,
			base.y + cos(_time * spd * 0.72 + phase * 1.3) * (amp * 0.45),
			base.z + sin(_time * spd * 0.58 + phase * 2.1) * amp
		)
		var sc: float = float(s["scale"]) * (0.82 + 0.18 * sin(_time * 1.9 + phase))
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * sc), pos))


func apply_settings(quality_preset: int, reduced_motion: bool) -> void:
	_reduced_motion = reduced_motion
	var cfg := Stage3DQuality.get_preset_config(quality_preset)
	_shafts_enabled = bool(cfg["enable_mist_scroll"])
	if _shafts_node != null and is_instance_valid(_shafts_node):
		_shafts_node.visible = _shafts_enabled


func get_shared_materials() -> Array[Material]:
	var out: Array[Material] = []
	for m: Material in [_shaft_mat, _mote_mat]:
		if m != null:
			out.append(m)
	return out


func dispose(host_stage: Node3D = null, board_root: Node3D = null) -> void:
	_mote_seeds.clear()
	_time = 0.0
	if _container != null and is_instance_valid(_container):
		if _container.get_parent() != null:
			_container.get_parent().remove_child(_container)
		_container.queue_free()
	_container = null
	_shafts_node = null
	_motes_mmi = null
	if board_root != null:
		var old_c := board_root.get_node_or_null("StageAtmosphere3DContainer")
		if old_c != null:
			board_root.remove_child(old_c)
			old_c.queue_free()
	if _grade_layer != null and is_instance_valid(_grade_layer):
		if _grade_layer.get_parent() != null:
			_grade_layer.get_parent().remove_child(_grade_layer)
		_grade_layer.free()
	_grade_layer = null
	if host_stage != null:
		var old_g := host_stage.get_node_or_null("StageColorGradeLayer")
		if old_g != null:
			host_stage.remove_child(old_g)
			old_g.free()


func _build_light_shafts(act_id: int, has_shafts: bool, center: Vector3, board_size: Vector2i, seed_salt: int) -> void:
	if not has_shafts:
		return
	var col := Color(1.0, 0.94, 0.72, 0.085) if act_id == 1 else (Color(0.70, 0.92, 0.98, 0.075) if act_id == 3 else Color(0.76, 0.94, 1.0, 0.062))
	var col_top := Color(col.r, col.g, col.b, col.a * 1.15)
	var col_bot := Color(col.r, col.g, col.b, 0.0)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var span_x := maxf(float(board_size.x) * 0.42, 2.5)
	var span_z := maxf(float(board_size.y) * 0.36, 2.2)
	var count := 4
	for i in range(count):
		var h1 := DecorPreset.hash_01(i * 17, act_id, seed_salt ^ 0x54AF)
		var h2 := DecorPreset.hash_01(i * 29, act_id + 3, seed_salt ^ 0x54B1)
		var bx := center.x + (float(i) / float(count - 1) - 0.5) * span_x * 1.7 + (h1 - 0.5) * 1.2
		var bz := center.z + (h2 - 0.5) * span_z * 1.1
		var w := 0.85 + h1 * 0.55
		# 沿主太阳光线方向斜向投下的轻柔光带（顶端延伸至屏外避免平切硬边）
		var p_bot_l := Vector3(bx - w * 0.5, 0.05, bz)
		var p_bot_r := Vector3(bx + w * 0.5, 0.05, bz)
		var drift := Vector3(-4.2, 8.6, -3.9)
		var p_top_l := p_bot_l + drift
		var p_top_r := p_bot_r + drift
		st.set_color(col_bot); st.set_normal(Vector3.BACK); st.add_vertex(p_bot_l)
		st.set_color(col_bot); st.set_normal(Vector3.BACK); st.add_vertex(p_bot_r)
		st.set_color(col_top); st.set_normal(Vector3.BACK); st.add_vertex(p_top_r)
		st.set_color(col_bot); st.set_normal(Vector3.BACK); st.add_vertex(p_bot_l)
		st.set_color(col_top); st.set_normal(Vector3.BACK); st.add_vertex(p_top_r)
		st.set_color(col_top); st.set_normal(Vector3.BACK); st.add_vertex(p_top_l)

	if _shaft_mat == null:
		_shaft_mat = StandardMaterial3D.new()
		_shaft_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_shaft_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_shaft_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_shaft_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_shaft_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_shaft_mat.vertex_color_use_as_albedo = true

	_shafts_node = MeshInstance3D.new()
	_shafts_node.name = "VolumetricLightShafts"
	_shafts_node.mesh = st.commit()
	_shafts_node.material_override = _shaft_mat
	_shafts_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shafts_node.visible = _shafts_enabled
	_container.add_child(_shafts_node)


func _build_floating_motes(act_id: int, center: Vector3, board_size: Vector2i, seed_salt: int) -> void:
	var mote_col := _mote_color_for_act(act_id)
	if _mote_mat == null:
		_mote_mat = StandardMaterial3D.new()
		_mote_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mote_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mote_mat.vertex_color_use_as_albedo = true

	var sph := SphereMesh.new()
	sph.radius = 0.042
	sph.height = 0.084
	sph.radial_segments = 6
	sph.rings = 3

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = sph
	mm.instance_count = MOTE_COUNT

	var span_x := float(maxi(board_size.x, 6)) + 3.0
	var span_z := float(maxi(board_size.y, 6)) + 3.0
	_mote_seeds.clear()
	for i in range(MOTE_COUNT):
		var hx := DecorPreset.hash_01(i, 1, seed_salt ^ 0xD057)
		var hy := DecorPreset.hash_01(i, 2, seed_salt ^ 0xD058)
		var hz := DecorPreset.hash_01(i, 3, seed_salt ^ 0xD059)
		var base := Vector3(
			center.x + (hx - 0.5) * span_x,
			0.45 + hy * 2.1,
			center.z + (hz - 0.5) * span_z
		)
		var sc := 0.65 + DecorPreset.hash_01(i, 4, seed_salt ^ 0xD05A) * 0.75
		_mote_seeds.append({
			"base": base,
			"phase": float(i) * 0.93,
			"amp": 0.18 + hx * 0.24,
			"speed": 0.55 + hy * 0.50,
			"scale": sc,
		})
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * sc), base))
		mm.set_instance_color(i, mote_col)

	_motes_mmi = MultiMeshInstance3D.new()
	_motes_mmi.name = "BotanicalMotesMMI"
	_motes_mmi.multimesh = mm
	_motes_mmi.material_override = _mote_mat
	_motes_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(_motes_mmi)


func _build_color_grade_layer(host_stage: Node3D, act_id: int) -> void:
	if _grade_mat == null:
		_grade_mat = ShaderMaterial.new()
		_grade_mat.shader = COLOR_GRADE_SHADER
	var cfg := _grade_preset_for_act(act_id)
	_grade_mat.set_shader_parameter("grade_tint", cfg["tint"])
	_grade_mat.set_shader_parameter("grade_strength", float(cfg["strength"]))
	_grade_mat.set_shader_parameter("vignette_color", cfg["vig_color"])
	_grade_mat.set_shader_parameter("vignette_strength", float(cfg["vig_strength"]))
	_grade_mat.set_shader_parameter("vignette_softness", 0.58)

	_grade_layer = CanvasLayer.new()
	_grade_layer.name = "StageColorGradeLayer"
	_grade_layer.layer = 5
	var rect := ColorRect.new()
	rect.name = "ColorGradeRect"
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.material = _grade_mat
	_grade_layer.add_child(rect)
	host_stage.add_child(_grade_layer)


static func _mote_color_for_act(act_id: int) -> Color:
	match act_id:
		1: return Color(0.98, 0.92, 0.68, 0.58) # 暖金林间微尘花粉
		2: return Color(0.92, 0.90, 0.84, 0.45) # 干燥风絮微粒
		3: return Color(0.74, 0.94, 0.96, 0.52) # 温室潮湿水汽微尘
		_: return Color(0.84, 0.94, 0.98, 0.42) # 洁净室微光尘埃


static func _grade_preset_for_act(act_id: int) -> Dictionary:
	match act_id:
		2:
			return {"tint": Color(1.01, 0.99, 0.96), "strength": 0.045, "vig_color": Color("#1A2630"), "vig_strength": 0.16}
		3:
			return {"tint": Color(0.96, 1.01, 1.03), "strength": 0.055, "vig_color": Color("#16262E"), "vig_strength": 0.18}
		4:
			return {"tint": Color(0.98, 1.00, 1.02), "strength": 0.040, "vig_color": Color("#1D2630"), "vig_strength": 0.14}
		_:
			return {"tint": Color(1.01, 1.01, 0.96), "strength": 0.050, "vig_color": Color("#1E281C"), "vig_strength": 0.16}
