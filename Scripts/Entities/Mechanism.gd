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
@export var initial_level: int = 0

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

var _on_obstacle := false
var _variant_idx := 0
var _base_core_pos := Vector2.ZERO
var _is_claimed := false
var _flip_h := false

@onready var _core: Sprite2D = $Core


func _ready() -> void:
	# 核心格也铺生长体瓦，由 Level.gd 统一单轴 Y-Sort（+36）浮在粉花丛（-18）/同格低障碍（+34.56）之上、查理（+37）/阿吉（+38）之下
	z_index = 0
	super._ready()
	if _core != null:
		_base_core_pos = _core.position
	set_current_level(initial_level)


## 配置纯花多角度变体（与障碍/幕次完全解耦，由 LevelDecorator 按格坐标与种子确定性选型）。
func configure_visual(on_obstacle: bool, variant_idx: int, base_core_pos: Vector2, flip_h: bool = false) -> void:
	_on_obstacle = on_obstacle
	_variant_idx = posmod(variant_idx, TEX_ACTIVE_VARIANTS.size())
	_base_core_pos = base_core_pos
	_flip_h = flip_h
	_apply_core_visual()


## 返回当前姿态的基础缩放（供生长弹跳动画回弹使用，避免被重置回 1.0）。
func get_core_base_scale() -> Vector2:
	if _is_claimed:
		return Vector2(1.04, 1.04)
	return Vector2(0.92, 0.92) if _on_obstacle else Vector2(0.86, 0.86)


## 同步当前阶段与当前格是否已被花丛占据，自动切换「收拢小花苞/全开盛放花」纹理。
func set_growth_visual(level: int, center_claimed: bool) -> void:
	set_current_level(level)
	_is_claimed = center_claimed
	_apply_core_visual()


func _apply_core_visual() -> void:
	if _core == null:
		return
	if _is_claimed:
		_core.texture = TEX_ACTIVE_VARIANTS[_variant_idx]
	else:
		var d_idx := _variant_idx if _variant_idx < TEX_DORMANT_VARIANTS.size() else 0
		_core.texture = TEX_DORMANT_VARIANTS[d_idx]
	_core.flip_h = _flip_h
	_core.scale = get_core_base_scale()
	_core.position = _base_core_pos + (Vector2(0.0, -8.0 if _is_claimed else -6.0) if _on_obstacle else Vector2.ZERO)


## 同步当前阶段外观：≥0 原色；负值染蓝（-1 起跳 45% 确保一眼可辨，到 -10 单调加深至深钴蓝）。
func set_current_level(level: int) -> void:
	if _core == null:
		return
	if level >= 0:
		_core.modulate = Color.WHITE
		return
	var frac := clampf(float(-level - 1) / float(-MIN_LEVEL - 1), 0.0, 1.0)
	var t := lerpf(0.45, 1.0, frac)
	_core.modulate = Color.WHITE.lerp(Color(0.22, 0.42, 0.98, 1.0), t)
