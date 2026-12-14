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
## ============================================================================

const SHADER_BOARD_WATERCOLOR := "res://Resources/Shaders/BoardWatercolor.gdshader"
const SHADER_DAPPLED_LIGHT := "res://Resources/Shaders/DappledLight.gdshader"
const SHADER_ACT_COLOR_GRADE := "res://Resources/Shaders/ActColorGrade.gdshader"
const SHADER_LINE_BOIL := "res://Resources/Shaders/LineBoil.gdshader"

const BIOME_CYAN := Color("#45D8E8")

## 1-4 幕视觉预设（对齐 docs/art/风格圣经与锚点索引.md §2/§4 与执行方案 §2.3）
const ACT_PRESETS: Dictionary = {
	1: {
		"name": "静默密林",
		"shadow_color": Color("#2A3328"),
		"sun_color": Color(1.0, 0.96, 0.84, 1.0),
		"light_strength": 0.14,
		"shadow_strength": 0.12,
		"drift_speed": 0.18,
		"wash_warm": Color(1.04, 1.01, 0.94, 1.0),
		"wash_cool": Color(0.94, 0.98, 1.02, 1.0),
		"wash_strength": 0.065,
		"wash_scale": 0.0022,
		"paper_strength": 0.045,
		"paper_scale": 0.085,
		"grade_tint": Color(0.99, 1.01, 0.96, 1.0),
		"grade_strength": 0.07,
		"vignette_strength": 0.18,
		"vignette_softness": 0.55,
		"pattern_mode": 0,
		"path_blend_tex": "",
		"grass_seamless_tex": "res://Art/Tiles/TILE_Act1_GrassSeamless.png",
		"hide_obstacle_tiles_when_props_ready": true,
		"decal_atlas_tex": "res://Art/Decals/DECALS_Act1.png",
		"prop_specs": [
			{"id": "act1_stump_2x2", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act1_Stump_2x2.png", "overhang_px": 20.0},
			{"id": "act1_log_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act1_Log_2x1.png", "overhang_px": 18.0},
			{"id": "act1_stump_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_Stump_1x1.png", "overhang_px": 16.0},
		],
		"prop_pool_1x1": [
			{"id": "act1_stump_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_Stump_1x1.png", "overhang_px": 16.0},
			{"id": "act1_boulder_a_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_BoulderA_1x1.png", "overhang_px": 16.0},
			{"id": "act1_boulder_b_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_BoulderB_1x1.png", "overhang_px": 16.0},
			{"id": "act1_mossrock_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_MossRock_1x1.png", "overhang_px": 16.0},
		],
		"prop_landmark_1x1": {"id": "act1_sign_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_Sign_1x1.png", "overhang_px": 16.0},
	},
	2: {
		"name": "外围高架与街区",
		"shadow_color": Color("#2C2F30"),
		"sun_color": Color(1.0, 0.94, 0.80, 1.0),
		"light_strength": 0.15,
		"shadow_strength": 0.11,
		"drift_speed": 0.16,
		"wash_warm": Color(1.05, 1.01, 0.93, 1.0),
		"wash_cool": Color(0.95, 0.97, 1.01, 1.0),
		"wash_strength": 0.06,
		"wash_scale": 0.0022,
		"paper_strength": 0.045,
		"paper_scale": 0.085,
		"grade_tint": Color(1.02, 0.99, 0.95, 1.0),
		"grade_strength": 0.07,
		"vignette_strength": 0.17,
		"vignette_softness": 0.55,
		"pattern_mode": 1,
		"path_blend_tex": "res://Art/Tiles/TILE_Act2_PathBlend.png",
		"decal_atlas_tex": "res://Art/Decals/DECALS_Act2.png",
		"prop_specs": [
			{"id": "act2_ruin_2x2", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act2_Ruin_2x2.png", "overhang_px": 20.0},
			{"id": "act2_barrier_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act2_Barrier_2x1.png", "overhang_px": 18.0},
			{"id": "act2_pillar_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act2_Pillar_1x1.png", "overhang_px": 16.0},
		],
	},
	3: {
		"name": "沉没地铁与温室",
		"shadow_color": Color("#1F2D3A"),
		"sun_color": Color(0.86, 0.94, 1.0, 1.0),
		"light_strength": 0.13,
		"shadow_strength": 0.14,
		"drift_speed": 0.14,
		"wash_warm": Color(0.98, 1.01, 1.02, 1.0),
		"wash_cool": Color(0.90, 0.95, 1.04, 1.0),
		"wash_strength": 0.07,
		"wash_scale": 0.0022,
		"paper_strength": 0.045,
		"paper_scale": 0.085,
		"grade_tint": Color(0.94, 0.98, 1.04, 1.0),
		"grade_strength": 0.08,
		"vignette_strength": 0.20,
		"vignette_softness": 0.52,
		"pattern_mode": 2,
		"path_blend_tex": "res://Art/Tiles/TILE_Act3_PathBlend.png",
		"decal_atlas_tex": "res://Art/Decals/DECALS_Act3.png",
		"prop_specs": [
			{"id": "act3_planter_2x2", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act3_Planter_2x2.png", "overhang_px": 20.0},
			{"id": "act3_turnstile_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act3_Turnstile_2x1.png", "overhang_px": 18.0},
			{"id": "act3_steel_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act3_Steel_1x1.png", "overhang_px": 16.0},
		],
	},
	4: {
		"name": "旧文明核心",
		"shadow_color": Color("#252C34"),
		"sun_color": Color(0.92, 0.96, 1.0, 1.0),
		"light_strength": 0.11,
		"shadow_strength": 0.13,
		"drift_speed": 0.12,
		"wash_warm": Color(1.01, 1.01, 0.99, 1.0),
		"wash_cool": Color(0.93, 0.96, 1.02, 1.0),
		"wash_strength": 0.055,
		"wash_scale": 0.0022,
		"paper_strength": 0.04,
		"paper_scale": 0.085,
		"grade_tint": Color(0.97, 0.99, 1.03, 1.0),
		"grade_strength": 0.07,
		"vignette_strength": 0.19,
		"vignette_softness": 0.55,
		"pattern_mode": 3,
		"path_blend_tex": "res://Art/Tiles/TILE_Act4_PathBlend.png",
		"decal_atlas_tex": "res://Art/Decals/DECALS_Act4.png",
		"prop_specs": [
			{"id": "act4_pod_2x2", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act4_Pod_2x2.png", "overhang_px": 20.0},
			{"id": "act4_cabinet_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act4_Cabinet_2x1.png", "overhang_px": 18.0},
			{"id": "act4_terminal_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act4_Terminal_1x1.png", "overhang_px": 16.0},
		],
	},
}

## Dual-Grid 15 态 -> 5 母瓦（col 0..4）+ 二面体变换查找表：
## 位序（与 Level.CORNER_OFFS 一致）：bit0=TL(1), bit1=TR(2), bit2=BL(4), bit3=BR(8)
## 母瓦列：col0=15(全满), col1=1(单角TL), col2=3(上直边TL+TR), col3=9(对角TL+BR), col4=14(三缺一~TL)
## Godot 变换应用顺序：先 TRANSPOSE，后 FLIP_H / FLIP_V。
const DUAL_GRID_LUT: Dictionary = {
	1: [1, 0],
	2: [1, TileSetAtlasSource.TRANSFORM_FLIP_H],
	3: [2, 0],
	4: [1, TileSetAtlasSource.TRANSFORM_FLIP_V],
	5: [2, TileSetAtlasSource.TRANSFORM_TRANSPOSE],
	6: [3, TileSetAtlasSource.TRANSFORM_FLIP_H],
	7: [4, TileSetAtlasSource.TRANSFORM_FLIP_H | TileSetAtlasSource.TRANSFORM_FLIP_V],
	8: [1, TileSetAtlasSource.TRANSFORM_FLIP_H | TileSetAtlasSource.TRANSFORM_FLIP_V],
	9: [3, 0],
	10: [2, TileSetAtlasSource.TRANSFORM_TRANSPOSE | TileSetAtlasSource.TRANSFORM_FLIP_H],
	11: [4, TileSetAtlasSource.TRANSFORM_FLIP_V],
	12: [2, TileSetAtlasSource.TRANSFORM_FLIP_V],
	13: [4, TileSetAtlasSource.TRANSFORM_FLIP_H],
	14: [4, 0],
	15: [0, 0],
}

const CARDINAL_DIRS: Array[Vector2i] = [
	Vector2i.UP,
	Vector2i.DOWN,
	Vector2i.LEFT,
	Vector2i.RIGHT,
]

const DIAGONAL_DIRS: Array[Vector2i] = [
	Vector2i(-1, -1),
	Vector2i(1, -1),
	Vector2i(-1, 1),
	Vector2i(1, 1),
]

## 具有明确正立上下朝向与受光面的贴花（严禁 360° 倒转，仅允许微倾 + 水平镜像）
const UPRIGHT_DECAL_VARIANTS: Array[int] = [0, 1, 2, 3, 5]

## 运行时计算快照（供调试/验收核查，无规则副作用）
var grass_splat_active: bool = false
var props_only_obstacles_active: bool = false
var path_blend_cells: Dictionary = {}       # Vector2i -> {mask, col, alt}
var decal_placements: Array[Dictionary] = []  # {cell, offset, rotation, flip_h, scale, variant}
var matched_prop_slots: Array[Dictionary] = []  # {size, origin_cell, rule_id, tex, overhang_px, flip_h, scale_var, jitter}

var _dappled_mat: ShaderMaterial = null
var _motion_mats: Array[ShaderMaterial] = []
var _shader_cache: Dictionary = {}
var _tex_cache: Dictionary = {}


static func get_act_preset(act_id: int) -> Dictionary:
	var clamped_id: int = clampi(act_id, 1, 4)
	return ACT_PRESETS.get(clamped_id, ACT_PRESETS[1])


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
	var reduced_motion: bool = bool(config.get("reduced_motion", false))
	var board_origin: Vector2i = config.get("board_origin", Vector2i.ZERO)
	var board_size: Vector2i = config.get("board_size", Vector2i(12, 12))
	var spawn_cell: Vector2i = config.get("spawn_cell", Vector2i.ZERO)
	var goal_cell: Vector2i = config.get("goal_cell", Vector2i.ZERO)
	var trail_dir: Vector2i = config.get("trail_dir", Vector2i.ZERO)

	var floor_set: Dictionary = _build_cell_set(config.get("floor_cells", []))
	if floor_set.is_empty():
		for c: Vector2i in ground.get_used_cells():
			floor_set[c] = true
	var obstacle_set: Dictionary = _build_cell_set(config.get("obstacle_cells", []))
	if obstacle_set.is_empty():
		for c: Vector2i in obstacles.get_used_cells():
			obstacle_set[c] = true

	var blocked_decal_cells: Dictionary = {}
	blocked_decal_cells[spawn_cell] = true
	blocked_decal_cells[goal_cell] = true
	for fc: Vector2i in config.get("food_cells", []):
		blocked_decal_cells[fc] = true
	for mc: Vector2i in config.get("mech_centers", []):
		blocked_decal_cells[mc] = true

	# 1. Layer 2: Splatmap 双材质草土混合（首选）或 Dual-Grid 回退
	var use_splat: bool = _has_grass_splat(preset)
	var blend_layer: TileMapLayer = null
	if not use_splat:
		blend_layer = _build_path_blend(world, ground, floor_set, obstacle_set, board_origin, board_size, preset, seed_salt)

	# 2. Layer 3: GroundDecals + 出生点履带印 + 终点蓝花底光
	var decals_root: Node2D = _build_ground_decals(world, ground, blend_layer, floor_set, obstacle_set, blocked_decal_cells, spawn_cell, goal_cell, trail_dir, preset, seed_salt)

	# 3. Layer 4: 有序规则多格覆盖栈 ObstacleProps（位于 Obstacles 之上）
	var obstacle_list: Array[Vector2i] = []
	for k: Variant in obstacle_set.keys():
		obstacle_list.append(k as Vector2i)
	matched_prop_slots = match_obstacle_props(obstacle_list, seed_salt, act_id)
	props_only_obstacles_active = _build_obstacle_props(world, obstacles, matched_prop_slots, preset)
	if props_only_obstacles_active:
		obstacles.self_modulate = Color(1.0, 1.0, 1.0, 0.0)
	else:
		obstacles.self_modulate = Color.WHITE

	# 4. 墙根/悬崖 2D 伪 AO（纯道具模式下跳过方形障碍 AO，改由道具自身柔和接触投影表现）
	_build_wall_ao_layer(world, decals_root, obstacles, floor_set, obstacle_set, preset, props_only_obstacles_active)

	# 5. 世界空间水彩晕染 + 纸纹 Shader（Ground 叠加 Splatmap 草土混合）
	_apply_watercolor_shader(ground, obstacles, blend_layer, preset, use_splat, floor_set, obstacle_set, board_origin, board_size, spawn_cell, goal_cell, seed_salt)

	# 6. 偏色接触阴影（Algee / Charlie / Goal / Food / Mechanism）
	_apply_contact_shadows(config, preset)

	# 7. 动态斑驳光影叠层（World 下 z_index=3）
	_build_dappled_light(world, board_origin, board_size, preset, reduced_motion)

	# 8. 全屏幕次调色与柔暗角（CanvasLayer layer=5）
	_build_act_grade_layer(level_root, preset)

	# 9. 绘本沸腾线（Food 挂载 LineBoil，Goal / MechNext 补充 boil_amp_px=0.85）
	_apply_boil_materials(config, reduced_motion)


## 清理之前装配出的全部纯表现节点，确保重入/重开安全无重名
func cleanup(level_root: Node, world: Node2D) -> void:
	_dappled_mat = null
	_motion_mats.clear()
	grass_splat_active = false
	props_only_obstacles_active = false
	path_blend_cells.clear()
	decal_placements.clear()
	matched_prop_slots.clear()

	if world != null:
		var obs_layer: TileMapLayer = world.get_node_or_null("Obstacles") as TileMapLayer
		if obs_layer != null:
			obs_layer.self_modulate = Color.WHITE
		for node_name: String in ["GroundPathBlend", "GroundDecals", "WallAoLayer", "ObstacleProps", "DappledLightOverlay"]:
			var old_node: Node = world.get_node_or_null(node_name)
			if old_node != null:
				world.remove_child(old_node)
				old_node.queue_free()

	if level_root != null:
		var old_grade: Node = level_root.get_node_or_null("ActGradeLayer")
		if old_grade != null:
			level_root.remove_child(old_grade)
			old_grade.queue_free()


## 同步「减少动态效果」设置到所有受控动态 Shader
func set_reduced_motion(enabled: bool) -> void:
	var val: float = 1.0 if enabled else 0.0
	if is_instance_valid(_dappled_mat):
		_dappled_mat.set_shader_parameter("reduced_motion", val)
	var alive: Array[ShaderMaterial] = []
	for mat: ShaderMaterial in _motion_mats:
		if is_instance_valid(mat):
			mat.set_shader_parameter("reduced_motion", val)
			alive.append(mat)
	_motion_mats = alive


## 有序规则多格覆盖栈：严格按 2x2 -> 2x1（横向防连拼）-> 1x1（稀有路牌 + 4 类自然道具防同邻）优先级匹配障碍格。
func match_obstacle_props(obstacle_cells: Array, seed_salt: int, act_id: int = 1) -> Array[Dictionary]:
	var preset: Dictionary = get_act_preset(act_id)
	var specs: Array = preset.get("prop_specs", [])
	var spec_2x2: Dictionary = _find_prop_spec(specs, Vector2i(2, 2), "prop_2x2")
	var spec_2x1: Dictionary = _find_prop_spec(specs, Vector2i(2, 1), "prop_2x1")
	var spec_1x1_fallback: Dictionary = _find_prop_spec(specs, Vector2i(1, 1), "prop_1x1")
	var pool_1x1: Array = preset.get("prop_pool_1x1", [])
	var landmark_1x1: Dictionary = preset.get("prop_landmark_1x1", {})

	var obs_set: Dictionary = {}
	var sorted_cells: Array[Vector2i] = []
	for raw: Variant in obstacle_cells:
		var c: Vector2i = raw as Vector2i
		if not obs_set.has(c):
			obs_set[c] = true
			sorted_cells.append(c)
	sorted_cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)

	var occupied: Dictionary = {}
	var results: Array[Dictionary] = []

	# Pass 1: 2x2 古树桩
	for c: Vector2i in sorted_cells:
		var footprint: Array[Vector2i] = [
			c,
			c + Vector2i(1, 0),
			c + Vector2i(0, 1),
			c + Vector2i(1, 1),
		]
		if _can_place_footprint(footprint, obs_set, occupied):
			_mark_occupied(footprint, occupied)
			results.append({
				"size": Vector2i(2, 2),
				"origin_cell": c,
				"rule_id": str(spec_2x2.get("id", "prop_2x2")),
				"tex": str(spec_2x2.get("tex", "")),
				"overhang_px": clampf(float(spec_2x2.get("overhang_px", 20.0)), 16.0, 24.0),
				"flip_h": _hash_01(c.x, c.y, seed_salt ^ 0x1111) > 0.5,
				"scale_var": 0.98 + _hash_01(c.x, c.y, seed_salt ^ 0x1122) * 0.06,
				"jitter": Vector2((_hash_01(c.x, c.y, seed_salt ^ 0x1133) - 0.5) * 4.0, 0.0),
			})

	# Pass 2: 2x1 完整倒木（横向，禁止两根倒木正交相邻防止三连重复）
	var log_cells: Dictionary = {}
	var log_candidates: Array[Vector2i] = []
	for c: Vector2i in sorted_cells:
		var footprint: Array[Vector2i] = [c, c + Vector2i(1, 0)]
		if _can_place_footprint(footprint, obs_set, occupied):
			log_candidates.append(c)

	var logs_placed: int = 0
	for c: Vector2i in log_candidates:
		var footprint: Array[Vector2i] = [c, c + Vector2i(1, 0)]
		if not _can_place_footprint(footprint, obs_set, occupied):
			continue
		if _has_adjacent_in_set(footprint, log_cells):
			continue
		var roll: float = _hash_01(c.x, c.y, seed_salt ^ 0x2211)
		if logs_placed > 0 and roll > 0.68:
			continue
		_mark_occupied(footprint, occupied)
		_mark_occupied(footprint, log_cells)
		logs_placed += 1
		results.append({
			"size": Vector2i(2, 1),
			"origin_cell": c,
			"rule_id": str(spec_2x1.get("id", "prop_2x1")),
			"tex": str(spec_2x1.get("tex", "")),
			"overhang_px": clampf(float(spec_2x1.get("overhang_px", 18.0)), 16.0, 24.0),
			"flip_h": _hash_01(c.x, c.y, seed_salt ^ 0x2222) > 0.5,
			"scale_var": 0.96 + _hash_01(c.x, c.y, seed_salt ^ 0x2233) * 0.07,
			"jitter": Vector2((_hash_01(c.x, c.y, seed_salt ^ 0x2244) - 0.5) * 5.0, (_hash_01(c.x, c.y, seed_salt ^ 0x2255) - 0.5) * 3.0),
		})

	# Pass 3: 1x1 稀有地标（路牌整关 <= 2 且间距 >= 5）+ 多样化自然小障碍（相邻不重样）
	var sign_cells: Array[Vector2i] = []
	var assigned_1x1: Dictionary = {}
	for c: Vector2i in sorted_cells:
		var footprint: Array[Vector2i] = [c]
		if not _can_place_footprint(footprint, obs_set, occupied):
			continue
		_mark_occupied(footprint, occupied)

		var chosen: Dictionary = spec_1x1_fallback
		var is_sign: bool = false
		if not landmark_1x1.is_empty() and sign_cells.size() < 2:
			var far_enough: bool = true
			for sc: Vector2i in sign_cells:
				if abs(sc.x - c.x) + abs(sc.y - c.y) < 5:
					far_enough = false
					break
			if far_enough and _hash_01(c.x, c.y, seed_salt ^ 0x3311) < 0.16:
				chosen = landmark_1x1
				is_sign = true
				sign_cells.append(c)

		if not is_sign and not pool_1x1.is_empty():
			var left_id: String = str(assigned_1x1.get(c + Vector2i(-1, 0), ""))
			var up_id: String = str(assigned_1x1.get(c + Vector2i(0, -1), ""))
			var start_idx: int = posmod((c.x * 73856093) ^ (c.y * 19349663) ^ seed_salt, pool_1x1.size())
			var picked: Dictionary = pool_1x1[start_idx] as Dictionary
			for attempt: int in range(pool_1x1.size()):
				var cand: Dictionary = pool_1x1[(start_idx + attempt) % pool_1x1.size()] as Dictionary
				var cid: String = str(cand.get("id", ""))
				if cid != left_id and cid != up_id:
					picked = cand
					break
			chosen = picked

		var rule_id: String = str(chosen.get("id", "prop_1x1"))
		assigned_1x1[c] = rule_id
		results.append({
			"size": Vector2i(1, 1),
			"origin_cell": c,
			"rule_id": rule_id,
			"tex": str(chosen.get("tex", "")),
			"overhang_px": clampf(float(chosen.get("overhang_px", 16.0)), 16.0, 24.0),
			"flip_h": _hash_01(c.x, c.y, seed_salt ^ 0x3322) > 0.5,
			"scale_var": 0.94 + _hash_01(c.x, c.y, seed_salt ^ 0x3333) * 0.10,
			"jitter": Vector2((_hash_01(c.x, c.y, seed_salt ^ 0x3344) - 0.5) * 6.0, (_hash_01(c.x, c.y, seed_salt ^ 0x3355) - 0.5) * 4.0),
		})

	return results


func _build_path_blend(
	world: Node2D,
	ground: TileMapLayer,
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	board_origin: Vector2i,
	board_size: Vector2i,
	preset: Dictionary,
	seed_salt: int
) -> TileMapLayer:
	path_blend_cells.clear()
	var walkable_b: Dictionary = {}
	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		if obstacle_set.has(c):
			continue
		var n: float = _fbm_value_2d(float(c.x) * 0.34, float(c.y) * 0.34, seed_salt ^ 0x1B873593)
		if n > 0.54:
			walkable_b[c] = true

	# 只在 4 个共享角格全为可走非障碍地板的实心内部顶点上生成 Dual-Grid 过渡
	for dy: int in range(board_origin.y, board_origin.y + board_size.y + 1):
		for dx: int in range(board_origin.x, board_origin.x + board_size.x + 1):
			var d: Vector2i = Vector2i(dx, dy)
			var c_tl: Vector2i = d + Vector2i(-1, -1)
			var c_tr: Vector2i = d + Vector2i(0, -1)
			var c_bl: Vector2i = d + Vector2i(-1, 0)
			var c_br: Vector2i = d
			if not (_is_walkable_floor(c_tl, floor_set, obstacle_set)
				and _is_walkable_floor(c_tr, floor_set, obstacle_set)
				and _is_walkable_floor(c_bl, floor_set, obstacle_set)
				and _is_walkable_floor(c_br, floor_set, obstacle_set)):
				continue
			var mask: int = 0
			if walkable_b.has(c_tl):
				mask |= 1
			if walkable_b.has(c_tr):
				mask |= 2
			if walkable_b.has(c_bl):
				mask |= 4
			if walkable_b.has(c_br):
				mask |= 8
			if mask == 0:
				continue
			var entry: Array = DUAL_GRID_LUT[mask]
			path_blend_cells[d] = {
				"mask": mask,
				"col": int(entry[0]),
				"alt": int(entry[1]),
			}

	var tex_path: String = str(preset.get("path_blend_tex", ""))
	if tex_path.is_empty() or not ResourceLoader.exists(tex_path):
		return null
	var blend_tex: Texture2D = load(tex_path) as Texture2D
	if blend_tex == null:
		return null

	var ts: TileSet = TileSet.new()
	ts.tile_size = Vector2i(GridMetrics.CELL_PX, GridMetrics.CELL_PX)
	var src: TileSetAtlasSource = TileSetAtlasSource.new()
	src.texture = blend_tex
	src.texture_region_size = Vector2i(GridMetrics.CELL_PX, GridMetrics.CELL_PX)
	for col: int in range(5):
		src.create_tile(Vector2i(col, 0))
	ts.add_source(src, 0)

	var layer: TileMapLayer = TileMapLayer.new()
	layer.name = "GroundPathBlend"
	layer.tile_set = ts
	layer.position = Vector2(-GridMetrics.CELL_PX * 0.5, -GridMetrics.CELL_PX * 0.5)
	world.add_child(layer)
	world.move_child(layer, ground.get_index() + 1)

	for d_key: Variant in path_blend_cells.keys():
		var d: Vector2i = d_key as Vector2i
		var info: Dictionary = path_blend_cells[d]
		layer.set_cell(d, 0, Vector2i(int(info["col"]), 0), int(info["alt"]))

	return layer


func _build_ground_decals(
	world: Node2D,
	ground: TileMapLayer,
	blend_layer: TileMapLayer,
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	blocked_cells: Dictionary,
	spawn_cell: Vector2i,
	goal_cell: Vector2i,
	trail_dir: Vector2i,
	preset: Dictionary,
	seed_salt: int
) -> Node2D:
	decal_placements.clear()

	var decals_root: Node2D = Node2D.new()
	decals_root.name = "GroundDecals"
	world.add_child(decals_root)
	var anchor_idx: int = blend_layer.get_index() if blend_layer != null else ground.get_index()
	world.move_child(decals_root, anchor_idx + 1)

	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))

	# 0 额度程序化语义地标 1：终点蓝花青蓝底光
	if floor_set.has(goal_cell) and not obstacle_set.has(goal_cell):
		var glow_sp: Sprite2D = Sprite2D.new()
		glow_sp.name = "GoalGlow"
		glow_sp.texture = _get_or_create_goal_glow_tex()
		glow_sp.position = GridMetrics.cell_center(goal_cell)
		decals_root.add_child(glow_sp)

	# 0 额度程序化语义地标 2：出生点旁淡淡履带压痕（向可走通路方向延伸）
	if floor_set.has(spawn_cell) and not obstacle_set.has(spawn_cell):
		var track_dir: Vector2i = _pick_track_dir(spawn_cell, trail_dir, floor_set, obstacle_set)
		var track_sp: Sprite2D = Sprite2D.new()
		track_sp.name = "SpawnTracks"
		track_sp.texture = _get_or_create_tracks_tex()
		track_sp.modulate = Color(shadow_color.r, shadow_color.g, shadow_color.b, 1.0)
		var dir_vec: Vector2 = Vector2(track_dir) if track_dir != Vector2i.ZERO else Vector2.RIGHT
		track_sp.position = GridMetrics.cell_center(spawn_cell) + dir_vec * (GridMetrics.CELL_PX * 0.28)
		track_sp.rotation = dir_vec.angle()
		decals_root.add_child(track_sp)

	# 语义感知贴花分布：大幅降密并禁止立体贴花 360° 倒转，仅做墙根/边缘轻量点缀
	var sorted_floors: Array[Vector2i] = []
	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		if not obstacle_set.has(c):
			sorted_floors.append(c)
	sorted_floors.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)

	var placed_decal_cells: Dictionary = {}
	for c: Vector2i in sorted_floors:
		if blocked_cells.has(c):
			continue
		if _has_adjacent_in_set([c], placed_decal_cells):
			continue
		var weight: float = 0.015
		for d: Vector2i in CARDINAL_DIRS:
			var n: Vector2i = c + d
			if obstacle_set.has(n) or not floor_set.has(n):
				weight += 0.13
		for d: Vector2i in DIAGONAL_DIRS:
			var n: Vector2i = c + d
			if obstacle_set.has(n) or not floor_set.has(n):
				weight += 0.03
		weight = clampf(weight, 0.0, 0.28)

		var roll: float = _hash_01(c.x, c.y, seed_salt ^ 0x2C1B3C6D)
		if roll >= weight:
			continue
		placed_decal_cells[c] = true

		var ox: float = (_hash_01(c.x, c.y, seed_salt ^ 0x55AA1234) * 2.0 - 1.0) * 7.0
		var oy: float = (_hash_01(c.x, c.y, seed_salt ^ 0x7F4A7C15) * 2.0 - 1.0) * 7.0
		var variant: int = posmod((c.x * 73856093) ^ (c.y * 19349663) ^ seed_salt, 8)
		var is_upright: bool = UPRIGHT_DECAL_VARIANTS.has(variant)
		var max_tilt: float = 0.08 if is_upright else 0.35
		var rot: float = (_hash_01(c.x, c.y, seed_salt ^ 0x9E3779B9) * 2.0 - 1.0) * max_tilt
		var flip_h: bool = _hash_01(c.x, c.y, seed_salt ^ 0xA5A55A5A) > 0.5
		var scale_f: float = 0.65 + _hash_01(c.x, c.y, seed_salt ^ 0x3C6EF372) * 0.17
		decal_placements.append({
			"cell": c,
			"offset": Vector2(ox, oy),
			"rotation": rot,
			"flip_h": flip_h,
			"scale": scale_f,
			"variant": variant,
		})

	var decal_path: String = str(preset.get("decal_atlas_tex", ""))
	if not decal_path.is_empty() and ResourceLoader.exists(decal_path):
		var atlas_tex: Texture2D = load(decal_path) as Texture2D
		if atlas_tex != null:
			var cols: int = maxi(1, atlas_tex.get_width() / GridMetrics.CELL_PX)
			var rows: int = maxi(1, atlas_tex.get_height() / GridMetrics.CELL_PX)
			var cell_w: float = float(atlas_tex.get_width()) / float(cols)
			var cell_h: float = float(atlas_tex.get_height()) / float(rows)
			var total_variants: int = maxi(1, cols * rows)
			for item: Dictionary in decal_placements:
				var c: Vector2i = item["cell"]
				var v_idx: int = int(item["variant"]) % total_variants
				var gx: int = v_idx % cols
				@warning_ignore("integer_division")
				var gy: int = v_idx / cols
				var s_val: float = float(item.get("scale", 0.75))
				var sp: Sprite2D = Sprite2D.new()
				sp.texture = atlas_tex
				sp.region_enabled = true
				sp.region_rect = Rect2(float(gx) * cell_w, float(gy) * cell_h, cell_w, cell_h)
				sp.position = GridMetrics.cell_center(c) + (item["offset"] as Vector2)
				sp.rotation = float(item["rotation"])
				sp.flip_h = bool(item.get("flip_h", false))
				sp.scale = Vector2(s_val, s_val)
				sp.modulate = Color(1.0, 1.0, 1.0, 0.80)
				decals_root.add_child(sp)

	return decals_root


func _build_wall_ao_layer(
	world: Node2D,
	decals_root: Node2D,
	obstacles: TileMapLayer,
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	preset: Dictionary,
	skip_obstacle_ao: bool = false
) -> void:
	var ao_layer: Node2D = Node2D.new()
	ao_layer.name = "WallAoLayer"
	world.add_child(ao_layer)
	var target_idx: int = mini(decals_root.get_index() + 1, obstacles.get_index())
	world.move_child(ao_layer, target_idx)

	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))
	var strip_tex: ImageTexture = _get_or_create_ao_strip_tex()
	var half_cell: float = float(GridMetrics.CELL_PX) * 0.5
	var strip_half_h: float = float(strip_tex.get_height()) * 0.5

	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		if obstacle_set.has(c):
			continue
		var center: Vector2 = GridMetrics.cell_center(c)
		for dir: Vector2i in CARDINAL_DIRS:
			var n: Vector2i = c + dir
			var against_wall: bool = (not skip_obstacle_ao) and obstacle_set.has(n)
			var against_dropoff: bool = (not obstacle_set.has(n)) and (not floor_set.has(n))
			if not against_wall and not against_dropoff:
				continue

			var scale_y: float = 0.54
			var alpha_mul: float = 0.42
			if against_wall:
				if dir == Vector2i.UP:
					scale_y = 1.0
					alpha_mul = 0.92
				elif dir == Vector2i.DOWN:
					scale_y = 0.70
					alpha_mul = 0.62
				else:
					scale_y = 0.80
					alpha_mul = 0.70
			elif against_dropoff:
				# 下沉空地透视：北侧坡壁落影加深，南侧前景收口柔化
				if dir == Vector2i.UP:
					scale_y = 0.88
					alpha_mul = 0.64
				elif dir == Vector2i.DOWN:
					scale_y = 0.38
					alpha_mul = 0.24
				else:
					scale_y = 0.54
					alpha_mul = 0.42

			var sp: Sprite2D = Sprite2D.new()
			sp.texture = strip_tex
			sp.scale = Vector2(1.0, scale_y)
			sp.modulate = Color(shadow_color.r, shadow_color.g, shadow_color.b, alpha_mul)
			var inset: float = half_cell - strip_half_h * scale_y
			if dir == Vector2i.UP:
				sp.position = center + Vector2(0.0, -inset)
				sp.rotation = 0.0
			elif dir == Vector2i.DOWN:
				sp.position = center + Vector2(0.0, inset)
				sp.rotation = PI
			elif dir == Vector2i.LEFT:
				sp.position = center + Vector2(-inset, 0.0)
				sp.rotation = -PI * 0.5
			else:
				sp.position = center + Vector2(inset, 0.0)
				sp.rotation = PI * 0.5
			ao_layer.add_child(sp)


func _build_obstacle_props(world: Node2D, obstacles: TileMapLayer, slots: Array[Dictionary], preset: Dictionary) -> bool:
	var props_root: Node2D = Node2D.new()
	props_root.name = "ObstacleProps"
	props_root.y_sort_enabled = true
	world.add_child(props_root)
	world.move_child(props_root, obstacles.get_index() + 1)

	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))
	var shadow_tint: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 0.68)
	var shadow_tex: ImageTexture = _get_or_create_oval_shadow_tex()
	var want_props_only: bool = bool(preset.get("hide_obstacle_tiles_when_props_ready", false))
	var all_loaded: bool = not slots.is_empty()

	for slot: Dictionary in slots:
		var tex_path: String = str(slot.get("tex", ""))
		if tex_path.is_empty() or not ResourceLoader.exists(tex_path):
			all_loaded = false
			continue
		var tex: Texture2D = load(tex_path) as Texture2D
		if tex == null:
			all_loaded = false
			continue
		var origin: Vector2i = slot["origin_cell"]
		var sz: Vector2i = slot["size"]
		var overhang: float = clampf(float(slot.get("overhang_px", 18.0)), 16.0, 24.0)
		var foot_px: Vector2 = Vector2(sz) * float(GridMetrics.CELL_PX)
		var base_center: Vector2 = GridMetrics.cell_to_pos(origin) + foot_px * 0.5
		var jitter: Vector2 = slot.get("jitter", Vector2.ZERO)
		var scale_var: float = float(slot.get("scale_var", 1.0))

		var sp: Sprite2D = Sprite2D.new()
		sp.texture = tex
		sp.position = base_center + Vector2(0.0, foot_px.y * 0.5) + jitter
		sp.offset = Vector2(0.0, -foot_px.y * 0.5 - overhang * 0.30)
		sp.flip_h = bool(slot.get("flip_h", false))
		sp.scale = Vector2(scale_var, scale_var)
		props_root.add_child(sp)

		var sh: Sprite2D = Sprite2D.new()
		sh.name = "PropShadow"
		sh.texture = shadow_tex
		sh.modulate = shadow_tint
		sh.show_behind_parent = true
		sh.position = Vector2(0.0, -foot_px.y * 0.14)
		sh.scale = Vector2(float(sz.x) * 1.48, float(sz.y) * 1.25)
		sp.add_child(sh)

	return want_props_only and all_loaded


func _has_grass_splat(preset: Dictionary) -> bool:
	var grass_path: String = str(preset.get("grass_seamless_tex", ""))
	return not grass_path.is_empty() and ResourceLoader.exists(grass_path)


func _apply_watercolor_shader(
	ground: TileMapLayer,
	obstacles: TileMapLayer,
	blend_layer: TileMapLayer,
	preset: Dictionary,
	use_splat: bool,
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	board_origin: Vector2i,
	board_size: Vector2i,
	spawn_cell: Vector2i,
	goal_cell: Vector2i,
	seed_salt: int
) -> void:
	var shader: Shader = _load_shader(SHADER_BOARD_WATERCOLOR)
	if shader == null:
		return

	var base_mat: ShaderMaterial = ShaderMaterial.new()
	base_mat.shader = shader
	base_mat.set_shader_parameter("wash_tint_warm", preset.get("wash_warm", Color(1.04, 1.01, 0.94, 1.0)))
	base_mat.set_shader_parameter("wash_tint_cool", preset.get("wash_cool", Color(0.94, 0.98, 1.02, 1.0)))
	base_mat.set_shader_parameter("wash_strength", float(preset.get("wash_strength", 0.065)))
	base_mat.set_shader_parameter("wash_scale", float(preset.get("wash_scale", 0.0022)))
	base_mat.set_shader_parameter("paper_strength", float(preset.get("paper_strength", 0.045)))
	base_mat.set_shader_parameter("paper_scale", float(preset.get("paper_scale", 0.085)))
	base_mat.set_shader_parameter("grass_blend_enabled", 0.0)

	obstacles.material = base_mat
	if blend_layer != null:
		blend_layer.material = base_mat

	if not use_splat:
		ground.material = base_mat
		grass_splat_active = false
		return

	var grass_tex: Texture2D = load(str(preset.get("grass_seamless_tex", ""))) as Texture2D
	if grass_tex == null:
		ground.material = base_mat
		grass_splat_active = false
		return

	var splat_tex: ImageTexture = _build_grass_splat_texture(
		floor_set,
		obstacle_set,
		board_origin,
		board_size,
		spawn_cell,
		goal_cell,
		seed_salt
	)
	var ground_mat: ShaderMaterial = base_mat.duplicate() as ShaderMaterial
	var splat_origin_local: Vector2 = Vector2(board_origin - Vector2i.ONE) * float(GridMetrics.CELL_PX)
	var splat_size_local: Vector2 = Vector2(board_size + Vector2i(2, 2)) * float(GridMetrics.CELL_PX)
	ground_mat.set_shader_parameter("grass_blend_enabled", 1.0)
	ground_mat.set_shader_parameter("grass_tex", grass_tex)
	ground_mat.set_shader_parameter("splat_tex", splat_tex)
	ground_mat.set_shader_parameter("splat_origin_world", ground.to_global(splat_origin_local))
	ground_mat.set_shader_parameter("splat_size_world", splat_size_local * ground.global_scale.abs())
	ground_mat.set_shader_parameter("grass_tex_scale", 0.0036)
	ground_mat.set_shader_parameter("grass_edge_softness", 0.075)
	ground.material = ground_mat
	grass_splat_active = true


func _build_grass_splat_texture(
	floor_set: Dictionary,
	obstacle_set: Dictionary,
	board_origin: Vector2i,
	board_size: Vector2i,
	spawn_cell: Vector2i,
	goal_cell: Vector2i,
	seed_salt: int
) -> ImageTexture:
	var w: int = maxi(3, board_size.x + 2)
	var h: int = maxi(3, board_size.y + 2)
	var ox: int = board_origin.x - 1
	var oy: int = board_origin.y - 1

	var weights: PackedFloat32Array = PackedFloat32Array()
	weights.resize(w * h)
	for gy: int in range(h):
		for gx: int in range(w):
			var c: Vector2i = Vector2i(ox + gx, oy + gy)
			var val: float = 0.42 + (_fbm_value_2d(float(c.x) * 0.25, float(c.y) * 0.25, seed_salt ^ 0x1B873593) - 0.5) * 0.46
			if obstacle_set.has(c):
				val = 0.94
			elif floor_set.has(c):
				var near_obs: bool = false
				var near_edge: bool = false
				for d: Vector2i in CARDINAL_DIRS:
					var n: Vector2i = c + d
					if obstacle_set.has(n):
						near_obs = true
					if not floor_set.has(n):
						near_edge = true
				if near_obs:
					val += 0.28
				if near_edge:
					val += 0.28
				if not near_obs and not near_edge:
					val -= 0.24
				if c == spawn_cell or c == goal_cell:
					val -= 0.50
				else:
					for d: Vector2i in CARDINAL_DIRS:
						if c + d == spawn_cell or c + d == goal_cell:
							val -= 0.22
							break
			else:
				val = 0.58
			weights[gy * w + gx] = clampf(val, 0.0, 1.0)

	# 1 次轻量 3x3 高斯平滑，保证跨格水彩草坡过渡流畅自然
	var img: Image = Image.create(w, h, false, Image.FORMAT_R8)
	for gy: int in range(h):
		for gx: int in range(w):
			var acc: float = 0.0
			var w_sum: float = 0.0
			for ky: int in range(-1, 2):
				var sy: int = clampi(gy + ky, 0, h - 1)
				var wy: float = 2.0 if ky == 0 else 1.0
				for kx: int in range(-1, 2):
					var sx: int = clampi(gx + kx, 0, w - 1)
					var wx: float = 2.0 if kx == 0 else 1.0
					var kw: float = wx * wy
					acc += weights[sy * w + sx] * kw
					w_sum += kw
			var v: float = clampf(acc / maxf(w_sum, 1.0), 0.0, 1.0)
			img.set_pixel(gx, gy, Color(v, v, v, 1.0))

	return ImageTexture.create_from_image(img)


func _apply_contact_shadows(config: Dictionary, preset: Dictionary) -> void:
	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))
	var shadow_tex: ImageTexture = _get_or_create_oval_shadow_tex()
	var shadow_tint: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 1.0)

	var head_sp: Sprite2D = config.get("head_sprite") as Sprite2D
	if head_sp != null:
		_ensure_contact_shadow(head_sp, shadow_tex, shadow_tint, Vector2(0.0, 16.0), Vector2(0.98, 0.72))

	var tail_sp: Sprite2D = config.get("tail_sprite") as Sprite2D
	if tail_sp != null:
		_ensure_contact_shadow(tail_sp, shadow_tex, shadow_tint, Vector2(0.0, 22.0), Vector2(1.34, 0.96))

	var goal_node: Node2D = config.get("goal_node") as Node2D
	if goal_node != null:
		_ensure_contact_shadow(goal_node, shadow_tex, shadow_tint, Vector2(0.0, 24.0), Vector2(1.18, 0.86), true)

	for raw_food: Variant in config.get("foods", []):
		var food_node: Node2D = raw_food as Node2D
		if food_node != null and is_instance_valid(food_node):
			_ensure_contact_shadow(food_node, shadow_tex, shadow_tint, Vector2(0.0, 15.0), Vector2(0.78, 0.58), true)

	for raw_mech: Variant in config.get("mechanisms", []):
		var mech_node: Node2D = raw_mech as Node2D
		if mech_node != null and is_instance_valid(mech_node):
			_ensure_contact_shadow(mech_node, shadow_tex, shadow_tint, Vector2(0.0, 16.0), Vector2(1.02, 0.78), true)


func _ensure_contact_shadow(
	host: Node2D,
	tex: ImageTexture,
	tint: Color,
	local_pos: Vector2,
	shadow_scale: Vector2,
	move_to_front: bool = false
) -> void:
	var existing: Sprite2D = host.get_node_or_null("ContactShadow") as Sprite2D
	var sp: Sprite2D = existing
	if sp == null:
		sp = Sprite2D.new()
		sp.name = "ContactShadow"
		sp.show_behind_parent = true
		host.add_child(sp)
		if move_to_front:
			host.move_child(sp, 0)
	sp.texture = tex
	sp.modulate = tint
	sp.position = local_pos
	sp.scale = shadow_scale


func _build_dappled_light(
	world: Node2D,
	board_origin: Vector2i,
	board_size: Vector2i,
	preset: Dictionary,
	reduced_motion: bool
) -> void:
	var shader: Shader = _load_shader(SHADER_DAPPLED_LIGHT)
	if shader == null:
		return
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("sun_color", preset.get("sun_color", Color(1.0, 0.96, 0.84, 1.0)))
	mat.set_shader_parameter("shadow_color", preset.get("shadow_color", Color("#2A3328")))
	mat.set_shader_parameter("light_strength", float(preset.get("light_strength", 0.14)))
	mat.set_shader_parameter("shadow_strength", float(preset.get("shadow_strength", 0.12)))
	mat.set_shader_parameter("drift_speed", float(preset.get("drift_speed", 0.18)))
	mat.set_shader_parameter("pattern_mode", int(preset.get("pattern_mode", 0)))
	mat.set_shader_parameter("reduced_motion", 1.0 if reduced_motion else 0.0)
	_dappled_mat = mat

	var board_px: Vector2 = Vector2(board_size) * float(GridMetrics.CELL_PX)
	var origin_px: Vector2 = Vector2(board_origin) * float(GridMetrics.CELL_PX)
	var margin: float = float(GridMetrics.CELL_PX) * 3.0

	var overlay: Sprite2D = Sprite2D.new()
	overlay.name = "DappledLightOverlay"
	overlay.texture = _get_or_create_white_1x1_tex()
	overlay.position = origin_px + board_px * 0.5
	overlay.scale = board_px + Vector2(margin * 2.0, margin * 2.0)
	overlay.z_index = 3
	overlay.material = mat
	world.add_child(overlay)


func _build_act_grade_layer(level_root: Node, preset: Dictionary) -> void:
	var shader: Shader = _load_shader(SHADER_ACT_COLOR_GRADE)
	if shader == null:
		return
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("grade_tint", preset.get("grade_tint", Color(0.99, 1.01, 0.96, 1.0)))
	mat.set_shader_parameter("grade_strength", float(preset.get("grade_strength", 0.07)))
	mat.set_shader_parameter("vignette_color", preset.get("shadow_color", Color("#2A3328")))
	mat.set_shader_parameter("vignette_strength", float(preset.get("vignette_strength", 0.18)))
	mat.set_shader_parameter("vignette_softness", float(preset.get("vignette_softness", 0.55)))

	var layer: CanvasLayer = CanvasLayer.new()
	layer.name = "ActGradeLayer"
	layer.layer = 5

	var rect: ColorRect = ColorRect.new()
	rect.name = "GradeRect"
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.color = Color.WHITE
	rect.material = mat
	layer.add_child(rect)
	level_root.add_child(layer)


func _apply_boil_materials(config: Dictionary, reduced_motion: bool) -> void:
	var red_val: float = 1.0 if reduced_motion else 0.0
	var goal_sway_mat: ShaderMaterial = config.get("goal_sway_mat") as ShaderMaterial
	if goal_sway_mat != null:
		goal_sway_mat.set_shader_parameter("boil_fps", 5.0)
		goal_sway_mat.set_shader_parameter("boil_amp_px", 0.85)
		goal_sway_mat.set_shader_parameter("reduced_motion", red_val)
		_motion_mats.append(goal_sway_mat)

	var mech_next_mat: ShaderMaterial = config.get("mech_next_mat") as ShaderMaterial
	if mech_next_mat != null:
		mech_next_mat.set_shader_parameter("boil_fps", 5.0)
		mech_next_mat.set_shader_parameter("boil_amp_px", 0.85)
		mech_next_mat.set_shader_parameter("reduced_motion", red_val)
		_motion_mats.append(mech_next_mat)

	var boil_shader: Shader = _load_shader(SHADER_LINE_BOIL)
	if boil_shader == null:
		return
	for raw_food: Variant in config.get("foods", []):
		var food_node: Node2D = raw_food as Node2D
		if food_node == null or not is_instance_valid(food_node):
			continue
		var sp: Sprite2D = food_node.get_node_or_null("Sprite2D") as Sprite2D
		if sp == null:
			continue
		var mat: ShaderMaterial = ShaderMaterial.new()
		mat.shader = boil_shader
		mat.set_shader_parameter("boil_fps", 5.0)
		mat.set_shader_parameter("boil_amp_px", 1.1)
		mat.set_shader_parameter("reduced_motion", red_val)
		sp.material = mat
		_motion_mats.append(mat)


func _load_shader(path: String) -> Shader:
	if _shader_cache.has(path):
		var cached: Shader = _shader_cache[path] as Shader
		if is_instance_valid(cached):
			return cached
	if not ResourceLoader.exists(path):
		return null
	var sh: Shader = load(path) as Shader
	if sh != null:
		_shader_cache[path] = sh
	return sh


func _get_or_create_white_1x1_tex() -> ImageTexture:
	if _tex_cache.has("white_1x1"):
		return _tex_cache["white_1x1"] as ImageTexture
	var img: Image = Image.create(1, 1, false, Image.FORMAT_RGBA8)
	img.set_pixel(0, 0, Color.WHITE)
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	_tex_cache["white_1x1"] = tex
	return tex


func _get_or_create_oval_shadow_tex() -> ImageTexture:
	if _tex_cache.has("oval_shadow"):
		return _tex_cache["oval_shadow"] as ImageTexture
	var w: int = 64
	var h: int = 32
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	var cx: float = float(w) * 0.5
	var cy: float = float(h) * 0.5
	for y: int in range(h):
		for x: int in range(w):
			var dx: float = (float(x) + 0.5 - cx) / (cx * 0.92)
			var dy: float = (float(y) + 0.5 - cy) / (cy * 0.88)
			var r: float = sqrt(dx * dx + dy * dy)
			var falloff: float = clampf(1.0 - r, 0.0, 1.0)
			falloff = falloff * falloff * (3.0 - 2.0 * falloff)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, 0.34 * falloff))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	_tex_cache["oval_shadow"] = tex
	return tex


func _get_or_create_ao_strip_tex() -> ImageTexture:
	if _tex_cache.has("ao_strip"):
		return _tex_cache["ao_strip"] as ImageTexture
	var w: int = GridMetrics.CELL_PX
	var h: int = 24
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y: int in range(h):
		var t: float = 1.0 - float(y) / float(h - 1)
		var alpha: float = 0.34 * t * t
		for x: int in range(w):
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	_tex_cache["ao_strip"] = tex
	return tex


func _get_or_create_goal_glow_tex() -> ImageTexture:
	if _tex_cache.has("goal_glow"):
		return _tex_cache["goal_glow"] as ImageTexture
	var size: int = 112
	var img: Image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	var half: float = float(size) * 0.5
	for y: int in range(size):
		for x: int in range(size):
			var dx: float = (float(x) + 0.5 - half) / (half * 0.95)
			var dy: float = (float(y) + 0.5 - half) / (half * 0.95)
			var r: float = sqrt(dx * dx + dy * dy)
			var falloff: float = clampf(1.0 - r, 0.0, 1.0)
			falloff = falloff * falloff
			img.set_pixel(x, y, Color(BIOME_CYAN.r, BIOME_CYAN.g, BIOME_CYAN.b, 0.22 * falloff))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	_tex_cache["goal_glow"] = tex
	return tex


func _get_or_create_tracks_tex() -> ImageTexture:
	if _tex_cache.has("rover_tracks"):
		return _tex_cache["rover_tracks"] as ImageTexture
	var w: int = 84
	var h: int = 56
	var img: Image = Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(1.0, 1.0, 1.0, 0.0))
	# 两条平行履带印 + 间断齿纹
	var band_ys: Array[int] = [12, 38]
	for by: int in band_ys:
		for x: int in range(6, w - 6):
			var fade_x: float = sin(PI * float(x - 6) / float(w - 12))
			var rib: float = 1.0 if ((x / 5) % 2 == 0) else 0.42
			for dy: int in range(6):
				var edge_y: float = 1.0 - absf(float(dy) - 2.5) / 3.2
				var a: float = clampf(0.24 * fade_x * rib * edge_y, 0.0, 0.26)
				img.set_pixel(x, by + dy, Color(1.0, 1.0, 1.0, a))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	_tex_cache["rover_tracks"] = tex
	return tex


static func _pick_track_dir(
	spawn_cell: Vector2i,
	trail_dir: Vector2i,
	floor_set: Dictionary,
	obstacle_set: Dictionary
) -> Vector2i:
	if trail_dir != Vector2i.ZERO:
		return trail_dir
	for d: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
		var n: Vector2i = spawn_cell + d
		if _is_walkable_floor(n, floor_set, obstacle_set):
			return d
	return Vector2i.RIGHT


static func _build_cell_set(cells: Array) -> Dictionary:
	var result: Dictionary = {}
	for raw: Variant in cells:
		result[raw as Vector2i] = true
	return result


static func _is_walkable_floor(c: Vector2i, floor_set: Dictionary, obstacle_set: Dictionary) -> bool:
	return floor_set.has(c) and not obstacle_set.has(c)


static func _find_prop_spec(specs: Array, target_size: Vector2i, fallback_id: String) -> Dictionary:
	for raw: Variant in specs:
		var spec: Dictionary = raw as Dictionary
		if spec.get("size", Vector2i.ZERO) == target_size:
			return spec
	return {"id": fallback_id, "size": target_size, "tex": "", "overhang_px": 18.0}


static func _can_place_footprint(footprint: Array[Vector2i], obs_set: Dictionary, occupied: Dictionary) -> bool:
	for c: Vector2i in footprint:
		if not obs_set.has(c) or occupied.has(c):
			return false
	return true


static func _mark_occupied(footprint: Array[Vector2i], occupied: Dictionary) -> void:
	for c: Vector2i in footprint:
		occupied[c] = true


static func _has_adjacent_in_set(footprint: Array[Vector2i], target_set: Dictionary) -> bool:
	for c: Vector2i in footprint:
		if target_set.has(c):
			return true
		for d: Vector2i in CARDINAL_DIRS:
			if target_set.has(c + d):
				return true
	return false


static func _hash_01(ix: int, iy: int, salt: int) -> float:
	var h: int = (ix * 374761393) ^ (iy * 668265263) ^ (salt * 1442695041)
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	var masked: int = h & 0x7fffffff
	return float(masked) / 2147483647.0


static func _value_noise_2d(x: float, y: float, salt: int) -> float:
	var ix: int = int(floor(x))
	var iy: int = int(floor(y))
	var fx: float = x - float(ix)
	var fy: float = y - float(iy)
	var ux: float = fx * fx * (3.0 - 2.0 * fx)
	var uy: float = fy * fy * (3.0 - 2.0 * fy)
	var a: float = _hash_01(ix, iy, salt)
	var b: float = _hash_01(ix + 1, iy, salt)
	var c: float = _hash_01(ix, iy + 1, salt)
	var d: float = _hash_01(ix + 1, iy + 1, salt)
	return lerpf(lerpf(a, b, ux), lerpf(c, d, ux), uy)


static func _fbm_value_2d(x: float, y: float, salt: int) -> float:
	var v: float = 0.0
	v += 0.68 * _value_noise_2d(x, y, salt)
	v += 0.32 * _value_noise_2d(x * 2.05 + 11.3, y * 2.05 + 7.1, salt ^ 0x4F1BBCDC)
	return v
