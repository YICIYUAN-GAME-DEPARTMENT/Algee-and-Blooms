class_name DecorState
extends RefCounted
## ============================================================================
## DecorState — LevelDecorator 拆分后的装饰运行期状态容器（纯数据，无绘制逻辑）
## ----------------------------------------------------------------------------
## 职责：集中保存对外可读的装配快照（草 splat / 纯道具模式 / 外缘数量 / blend 格 / 贴花 / 道具槽位）、
##       ShaderMaterial 引用、遮挡登记表，以及 shader / 程序化纹理缓存。
## 不负责：节点创建、绘制顺序或任何玩法规则；生命周期随所属 LevelDecorator 实例。
## ============================================================================

## 运行时计算快照（供调试/验收核查，无规则副作用）
var grass_splat_active: bool = false
var props_only_obstacles_active: bool = false
var outskirt_rim_count: int = 0
var path_blend_cells: Dictionary = {}       # Vector2i -> {mask, col, alt}
var decal_placements: Array[Dictionary] = []  # {cell, offset, rotation, flip_h, scale, variant}
var matched_prop_slots: Array[Dictionary] = []  # {size, origin_cell, rule_id, tex, overhang_px, flip_h, scale_var, jitter}
var road_layout: Dictionary = {}
var surface_zones: Dictionary = {}  # Vector2i -> "asphalt" | "curb" | "sidewalk"

var dappled_mat: ShaderMaterial = null
var motion_mats: Array[ShaderMaterial] = []
var occludable_props: Array[Dictionary] = []
var shader_cache: Dictionary = {}
var tex_cache: Dictionary = {}


## 重入装配前清理运行期快照；shader / 纹理缓存保留，生命周期与拆分前一致（只随实例释放）。
func reset_runtime_state() -> void:
	dappled_mat = null
	motion_mats.clear()
	occludable_props.clear()
	grass_splat_active = false
	props_only_obstacles_active = false
	outskirt_rim_count = 0
	path_blend_cells.clear()
	decal_placements.clear()
	matched_prop_slots.clear()
	road_layout.clear()
	surface_zones.clear()
