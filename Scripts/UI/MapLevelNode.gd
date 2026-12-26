class_name MapLevelNode
extends Button
## ============================================================================
## MapLevelNode — 勘探大地图关卡/探索节点（表现层 · 手账原生版）
## ----------------------------------------------------------------------------
## 职责：展示单个手工关或章内未勘探随机区的视觉状态（locked/active/cleared/survey）、
##       响应悬停/聚焦/点击并转发信号；不承载玩法规则或存档逻辑。
## ============================================================================

signal node_hovered(entry: Dictionary)
signal node_activated(node: MapLevelNode)

const TEX_CLEARED := preload("res://Art/UI/Maps/Parts/MAP_Node_Cleared.png")
const TEX_PENDING := preload("res://Art/UI/Maps/Parts/MAP_Node_Pending.svg")
const TEX_LOCKED := preload("res://Art/UI/Maps/Parts/MAP_Node_Locked.svg")
const TEX_PETALS := preload("res://Art/Sprites/pental.png")

const TINT_NORMAL := Color(1.0, 1.0, 1.0, 1.0)
const TINT_PENDING := Color(1.0, 1.0, 1.0, 0.95)
const TINT_HOVER_PENDING := Color(0.90, 1.0, 1.0, 1.0)
const TINT_LOCKED := Color(1.0, 1.0, 1.0, 0.72)

var entry: Dictionary = {}
var is_survey := false
var node_state := "locked"

var _base_scale := Vector2.ONE
var _base_tint := TINT_NORMAL
var _hover_tween: Tween = null
var _pulse_tween: Tween = null
var _pop_tween: Tween = null

@onready var _finale_ring: TextureRect = $FinaleRing
@onready var _survey_ring: TextureRect = $SurveyRing
@onready var _icon: TextureRect = $Icon
@onready var _num_label: Label = $NumLabel


func _ready() -> void:
	mouse_entered.connect(_on_mouse_entered)
	mouse_exited.connect(_on_hover_exit)
	focus_entered.connect(_on_focus_entered)
	focus_exited.connect(_on_hover_exit)
	pressed.connect(_on_pressed)


func configure_level(level_entry: Dictionary, state: String) -> void:
	entry = level_entry.duplicate(true)
	is_survey = false
	node_state = state
	_stop_pulse()

	var lid := int(entry.get("id", 0))
	var role := str(entry.get("node_role", "branch"))
	_num_label.text = "%02d" % lid
	_finale_ring.visible = (role == "finale")
	_survey_ring.visible = false
	_base_scale = Vector2(1.12, 1.12) if role == "finale" else Vector2.ONE
	scale = _base_scale

	match state:
		"cleared":
			_icon.texture = TEX_CLEARED
			_set_icon_size(68.0)
			_base_tint = TINT_NORMAL
			_icon.modulate = _base_tint
			disabled = false
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			focus_mode = Control.FOCUS_ALL
		"active":
			_icon.texture = TEX_PENDING
			_set_icon_size(54.0)
			_base_tint = TINT_PENDING
			_icon.modulate = _base_tint
			disabled = false
			mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
			focus_mode = Control.FOCUS_ALL
		_:
			_icon.texture = TEX_LOCKED
			_set_icon_size(48.0)
			_base_tint = TINT_LOCKED
			_icon.modulate = _base_tint
			disabled = true
			mouse_default_cursor_shape = Control.CURSOR_ARROW
			focus_mode = Control.FOCUS_NONE


func configure_survey(act_id: int, unlocked: bool, random_blooms: int) -> void:
	entry = {
		"act_id": act_id,
		"is_survey": true,
		"unlocked": unlocked,
		"random_blooms": random_blooms,
	}
	is_survey = true
	node_state = "survey" if unlocked else "locked"
	_stop_pulse()

	_finale_ring.visible = false
	_survey_ring.visible = true
	_base_scale = Vector2.ONE
	scale = _base_scale
	_icon.texture = TEX_PETALS
	_set_icon_size(56.0)
	_num_label.text = "探索"

	if unlocked:
		_base_tint = TINT_NORMAL
		_icon.modulate = _base_tint
		_survey_ring.modulate.a = 0.85
		disabled = false
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		focus_mode = Control.FOCUS_ALL
		_start_survey_breathe()
	else:
		_base_tint = TINT_LOCKED
		_icon.modulate = _base_tint
		_survey_ring.modulate.a = 0.45
		disabled = true
		mouse_default_cursor_shape = Control.CURSOR_ARROW
		focus_mode = Control.FOCUS_NONE


func pin_anchor_position() -> Vector2:
	return position + size * 0.5 + Vector2(0.0, -14.0)


func play_bloom_pop() -> void:
	if _is_reduced_motion():
		return
	if is_instance_valid(_pop_tween):
		_pop_tween.kill()
	pivot_offset = size * 0.5
	scale = _base_scale * 0.84
	_pop_tween = create_tween()
	_pop_tween.tween_property(self, "scale", _base_scale * 1.18, 0.14) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_pop_tween.tween_property(self, "scale", _base_scale, 0.14) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _set_icon_size(px: float) -> void:
	var half := px * 0.5
	_icon.offset_left = -half
	_icon.offset_top = -half
	_icon.offset_right = half
	_icon.offset_bottom = half


func _on_mouse_entered() -> void:
	if not disabled and focus_mode != Control.FOCUS_NONE:
		grab_focus()
	node_hovered.emit(entry)
	if not disabled:
		if node_state == "active":
			_icon.modulate = TINT_HOVER_PENDING
		_tween_scale(_base_scale * 1.14)


func _on_focus_entered() -> void:
	node_hovered.emit(entry)
	if not disabled:
		if node_state == "active":
			_icon.modulate = TINT_HOVER_PENDING
		_tween_scale(_base_scale * 1.14)


func _on_hover_exit() -> void:
	if not has_focus():
		_icon.modulate = _base_tint
		_tween_scale(_base_scale)


func _on_pressed() -> void:
	if not disabled:
		node_activated.emit(self)


func _tween_scale(target: Vector2) -> void:
	if _is_reduced_motion():
		scale = target
		return
	if is_instance_valid(_hover_tween):
		_hover_tween.kill()
	pivot_offset = size * 0.5
	_hover_tween = create_tween()
	_hover_tween.tween_property(self, "scale", target, 0.12) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _start_survey_breathe() -> void:
	if _is_reduced_motion():
		_survey_ring.scale = Vector2.ONE
		_survey_ring.modulate.a = 0.85
		return
	_pulse_tween = create_tween().set_loops()
	_pulse_tween.tween_property(_survey_ring, "scale", Vector2(1.06, 1.06), 1.4) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_pulse_tween.parallel().tween_property(_survey_ring, "modulate:a", 0.58, 1.4) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_pulse_tween.tween_property(_survey_ring, "scale", Vector2(0.98, 0.98), 1.4) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_pulse_tween.parallel().tween_property(_survey_ring, "modulate:a", 0.88, 1.4) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func _stop_pulse() -> void:
	if is_instance_valid(_pulse_tween):
		_pulse_tween.kill()
		_pulse_tween = null
	if _survey_ring != null:
		_survey_ring.scale = Vector2.ONE
		_survey_ring.modulate.a = 0.85


func _is_reduced_motion() -> bool:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm == null:
		return false
	var v: Variant = sm.get("reduced_motion")
	return v != null and bool(v)
