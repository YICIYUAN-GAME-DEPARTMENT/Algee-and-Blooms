class_name MapLandmarkButton
extends TextureButton
## ============================================================================
## MapLandmarkButton — 立体书原位地标抠图区域按钮（方案 A）
## ----------------------------------------------------------------------------
## 职责：按 MapLandmarks.json 的 UV 坐标像素级覆盖底图地标，构建 alpha 点击蒙版，
##       悬停/选中时驱动暖白光边与轻软投影抬起，并展示区域进度或探索蓝花瓣标识。
## 不负责：关卡加载、存档计算或弹窗内容生成（委托 LevelSelect）。
## ============================================================================

signal zone_hovered(zone_data: Dictionary, node: MapLandmarkButton)
signal zone_unhovered(node: MapLandmarkButton)
signal zone_clicked(node: MapLandmarkButton)

const TEX_CLEARED := preload("res://Art/UI/Maps/Parts/MAP_Node_Cleared.png")
const TEX_PETALS := preload("res://Art/Sprites/pental.png")

var zone_data: Dictionary = {}
var levels: Array[Dictionary] = []
var is_survey := false
var zone_unlocked := false
var zone_all_cleared := false
var cleared_count := 0
var random_blooms := 0
var anchor_local := Vector2.ZERO
var road_anchor_local := Vector2.ZERO

var _base_pos := Vector2.ZERO
var _lift_scale := 1.045
var _selected := false
var _idle_beacon := false
var _hover_tween: Tween = null
var _idle_tween: Tween = null
var _pop_tween: Tween = null

@onready var _status_badge: Control = $StatusBadge
@onready var _cleared_bloom: TextureRect = $StatusBadge/ClearedBloom
@onready var _petals_icon: TextureRect = $StatusBadge/PetalsIcon
@onready var _name_label: Label = $StatusBadge/NameLabel
@onready var _count_label: Label = $StatusBadge/CountLabel


func _ready() -> void:
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_mouse_exited)
	focus_entered.connect(_on_focus_entered)
	focus_exited.connect(_on_mouse_exited)
	pressed.connect(_on_pressed)


func setup_zone(data: Dictionary, canvas_size: Vector2, zone_levels: Array[Dictionary],
		unlocked: bool, cleared: int, rand_blooms: int = 0) -> void:
	zone_data = data.duplicate(true)
	levels = []
	for e: Dictionary in zone_levels:
		levels.append(e.duplicate(true))
	is_survey = bool(data.get("is_survey", false))
	zone_unlocked = unlocked
	cleared_count = cleared
	random_blooms = rand_blooms
	zone_all_cleared = (not is_survey and levels.size() > 0 and cleared_count >= levels.size())

	var tex_path := str(data.get("texture", ""))
	if not tex_path.is_empty():
		var tex := load(tex_path) as Texture2D
		texture_normal = tex
		if tex != null:
			var img := tex.get_image()
			if img != null and not img.is_empty():
				var bm := BitMap.new()
				bm.create_from_image_alpha(img, 0.15)
				texture_click_mask = bm

	var rect_uv: Array = data.get("rect_uv", [0.0, 0.0, 0.2, 0.2])
	var center_uv: Array = data.get("center_uv", [0.1, 0.1])
	var rx := float(rect_uv[0]) * canvas_size.x
	var ry := float(rect_uv[1]) * canvas_size.y
	var rw := float(rect_uv[2]) * canvas_size.x
	var rh := float(rect_uv[3]) * canvas_size.y
	_base_pos = Vector2(rx, ry)
	position = _base_pos
	size = Vector2(rw, rh)
	anchor_local = Vector2(float(center_uv[0]) * canvas_size.x, float(center_uv[1]) * canvas_size.y)
	road_anchor_local = anchor_local

	# 靠画布边缘的地标把缩放支点往边缘拉，防止放大时生硬顶出边框
	var edges: Dictionary = data.get("edges", {})
	var px := 0.5
	var py := 0.5
	var touch_edge := false
	if bool(edges.get("left", false)):
		px = 0.08
		touch_edge = true
	elif bool(edges.get("right", false)):
		px = 0.92
		touch_edge = true
	if bool(edges.get("top", false)):
		py = 0.08
		touch_edge = true
	elif bool(edges.get("bottom", false)):
		py = 0.92
		touch_edge = true
	pivot_offset = Vector2(rw * px, rh * py)
	_lift_scale = 1.03 if touch_edge else 1.048

	# 把状态小标放到地标加权重心
	_status_badge.position = anchor_local - _base_pos
	_refresh_badge()

	disabled = not unlocked
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if unlocked else Control.CURSOR_ARROW
	focus_mode = Control.FOCUS_ALL if unlocked else Control.FOCUS_NONE
	_apply_shader_param("hover_t", 0.0)
	_apply_shader_param("selected_t", 0.0)


func _refresh_badge() -> void:
	_cleared_bloom.visible = false
	_petals_icon.visible = false
	_name_label.visible = true
	_name_label.text = str(zone_data.get("title", ""))
	_count_label.visible = true

	if is_survey:
		_petals_icon.texture = TEX_PETALS
		_petals_icon.visible = true
		_petals_icon.modulate = Color(1, 1, 1, 1.0 if zone_unlocked else 0.55)
		_name_label.modulate.a = 0.98 if zone_unlocked else 0.55
		_count_label.text = ("探索 · %d" % random_blooms) if random_blooms > 0 else "探索"
		_count_label.modulate.a = 0.96 if zone_unlocked else 0.55
		return

	if levels.is_empty():
		_count_label.visible = false
		return

	_name_label.modulate.a = 0.98 if zone_unlocked else 0.58
	if zone_all_cleared:
		_cleared_bloom.texture = TEX_CLEARED
		_cleared_bloom.visible = true
		_count_label.text = "%d/%d" % [cleared_count, levels.size()]
		_count_label.modulate.a = 1.0
	else:
		_count_label.text = "%d/%d" % [cleared_count, levels.size()]
		_count_label.modulate.a = 0.95 if zone_unlocked else 0.58


func set_idle_beacon(enabled: bool) -> void:
	_idle_beacon = enabled
	if is_instance_valid(_idle_tween):
		_idle_tween.kill()
		_idle_tween = null
	if not enabled or disabled or _is_reduced_motion():
		_apply_shader_param("idle_t", 0.0)
		return
	var smat := material as ShaderMaterial
	if smat == null:
		return
	_idle_tween = create_tween().set_loops()
	_idle_tween.tween_property(smat, "shader_parameter/idle_t", 0.9, 1.25) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_idle_tween.tween_property(smat, "shader_parameter/idle_t", 0.0, 1.25) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func pin_anchor_position() -> Vector2:
	return road_anchor_local


func set_selected(sel: bool) -> void:
	_selected = sel
	_apply_shader_param("selected_t", 1.0 if sel else 0.0)
	if sel:
		z_index = 4
		_animate_lift(1.0)
	elif not is_hovered() and not has_focus():
		z_index = 0
		_animate_lift(0.0)


func play_bloom_pop() -> void:
	if _is_reduced_motion():
		return
	if is_instance_valid(_pop_tween):
		_pop_tween.kill()
	_status_badge.scale = Vector2(0.84, 0.84)
	_pop_tween = create_tween()
	_pop_tween.tween_property(_status_badge, "scale", Vector2(1.22, 1.22), 0.14) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_pop_tween.tween_property(_status_badge, "scale", Vector2.ONE, 0.14) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _on_mouse_entered() -> void:
	if not disabled and focus_mode != Control.FOCUS_NONE:
		grab_focus()
	zone_hovered.emit(zone_data, self)
	if not disabled:
		z_index = 5
		_animate_lift(1.0)


func _on_focus_entered() -> void:
	zone_hovered.emit(zone_data, self)
	if not disabled:
		z_index = 5
		_animate_lift(1.0)


func _on_mouse_exited() -> void:
	zone_unhovered.emit(self)
	if not _selected:
		z_index = 0
		_animate_lift(0.0)


func _on_pressed() -> void:
	if not disabled:
		zone_clicked.emit(self)


func _animate_lift(target_t: float) -> void:
	var target_scale := Vector2.ONE.lerp(Vector2(_lift_scale, _lift_scale), target_t)
	var target_pos := _base_pos + Vector2(0.0, -5.0 * target_t)
	if _is_reduced_motion():
		scale = target_scale
		position = target_pos
		_apply_shader_param("hover_t", target_t)
		return
	if is_instance_valid(_hover_tween):
		_hover_tween.kill()
	_hover_tween = create_tween().set_parallel(true)
	_hover_tween.tween_property(self, "scale", target_scale, 0.16) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_hover_tween.tween_property(self, "position", target_pos, 0.16) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	var smat := material as ShaderMaterial
	if smat != null:
		_hover_tween.tween_property(smat, "shader_parameter/hover_t", target_t, 0.16) \
				.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _apply_shader_param(param: String, value: float) -> void:
	var smat := material as ShaderMaterial
	if smat != null:
		smat.set_shader_parameter(param, value)


func _is_reduced_motion() -> bool:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm == null:
		return false
	var v: Variant = sm.get("reduced_motion")
	return v != null and bool(v)
