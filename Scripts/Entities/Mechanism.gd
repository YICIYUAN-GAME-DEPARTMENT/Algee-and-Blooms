@tool
class_name Mechanism
extends CellEntity
## ============================================================================
## Mechanism — 机关核心（关卡中放置 1 个节点 = 机关核心 C）
## ----------------------------------------------------------------------------
## 只保留核心贴图与初始阶段；占格/生长/死局规则在 LevelState（纯逻辑层）。
## 核心格由 MechanismCells 图层铺生长体瓦，本节点 Core Sprite 用 z_index=1
## 浮在瓦片层之上画核心外观。
## 阶段允许负值（最低 -10）：负值不扩张、不占格，只把核心染色成蓝色，越负越深。
## ============================================================================

## 初始阶段（默认 0；可为负，最低 -10）；本关最高 cap 由 Level 的
## mechanism_max_level_override 解析
@export var initial_level: int = 0:
	set(v):
		initial_level = clampi(v, MIN_LEVEL, 4)
		_current_level = initial_level
		queue_redraw()

const MIN_LEVEL := -10
const TEX_DORMANT_VARIANTS: Array[Texture2D] = [
	preload("res://Art/Sprites/MechCore/CORE_Dormant_Upright.png"),
	preload("res://Art/Sprites/MechCore/CORE_Dormant_Left.png"),
	preload("res://Art/Sprites/MechCore/CORE_Dormant_Right.png"),
]
const TEX_ACTIVE_VARIANTS: Array[Texture2D] = [
	preload("res://Art/Sprites/MechCore/CORE_Active_Upright.png"),
	preload("res://Art/Sprites/MechCore/CORE_Active_Left.png"),
	preload("res://Art/Sprites/MechCore/CORE_Active_Right.png"),
	preload("res://Art/Sprites/core.png"),
]
const TEX_PIP_BLUE: Texture2D = preload("res://Art/Sprites/MechCore/PIP_DewBlue.svg")
const TEX_PIP_STAR5: Texture2D = preload("res://Art/Sprites/MechCore/PIP_DewStar5.svg")
const TEX_PIP_WAKE: Texture2D = preload("res://Art/Sprites/MechCore/PIP_DewWake.svg")
const FLORA_SWAY_SHADER: Shader = preload("res://Resources/Shaders/FloraSway.gdshader")

var blueprint_preview := false
var _on_obstacle := false
var _variant_idx := 0
var _base_core_pos := Vector2.ZERO
var _is_claimed := false
var _flip_h := false
var _current_level: int = 0
var _wake_urgent := false
var _reduced_motion := false
var _wake_sway_mat: ShaderMaterial = null
var _wake_halo_tween: Tween = null
var _pip_pop_tween: Tween = null

@onready var _core: Sprite2D = $Core
@onready var _wake_halo: Sprite2D = get_node_or_null("WakeHalo") as Sprite2D
@onready var _dormant_pips: Node2D = get_node_or_null("DormantPips") as Node2D
@onready var _pips: Array[Sprite2D] = [
	get_node_or_null("DormantPips/Pip0") as Sprite2D,
	get_node_or_null("DormantPips/Pip1") as Sprite2D,
	get_node_or_null("DormantPips/Pip2") as Sprite2D,
	get_node_or_null("DormantPips/Pip3") as Sprite2D,
	get_node_or_null("DormantPips/Pip4") as Sprite2D,
]


func _ready() -> void:
	# 核心格也铺生长体瓦，由 Level.gd 统一单轴 Y-Sort（+36）浮在粉花丛（-18）/同格低障碍（+34.56）之上、查理（+37）/阿吉（+38）之下
	z_index = 0
	super._ready()
	if _core != null:
		_base_core_pos = _core.position
	_current_level = initial_level
	set_current_level(initial_level)


## 配置纯花多角度变体（与障碍/幕次完全解耦，由 LevelDecorator 按格坐标与种子确定性选型）。
func configure_visual(on_obstacle: bool, variant_idx: int, base_core_pos: Vector2, flip_h: bool = false) -> void:
	_on_obstacle = on_obstacle
	_variant_idx = posmod(variant_idx, TEX_ACTIVE_VARIANTS.size())
	_base_core_pos = base_core_pos
	_flip_h = flip_h
	_apply_core_visual()
	_update_dormant_indicator(_current_level)


## 返回当前姿态的基础缩放（供生长弹跳动画回弹使用，避免被重置回 1.0）。
func get_core_base_scale() -> Vector2:
	if _is_claimed:
		return Vector2(1.04, 1.04)
	return Vector2(0.92, 0.92) if _on_obstacle else Vector2(0.86, 0.86)


## 同步当前阶段与当前格是否已被花丛占据，自动切换「收拢小花苞/全开盛放花」纹理。
func set_growth_visual(level: int, center_claimed: bool) -> void:
	_is_claimed = center_claimed
	_apply_core_visual()
	set_current_level(level)


## 同步倒计时紧迫度与「减少动态效果」设置（驱动 lv=-1 临醒花苞摇曳与光晕呼吸）。
func set_wake_urgency(urgent: bool, reduced_motion: bool) -> void:
	_wake_urgent = urgent
	_reduced_motion = reduced_motion
	_sync_wake_fx()


func _apply_core_visual() -> void:
	if _core == null or blueprint_preview:
		if blueprint_preview:
			z_index = 2
			queue_redraw()
		return
	if _is_claimed:
		_core.texture = TEX_ACTIVE_VARIANTS[_variant_idx]
	else:
		var d_idx := _variant_idx if _variant_idx < TEX_DORMANT_VARIANTS.size() else 0
		_core.texture = TEX_DORMANT_VARIANTS[d_idx]
	_core.flip_h = _flip_h
	_core.scale = get_core_base_scale()
	_core.position = _base_core_pos + (Vector2(0.0, -8.0 if _is_claimed else -6.0) if _on_obstacle else Vector2.ZERO)
	if _wake_halo != null:
		_wake_halo.position = _core.position
	if _dormant_pips != null:
		_dormant_pips.position = _core.position + Vector2(0.0, 26.0)


## 同步当前阶段外观：≥0 原色；负值染蓝（-1 起跳 45% 确保一眼可辨，到 -10 单调加深至深钴蓝），并更新底部露珠与临醒光晕。
func set_current_level(level: int) -> void:
	var prev_level := _current_level
	_current_level = level
	if _core == null or blueprint_preview:
		if blueprint_preview:
			z_index = 2
			queue_redraw()
		return
	if level >= 0:
		_core.modulate = Color.WHITE
	else:
		var frac := clampf(float(-level - 1) / float(-MIN_LEVEL - 1), 0.0, 1.0)
		var t := lerpf(0.45, 1.0, frac)
		_core.modulate = Color.WHITE.lerp(Color(0.22, 0.42, 0.98, 1.0), t)
	_update_dormant_indicator(prev_level)


static func _arc_offsets(count: int) -> Array[Vector2]:
	match count:
		1:
			return [Vector2(0.0, 4.0)]
		2:
			return [Vector2(-10.0, 2.0), Vector2(10.0, 2.0)]
		3:
			return [Vector2(-19.0, -1.0), Vector2(0.0, 4.0), Vector2(19.0, -1.0)]
		4:
			return [Vector2(-26.0, -4.0), Vector2(-9.0, 3.0), Vector2(9.0, 3.0), Vector2(26.0, -4.0)]
		5:
			return [Vector2(-32.0, -8.0), Vector2(-16.0, 1.0), Vector2(0.0, 5.0), Vector2(16.0, 1.0), Vector2(32.0, -8.0)]
	return []


func _update_dormant_indicator(prev_level: int) -> void:
	if _current_level >= 0:
		if _dormant_pips != null:
			_dormant_pips.visible = false
			_dormant_pips.scale = Vector2.ONE
		if _wake_halo != null:
			_wake_halo.visible = false
		_kill_wake_halo_tween()
		if _core != null:
			_core.material = null
		return

	var cycles := maxi(-_current_level, 1)
	if _dormant_pips != null:
		_dormant_pips.visible = true
		_dormant_pips.position = (_core.position if _core != null else _base_core_pos) + Vector2(0.0, 26.0)
		var pip_texs: Array[Texture2D] = []
		var pip_scales: Array[float] = []
		if cycles == 1:
			pip_texs.append(TEX_PIP_WAKE)
			pip_scales.append(0.95)
		else:
			@warning_ignore("integer_division")
			var stars := cycles / 5
			var ones := cycles % 5
			for _i: int in range(stars):
				pip_texs.append(TEX_PIP_STAR5)
				pip_scales.append(0.85)
			for _j: int in range(ones):
				pip_texs.append(TEX_PIP_BLUE)
				pip_scales.append(0.78)
		var count := mini(pip_texs.size(), _pips.size())
		var offsets := _arc_offsets(count)
		for i: int in range(_pips.size()):
			var pip := _pips[i]
			if pip == null:
				continue
			if i < count:
				pip.visible = true
				pip.texture = pip_texs[i]
				pip.position = offsets[i]
				var s := pip_scales[i]
				pip.scale = Vector2(s, s)
			else:
				pip.visible = false

		if prev_level < 0 and _current_level > prev_level and not _reduced_motion and not Engine.is_editor_hint() and is_inside_tree():
			if is_instance_valid(_pip_pop_tween):
				_pip_pop_tween.kill()
			_dormant_pips.scale = Vector2(1.18, 1.18)
			_pip_pop_tween = create_tween()
			_pip_pop_tween.tween_property(_dormant_pips, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		else:
			_dormant_pips.scale = Vector2.ONE

	if _current_level == -1:
		if _wake_halo != null:
			_wake_halo.visible = true
			_wake_halo.position = _core.position if _core != null else _base_core_pos
		if _core != null and not Engine.is_editor_hint():
			if _wake_sway_mat == null:
				_wake_sway_mat = ShaderMaterial.new()
				_wake_sway_mat.shader = FLORA_SWAY_SHADER
				_wake_sway_mat.set_shader_parameter("sway_amp", 1.5)
				_wake_sway_mat.set_shader_parameter("sway_speed", 2.0)
				_wake_sway_mat.set_shader_parameter("pulse_amp", 0.14)
				_wake_sway_mat.set_shader_parameter("pulse_speed", 2.6)
				_wake_sway_mat.set_shader_parameter("pulse_tint", Color(0.98, 0.56, 0.52, 1.0))
				_wake_sway_mat.set_shader_parameter("tint_strength", 0.24)
				_wake_sway_mat.set_shader_parameter("use_uv_anchor", 1.0)
				_wake_sway_mat.set_shader_parameter("boil_amp_px", 0.0)
			_core.material = _wake_sway_mat
		_sync_wake_fx()
	else:
		if _wake_halo != null:
			_wake_halo.visible = false
		_kill_wake_halo_tween()
		if _core != null:
			_core.material = null


func _kill_wake_halo_tween() -> void:
	if is_instance_valid(_wake_halo_tween):
		_wake_halo_tween.kill()
		_wake_halo_tween = null


func _sync_wake_fx() -> void:
	if _wake_sway_mat != null:
		_wake_sway_mat.set_shader_parameter("urgency", 1.0 if _wake_urgent else 0.0)
		_wake_sway_mat.set_shader_parameter("reduced_motion", 1.0 if _reduced_motion else 0.0)
	_kill_wake_halo_tween()
	if _wake_halo == null:
		return
	if _current_level != -1:
		_wake_halo.visible = false
		return
	_wake_halo.visible = true
	if _reduced_motion or Engine.is_editor_hint() or not is_inside_tree():
		_wake_halo.modulate.a = 0.65
		_wake_halo.scale = Vector2.ONE
		return
	var half_sec := 0.42 if _wake_urgent else 0.72
	_wake_halo.modulate.a = 0.42
	_wake_halo.scale = Vector2(0.92, 0.92)
	_wake_halo_tween = create_tween().set_loops().set_parallel(true)
	_wake_halo_tween.tween_property(_wake_halo, "modulate:a", 0.85, half_sec).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_wake_halo_tween.tween_property(_wake_halo, "scale", Vector2(1.06, 1.06), half_sec).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_wake_halo_tween.chain().set_parallel(true)
	_wake_halo_tween.tween_property(_wake_halo, "modulate:a", 0.42, half_sec).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_wake_halo_tween.tween_property(_wake_halo, "scale", Vector2(0.92, 0.92), half_sec).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)


func _draw() -> void:
	if not Engine.is_editor_hint() and not blueprint_preview:
		return
	var font := ThemeDB.fallback_font
	if font == null:
		return
	var label := str(initial_level)
	var badge_bg := Color(0.18, 0.30, 0.48, 0.94) if initial_level < 0 else Color(0.16, 0.19, 0.18, 0.92)
	var badge_rect := Rect2(Vector2(-18.0, 14.0), Vector2(36.0, 22.0))
	draw_rect(badge_rect, badge_bg, true)
	draw_rect(badge_rect, Color(0.95, 0.92, 0.86, 0.88), false, 1.5)
	draw_string(font, Vector2(-18.0, 30.0), label, HORIZONTAL_ALIGNMENT_CENTER, 36.0, 14, Color.WHITE)
