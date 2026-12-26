class_name LevelDecorator
extends RefCounted
## ============================================================================
## LevelDecorator — 路线 B 4 层 2D 沙盘渲染与零额度光影氛围装配器（纯表现层）
## ----------------------------------------------------------------------------
## 职责：
##   1. 维护 1-4 幕生态预设（ACT_PRESETS）：暗部色温、水彩冷暖晕染、调色、光影模式与可选图集路径；
##   2. Layer 2（GroundPathBlend）：Dual-Grid 15 态 -> 5 母瓦查找表 + 低频确定性噪声过渡（缺图集静默跳过）；
##   3. Layer 3（GroundDecals）：语义感知离散贴花 + 0 额度出生点履带印 / 终点蓝花青蓝底光；
##   4. Layer 4（ObstacleProps）：2x2 -> 2x1 -> 1x1 有序规则多格覆盖栈 + Y-Sort（缺图集静默跳过）；
##   5. 4 项零额度 Shader 与氛围：BoardWatercolor、WallAoLayer 墙根伪 AO + ContactShadow、
##      DappledLightOverlay（响应 reduced_motion）、ActGradeLayer（layer=5）、LineBoil。
## 铁律：零规则改动、零 print()、全静态类型、无 _process 轮询。
## ----------------------------------------------------------------------------
## 拆分后的唯一对外 facade：公开 API / 常量 / 静态入口保持不变，内部按职责委托：
##   DecorPreset     — 幕次预设、特殊种子、确定性哈希/噪声与格工具；
##   DecorState      — 运行期快照、遮挡登记与 shader/纹理缓存容器；
##   DecorGround     — 地表层（PathBlend / GroundDecals / WallAo / Watercolor + splat / ContactShadow）；
##   DecorProps      — 道具匹配与摆放（令牌桶 / 占位 / canopy / 遮挡虚化）；
##   DecorAtmosphere — 底幕 / 棋盘距离场 / 外缘 rim / 晨雾光斑 / 调色 / line boil；
##   DecorTextures   — 程序化纹理与 Shader 资源缓存工具。
## ============================================================================

## 兼容旧入口的常量别名（权威数据在 DecorPreset，避免重复维护）。
const SHADER_BOARD_WATERCOLOR: String = DecorPreset.SHADER_BOARD_WATERCOLOR
const SHADER_DAPPLED_LIGHT: String = DecorPreset.SHADER_DAPPLED_LIGHT
const SHADER_ACT_COLOR_GRADE: String = DecorPreset.SHADER_ACT_COLOR_GRADE
const SHADER_LINE_BOIL: String = DecorPreset.SHADER_LINE_BOIL
const SHADER_RIM_VOID_FADE: String = DecorPreset.SHADER_RIM_VOID_FADE
const SHADER_GOD_RAYS: String = DecorPreset.SHADER_GOD_RAYS
const SHADER_MORNING_MIST: String = DecorPreset.SHADER_MORNING_MIST
const BIOME_CYAN: Color = DecorPreset.BIOME_CYAN
const SPECIAL_SEED_PRESETS: Dictionary = DecorPreset.SPECIAL_SEED_PRESETS
const RARITY_TIERS: Dictionary = DecorPreset.RARITY_TIERS
const ACT_PRESETS: Dictionary = DecorPreset.ACT_PRESETS
const DUAL_GRID_LUT: Dictionary = DecorPreset.DUAL_GRID_LUT
const CARDINAL_DIRS: Array[Vector2i] = DecorPreset.CARDINAL_DIRS
const DIAGONAL_DIRS: Array[Vector2i] = DecorPreset.DIAGONAL_DIRS
const UPRIGHT_DECAL_VARIANTS: Array[int] = DecorPreset.UPRIGHT_DECAL_VARIANTS


## 运行时计算快照（供调试/验收核查，无规则副作用）—— 读写转发到 DecorState，字段与语义同拆分前。
var grass_splat_active: bool:
	get:
		return _state.grass_splat_active
	set(value):
		_state.grass_splat_active = value
var props_only_obstacles_active: bool:
	get:
		return _state.props_only_obstacles_active
	set(value):
		_state.props_only_obstacles_active = value
var outskirt_rim_count: int:
	get:
		return _state.outskirt_rim_count
	set(value):
		_state.outskirt_rim_count = value
var path_blend_cells: Dictionary:
	get:
		return _state.path_blend_cells
	set(value):
		_state.path_blend_cells = value
var decal_placements: Array[Dictionary]:
	get:
		return _state.decal_placements
	set(value):
		_state.decal_placements = value
var matched_prop_slots: Array[Dictionary]:
	get:
		return _state.matched_prop_slots
	set(value):
		_state.matched_prop_slots = value
var road_layout: Dictionary:
	get:
		return _state.road_layout
	set(value):
		_state.road_layout = value
var surface_zones: Dictionary:
	get:
		return _state.surface_zones
	set(value):
		_state.surface_zones = value

var _state: DecorState
var _ground: DecorGround
var _props: DecorProps
var _atmo: DecorAtmosphere
var _road: DecorRoad


func _init() -> void:
	_state = DecorState.new()
	_ground = DecorGround.new(_state)
	_props = DecorProps.new(_state)
	_atmo = DecorAtmosphere.new(_state)
	_road = DecorRoad.new()


## 兼容静态入口：原样转发到 DecorPreset（外部调用方无需改动）。
static func get_act_preset(act_id: int) -> Dictionary:
	return DecorPreset.get_act_preset(act_id)


## 跨平台固定 32-bit FNV-1a 哈希（避免依赖引擎版本/平台相关的 String.hash()）
static func fnv1a_32(text: String) -> int:
	return DecorPreset.fnv1a_32(text)


## 装饰种子码路由器：空串回退默认值；命中特殊表走特殊规则；纯数字直解；其余走 FNV-1a
static func resolve_decor_seed(seed_code: String, fallback_seed: int) -> Dictionary:
	return DecorPreset.resolve_decor_seed(seed_code, fallback_seed)


## 机关花核多角度变体确定性选型：0=立姿 1=左斜 2=右斜 3=立苞→平展盛放 core.png（同种子跨设备 100% 一致）
static func pick_mech_variant(cell: Vector2i, seed_salt: int) -> int:
	return DecorPreset.pick_mech_variant(cell, seed_salt)


## 机关花核确定性左右镜像（配合 3 种姿态倍增视觉多样性，同种子跨设备 100% 一致）
static func pick_mech_flip_h(cell: Vector2i, seed_salt: int) -> bool:
	return DecorPreset.pick_mech_flip_h(cell, seed_salt)

## 主装配入口：在 Level._ready() 摆完棋盘与实体后调用。
## 重复调用会先清理旧装饰节点，手工关与随机关通用。
func apply(level_root: Node, config: Dictionary) -> void:
	if level_root == null:
		return
	var world: Node2D = config.get("world") as Node2D
	var ground: TileMapLayer = config.get("ground") as TileMapLayer
	var obstacles: TileMapLayer = config.get("obstacles") as TileMapLayer
	if world == null or ground == null or obstacles == null:
		return

	cleanup(level_root, world)

	var act_id: int = clampi(int(config.get("act_id", 1)), 1, 4)
	var preset: Dictionary = get_act_preset(act_id)
	var seed_salt: int = int(config.get("seed_salt", 1))
	var special_rules: Dictionary = config.get("special_rules", {})
	var reduced_motion: bool = bool(config.get("reduced_motion", false))
	var board_origin: Vector2i = config.get("board_origin", Vector2i.ZERO)
	var board_size: Vector2i = config.get("board_size", Vector2i(12, 12))
	var spawn_cell: Vector2i = config.get("spawn_cell", Vector2i.ZERO)
	var goal_cell: Vector2i = config.get("goal_cell", Vector2i.ZERO)
	var trail_dir: Vector2i = config.get("trail_dir", Vector2i.ZERO)

	var floor_set: Dictionary = DecorPreset.build_cell_set(config.get("floor_cells", []))
	if floor_set.is_empty():
		for c: Vector2i in ground.get_used_cells():
			floor_set[c] = true
	var obstacle_set: Dictionary = DecorPreset.build_cell_set(config.get("obstacle_cells", []))
	if obstacle_set.is_empty():
		for c: Vector2i in obstacles.get_used_cells():
			obstacle_set[c] = true

	var blocked_decal_cells: Dictionary = {}
	blocked_decal_cells[spawn_cell] = true
	blocked_decal_cells[goal_cell] = true
	var protected_beacons: Dictionary = {}
	protected_beacons[spawn_cell] = true
	protected_beacons[goal_cell] = true
	for fc: Vector2i in config.get("food_cells", []):
		blocked_decal_cells[fc] = true
	var mech_center_set: Dictionary = {}
	for mc: Vector2i in config.get("mech_centers", []):
		blocked_decal_cells[mc] = true
		protected_beacons[mc] = true
		mech_center_set[mc] = true

	# 0. 纯黑底幕 + 世界空间棋盘距离场（供外围封边羽化与光影裁剪复用）
	world.y_sort_enabled = true
	ground.z_index = -1
	obstacles.z_index = -1
	_atmo.build_void_backdrop(level_root, world, preset)
	var dist_info: Dictionary = _atmo.build_board_dist_texture(ground, floor_set, board_origin, board_size)

	# 1. Layer 2: Splatmap 双材质草土混合（首选）或 Dual-Grid 回退；道路幕次计算中心线与地表分区
	var use_splat: bool = _ground.has_grass_splat(preset)
	var blend_layer: TileMapLayer = null
	if not use_splat:
		blend_layer = _ground.build_path_blend(world, ground, floor_set, obstacle_set, board_origin, board_size, preset, seed_salt)
		if blend_layer != null:
			blend_layer.z_index = -1
	_state.road_layout = _road.build_road_layout(world, ground, floor_set, obstacle_set, board_origin, board_size, preset, seed_salt, special_rules)
	_state.surface_zones = _state.road_layout.get("surface_zones", {})

	# 2. Layer 3: GroundDecals + 出生点履带印 + 终点蓝花底光
	var decals_root: Node2D = _ground.build_ground_decals(world, ground, blend_layer, floor_set, obstacle_set, blocked_decal_cells, spawn_cell, goal_cell, trail_dir, preset, seed_salt, _state.surface_zones)
	decals_root.z_index = -1

	# 3. Layer 4: 有序规则多格覆盖栈 ObstacleProps（位于 Obstacles 之上；道路幕次按地表分区过滤图包 A/B）
	var obstacle_list: Array[Vector2i] = []
	for k: Variant in obstacle_set.keys():
		obstacle_list.append(k as Vector2i)
	_state.matched_prop_slots = _props.match_obstacle_props(obstacle_list, seed_salt, act_id, protected_beacons, special_rules, mech_center_set, _state.surface_zones)
	_state.props_only_obstacles_active = _props.build_obstacle_props(world, obstacles, _state.matched_prop_slots, preset)
	if _state.props_only_obstacles_active:
		obstacles.self_modulate = Color(1.0, 1.0, 1.0, 0.0)
	else:
		obstacles.self_modulate = Color.WHITE

	# 4. 墙根/悬崖 2D 伪 AO（纯道具模式下跳过方形障碍 AO，改由道具自身柔和接触投影表现）
	_ground.build_wall_ao_layer(world, decals_root, obstacles, floor_set, obstacle_set, preset, _state.props_only_obstacles_active)

	# 4.5. RPG Maker 式双圈外围封边（按幕次 rim_style 路由：密林围墙 / 高架桥墩与城市剪影）
	_atmo.build_outskirt_rim(world, ground, obstacles, floor_set, preset, dist_info, seed_salt)

	# 5. 世界空间水彩晕染 + 纸纹 Shader（Ground 叠加 Splatmap 草土混合或中心线宽马路）
	_ground.apply_watercolor_shader(ground, obstacles, blend_layer, preset, use_splat, floor_set, obstacle_set, board_origin, board_size, spawn_cell, goal_cell, seed_salt, _state.road_layout)

	# 6. 偏色接触阴影（Algee / Charlie / Goal / Food / Mechanism）
	_ground.apply_contact_shadows(config, preset)

	# 7. 动态斑驳光影叠层（World 下 z_index=3，按距离场裁剪防止纯黑背景出现矩形光片边界）
	_atmo.build_dappled_light(world, board_origin, board_size, preset, reduced_motion, dist_info)

	# 7.5. 清晨密林薄雾（z_index=2）与混沌丁达尔斜射光束（z_index=4）
	_atmo.build_morning_atmosphere(world, board_origin, board_size, preset, reduced_motion, dist_info)

	# 8. 全屏幕次调色与柔暗角（CanvasLayer layer=5）
	_atmo.build_act_grade_layer(level_root, preset)

	# 9. 绘本沸腾线（Food 挂载 LineBoil，Goal / MechNext 补充 boil_amp_px=0.85）
	_atmo.apply_boil_materials(config, reduced_motion)



## 清理之前装配出的全部纯表现节点，确保重入/重开安全无重名
func cleanup(level_root: Node, world: Node2D) -> void:
	_state.reset_runtime_state()

	if world != null:
		var bg_node: CanvasItem = world.get_node_or_null("Bg") as CanvasItem
		if bg_node != null:
			bg_node.visible = true
		var obs_layer: TileMapLayer = world.get_node_or_null("Obstacles") as TileMapLayer
		if obs_layer != null:
			obs_layer.self_modulate = Color.WHITE
		for node_name: String in ["OutskirtRimBack", "OutskirtRimFront", "GroundPathBlend", "GroundDecals", "WallAoLayer", "ObstacleProps", "MorningMistOverlay", "DappledLightOverlay", "GodRaysOverlay"]:
			var old_node: Node = world.get_node_or_null(node_name)
			if old_node != null:
				world.remove_child(old_node)
				old_node.queue_free()

	if level_root != null:
		for layer_name: String in ["VoidBackdropLayer", "ActGradeLayer"]:
			var old_layer: Node = level_root.get_node_or_null(layer_name)
			if old_layer != null:
				level_root.remove_child(old_layer)
				old_layer.queue_free()


## 同步「减少动态效果」设置到所有受控动态 Shader
func set_reduced_motion(enabled: bool) -> void:
	var val: float = 1.0 if enabled else 0.0
	if is_instance_valid(_state.dappled_mat):
		_state.dappled_mat.set_shader_parameter("reduced_motion", val)
	var alive: Array[ShaderMaterial] = []
	for mat: ShaderMaterial in _state.motion_mats:
		if is_instance_valid(mat):
			mat.set_shader_parameter("reduced_motion", val)
			alive.append(mat)
	_state.motion_mats = alive


## 高大障碍与外围灌木遮挡平滑虚化：支持传入 Vector2i 格或 {"rect": Rect2, "sort_y": float}
## 仅当活跃实体位于精灵排序基准线北侧（item_sort_y < entry_sort_y）且实际像素包围盒重叠时淡出至 0.36
func update_occlusion_reveal(active_items: Array, reduced_motion: bool = false) -> void:
	_props.update_occlusion_reveal(active_items, reduced_motion)


## 有序规则多格覆盖栈 + 4 级稀有度灵活令牌桶冷却 + 2D 最小排斥间距 + 确定性乱序扫描。
func match_obstacle_props(
	obstacle_cells: Array,
	seed_salt: int,
	act_id: int = 1,
	protected_beacons: Dictionary = {},
	special_rules: Dictionary = {},
	mech_center_set: Dictionary = {},
	surface_zones: Dictionary = {}
) -> Array[Dictionary]:
	return _props.match_obstacle_props(obstacle_cells, seed_salt, act_id, protected_beacons, special_rules, mech_center_set, surface_zones)
