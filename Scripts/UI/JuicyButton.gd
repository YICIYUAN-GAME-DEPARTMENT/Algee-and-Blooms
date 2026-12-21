class_name JuicyButton
extends Button
## ==========================================================================
## JuicyButton — CC0 Easy Juicy Buttons hover tween + Option A sticker pop.
## ==========================================================================

var _scale_tween: Tween = null
var _hover_tween: Tween = null
var _base_rot: float = 0.0
var _tilt_dir: float = 1.0


func _ready() -> void:
	_base_rot = rotation
	_tilt_dir = -1.0 if (get_index() % 2 == 1) else 1.0
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_refresh_hover)
	focus_entered.connect(_refresh_hover)
	focus_exited.connect(_refresh_hover)
	resized.connect(_update_pivot)
	_update_pivot()


func _on_mouse_entered() -> void:
	if focus_mode != FOCUS_NONE and not disabled and is_visible_in_tree():
		grab_focus()
	_refresh_hover()


func _is_reduced_motion() -> bool:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm == null:
		return false
	var v: Variant = sm.get("reduced_motion")
	return v != null and bool(v)


func _refresh_hover() -> void:
	var on := is_hovered() or has_focus()
	var rm := _is_reduced_motion()
	if is_instance_valid(_scale_tween):
		_scale_tween.kill()
	if is_instance_valid(_hover_tween):
		_hover_tween.kill()

	# 驱动 Option A 波浪网点 Shader（若节点材质为 ShaderMaterial）
	if material is ShaderMaterial:
		var smat := material as ShaderMaterial
		smat.set_shader_parameter("reduced_motion", 1.0 if rm else 0.0)
		if rm:
			smat.set_shader_parameter("hover_t", 1.0 if on else 0.0)
		else:
			_hover_tween = create_tween()
			_hover_tween.tween_property(smat, "shader_parameter/hover_t", 1.0 if on else 0.0, 0.22 if on else 0.16) \
					.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	# 被容器拉伸成全宽（如选关整行按钮、HUD 全宽项）：放大必然超出父级
	# 可视区被裁掉左右两侧 → 用提亮代替缩放；独立尺寸按钮保留缩放与贴纸微倾动效。
	if size.x > custom_minimum_size.x + 1.0:
		z_index = 0
		scale = Vector2.ONE
		rotation = _base_rot
		modulate = Color(1.08, 1.06, 0.98, 1) if on else Color.WHITE
	else:
		z_index = 5 if on else 0
		modulate = Color.WHITE
		button_hover(self, on)


## CC0 · Godot 4.5+ · Easy Juicy Buttons (+ subtle sticker tilt)
func button_hover(button: Control, hovered: bool) -> Tween:
	if is_instance_valid(_scale_tween):
		_scale_tween.kill()
	var rm := _is_reduced_motion()
	var target_scale := Vector2.ONE * (1.06 if hovered else 1.0)
	var target_rot := _base_rot + ((deg_to_rad(1.1) * _tilt_dir) if (hovered and not rm) else 0.0)
	if rm:
		button.scale = Vector2.ONE
		button.rotation = _base_rot
		return null
	var tween := button.create_tween().set_parallel(true)
	_scale_tween = tween
	tween.tween_property(button, "scale", target_scale, 0.15).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(button, "rotation", target_rot, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	return tween


func _update_pivot() -> void:
	pivot_offset = size * 0.5
