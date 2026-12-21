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
const SHADER_RIM_VOID_FADE := "res://Resources/Shaders/RimVoidFade.gdshader"
const SHADER_GOD_RAYS := "res://Resources/Shaders/GodRays.gdshader"
const SHADER_MORNING_MIST := "res://Resources/Shaders/MorningMist.gdshader"

const BIOME_CYAN := Color("#45D8E8")

## 特殊装饰种子预设表：命中后按预设规则覆盖障碍摆件策略（跨平台稳定，不改一格玩法）
const SPECIAL_SEED_PRESETS: Dictionary = {
	"CLEAR_VIEW": {"low_props_only": true},
	"LOW_PROPS": {"low_props_only": true},
}


## 跨平台固定 32-bit FNV-1a 哈希（避免依赖引擎版本/平台相关的 String.hash()）
static func fnv1a_32(text: String) -> int:
	var norm: String = text.strip_edges().to_upper()
	var h: int = 2166136261
	for b: int in norm.to_utf8_buffer():
		h = ((h ^ b) * 16777619) & 0xFFFFFFFF
	var out: int = h & 0x7FFFFFFF
	return out if out != 0 else 1


## 装饰种子码路由器：空串回退默认值；命中特殊表走特殊规则；纯数字直解；其余走 FNV-1a
static func resolve_decor_seed(seed_code: String, fallback_seed: int) -> Dictionary:
	var code: String = seed_code.strip_edges().to_upper()
	if code.is_empty():
		return {"seed": fallback_seed, "code": "", "special_id": "", "rules": {}}
	if SPECIAL_SEED_PRESETS.has(code):
		return {
			"seed": fnv1a_32("SPECIAL:" + code),
			"code": code,
			"special_id": code,
			"rules": SPECIAL_SEED_PRESETS[code],
		}
	if code.is_valid_int():
		return {"seed": maxi(absi(int(code)), 1), "code": code, "special_id": "", "rules": {}}
	return {"seed": fnv1a_32("DECOR:" + code), "code": code, "special_id": "", "rules": {}}


## 机关花核多角度变体确定性选型：0=立姿 1=左斜 2=右斜 3=立苞→平展盛放 core.png（同种子跨设备 100% 一致）
static func pick_mech_variant(cell: Vector2i, seed_salt: int) -> int:
	return clampi(int(floor(_hash_01(cell.x, cell.y, seed_salt ^ 0x4D454348) * 4.0)), 0, 3)


## 机关花核确定性左右镜像（配合 3 种姿态倍增视觉多样性，同种子跨设备 100% 一致）
static func pick_mech_flip_h(cell: Vector2i, seed_salt: int) -> bool:
	return _hash_01(cell.x, cell.y, seed_salt ^ 0x464C4950) > 0.5

## 4 级稀有度令牌桶默认配置（单道具可在 ACT_PRESETS 中覆写 cooldown / min_dist / weight / soft_ratio / count_decay）
const RARITY_TIERS: Dictionary = {
	1: {"name": "common",   "cooldown": 2.0,  "min_dist": 2.0, "weight": 1.00, "soft_ratio": 0.65, "count_decay": 0.85},
	2: {"name": "uncommon", "cooldown": 4.0,  "min_dist": 3.0, "weight": 0.78, "soft_ratio": 0.70, "count_decay": 0.75},
	3: {"name": "featured", "cooldown": 6.0,  "min_dist": 4.0, "weight": 0.56, "soft_ratio": 0.75, "count_decay": 0.65},
	4: {"name": "landmark", "cooldown": 10.0, "min_dist": 6.0, "weight": 0.34, "soft_ratio": 0.80, "count_decay": 0.50},
}

## 1-4 幕视觉预设（对齐 docs/art/风格圣经与锚点索引.md §2/§4 与执行方案 §2.3）
const ACT_PRESETS: Dictionary = {
	1: {
		"name": "静默密林",
		"void_color": Color("#000000"),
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
		"morning_atmosphere": true,
		"decal_atlas_tex": "res://Art/Decals/DECALS_Act1.png",
		"prop_specs": [
			{"id": "act1_megarocks_2x2", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act1_MegaRocks_2x2.png", "overhang_px": 20.0, "tier": 3},
			{"id": "act1_log_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act1_Log_2x1.png", "overhang_px": 18.0, "tier": 2},
			{"id": "act1_stump_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_Stump_1x1.png", "overhang_px": 16.0, "tier": 2},
		],
		"prop_pool_l": [
			{"id": "act1_corner_a_l", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act1_CornerA_L.png", "overhang_px": 20.0, "tier": 2},
			{"id": "act1_corner_b_l", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act1_CornerB_L.png", "overhang_px": 22.0, "tier": 2},
		],
		"prop_pool_3x1": [
			{"id": "act1_longlog_3x1", "size": Vector2i(3, 1), "tex": "res://Art/Props/PROP_Act1_LongLog_3x1.png", "overhang_px": 18.0, "tier": 3},
		],
		"prop_pool_2x1": [
			{"id": "act1_stump_root_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act1_Stump_2x2.png", "overhang_px": 96.0, "tier": 4},
			{"id": "act1_twintree_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act1_TwinTree_2x1.png", "overhang_px": 112.0, "tier": 4},
			{"id": "act1_log_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act1_Log_2x1.png", "overhang_px": 18.0, "tier": 2},
		],
		"prop_pool_1x2": [
			{"id": "act1_vertlog_1x2", "size": Vector2i(1, 2), "tex": "res://Art/Props/PROP_Act1_VertLog_1x2.png", "overhang_px": 18.0, "tier": 2},
		],
		"prop_tall_1x1": [
			{"id": "act1_tree_a_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_TreeA_1x1.png", "overhang_px": 104.0, "tier": 3},
			{"id": "act1_tree_b_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_TreeB_1x1.png", "overhang_px": 104.0, "tier": 3},
		],
		"prop_pool_1x1": [
			{"id": "act1_stump_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_Stump_1x1.png", "overhang_px": 16.0, "tier": 2},
			{"id": "act1_boulder_a_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_BoulderA_1x1.png", "overhang_px": 16.0, "tier": 1},
			{"id": "act1_boulder_b_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_BoulderB_1x1.png", "overhang_px": 16.0, "tier": 1},
			{"id": "act1_mossrock_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_MossRock_1x1.png", "overhang_px": 16.0, "tier": 1},
		],
		"prop_landmark_1x1": {"id": "act1_sign_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act1_Sign_1x1.png", "overhang_px": 16.0, "tier": 4},
		"rim_assets": {
			"canopy_wide": "res://Art/Props/Rim/RIM_Act1_Canopy_Wide.png",
			"canopy_broad": "res://Art/Props/Rim/RIM_Act1_Canopy_Broad.png",
			"tree_clump": "res://Art/Props/Rim/RIM_Act1_Tree_Clump.png",
			"shrub_a": "res://Art/Props/Rim/RIM_Act1_Shrub_A.png",
			"shrub_b": "res://Art/Props/Rim/RIM_Act1_Shrub_B.png",
			"shrub_c": "res://Art/Props/Rim/RIM_Act1_Shrub_C.png",
			"south_low_a": "res://Art/Props/Rim/RIM_Act1_South_LowA.png",
			"south_low_b": "res://Art/Props/Rim/RIM_Act1_South_LowB.png",
			"outer_puff": "res://Art/Props/Rim/RIM_Act1_Outer_Puff.png",
		},
	},
	2: {
		"name": "外围高架与街区",
		"void_color": Color("#000000"),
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
		"void_color": Color("#000000"),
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
		"void_color": Color("#000000"),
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
var outskirt_rim_count: int = 0
var path_blend_cells: Dictionary = {}       # Vector2i -> {mask, col, alt}
var decal_placements: Array[Dictionary] = []  # {cell, offset, rotation, flip_h, scale, variant}
var matched_prop_slots: Array[Dictionary] = []  # {size, origin_cell, rule_id, tex, overhang_px, flip_h, scale_var, jitter}

var _dappled_mat: ShaderMaterial = null
var _motion_mats: Array[ShaderMaterial] = []
var _occludable_props: Array[Dictionary] = []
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
	var special_rules: Dictionary = config.get("special_rules", {})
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
	_build_void_backdrop(level_root, world, preset)
	var dist_info: Dictionary = _build_board_dist_texture(ground, floor_set, board_origin, board_size)

	# 1. Layer 2: Splatmap 双材质草土混合（首选）或 Dual-Grid 回退
	var use_splat: bool = _has_grass_splat(preset)
	var blend_layer: TileMapLayer = null
	if not use_splat:
		blend_layer = _build_path_blend(world, ground, floor_set, obstacle_set, board_origin, board_size, preset, seed_salt)
		if blend_layer != null:
			blend_layer.z_index = -1

	# 2. Layer 3: GroundDecals + 出生点履带印 + 终点蓝花底光
	var decals_root: Node2D = _build_ground_decals(world, ground, blend_layer, floor_set, obstacle_set, blocked_decal_cells, spawn_cell, goal_cell, trail_dir, preset, seed_salt)
	decals_root.z_index = -1

	# 3. Layer 4: 有序规则多格覆盖栈 ObstacleProps（位于 Obstacles 之上）
	var obstacle_list: Array[Vector2i] = []
	for k: Variant in obstacle_set.keys():
		obstacle_list.append(k as Vector2i)
	matched_prop_slots = match_obstacle_props(obstacle_list, seed_salt, act_id, protected_beacons, special_rules, mech_center_set)
	props_only_obstacles_active = _build_obstacle_props(world, obstacles, matched_prop_slots, preset)
	if props_only_obstacles_active:
		obstacles.self_modulate = Color(1.0, 1.0, 1.0, 0.0)
	else:
		obstacles.self_modulate = Color.WHITE

	# 4. 墙根/悬崖 2D 伪 AO（纯道具模式下跳过方形障碍 AO，改由道具自身柔和接触投影表现）
	_build_wall_ao_layer(world, decals_root, obstacles, floor_set, obstacle_set, preset, props_only_obstacles_active)

	# 4.5. RPG Maker 式双圈密林外围封边（贴棋盘边界生长，外缘渐暗羽化融入纯黑背景）
	_build_outskirt_rim(world, ground, obstacles, floor_set, preset, dist_info, seed_salt)

	# 5. 世界空间水彩晕染 + 纸纹 Shader（Ground 叠加 Splatmap 草土混合）
	_apply_watercolor_shader(ground, obstacles, blend_layer, preset, use_splat, floor_set, obstacle_set, board_origin, board_size, spawn_cell, goal_cell, seed_salt)

	# 6. 偏色接触阴影（Algee / Charlie / Goal / Food / Mechanism）
	_apply_contact_shadows(config, preset)

	# 7. 动态斑驳光影叠层（World 下 z_index=3，按距离场裁剪防止纯黑背景出现矩形光片边界）
	_build_dappled_light(world, board_origin, board_size, preset, reduced_motion, dist_info)

	# 7.5. 清晨密林薄雾（z_index=2）与混沌丁达尔斜射光束（z_index=4）
	_build_morning_atmosphere(world, board_origin, board_size, preset, reduced_motion, dist_info)

	# 8. 全屏幕次调色与柔暗角（CanvasLayer layer=5）
	_build_act_grade_layer(level_root, preset)

	# 9. 绘本沸腾线（Food 挂载 LineBoil，Goal / MechNext 补充 boil_amp_px=0.85）
	_apply_boil_materials(config, reduced_motion)


## 清理之前装配出的全部纯表现节点，确保重入/重开安全无重名
func cleanup(level_root: Node, world: Node2D) -> void:
	_dappled_mat = null
	_motion_mats.clear()
	_occludable_props.clear()
	grass_splat_active = false
	props_only_obstacles_active = false
	outskirt_rim_count = 0
	path_blend_cells.clear()
	decal_placements.clear()
	matched_prop_slots.clear()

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
	if is_instance_valid(_dappled_mat):
		_dappled_mat.set_shader_parameter("reduced_motion", val)
	var alive: Array[ShaderMaterial] = []
	for mat: ShaderMaterial in _motion_mats:
		if is_instance_valid(mat):
			mat.set_shader_parameter("reduced_motion", val)
			alive.append(mat)
	_motion_mats = alive


static func _prop_overhang_hits_beacons(origin: Vector2i, sz: Vector2i, overhang: float, beacons: Dictionary) -> bool:
	if overhang < 48.0 or beacons.is_empty():
		return false
	var rows_up: int = 2 if overhang >= 100.0 else 1
	for dy: int in range(1, rows_up + 1):
		for dx: int in range(0, sz.x):
			if beacons.has(origin + Vector2i(dx, -dy)):
				return true
	if overhang >= 100.0:
		if beacons.has(origin + Vector2i(-1, -1)) or beacons.has(origin + Vector2i(sz.x, -1)):
			return true
	return false


static func _footprint_hits_set(fp: Array[Vector2i], cell_set: Dictionary) -> bool:
	if cell_set.is_empty():
		return false
	for c: Vector2i in fp:
		if cell_set.has(c):
			return true
	return false


## 有序规则多格覆盖栈 + 4 级稀有度灵活令牌桶冷却 + 2D 最小排斥间距 + 确定性乱序扫描。
func match_obstacle_props(
	obstacle_cells: Array,
	seed_salt: int,
	act_id: int = 1,
	protected_beacons: Dictionary = {},
	special_rules: Dictionary = {},
	mech_center_set: Dictionary = {}
) -> Array[Dictionary]:
	var low_props_only: bool = bool(special_rules.get("low_props_only", false))
	var preset: Dictionary = get_act_preset(act_id)
	var specs: Array = preset.get("prop_specs", [])
	var spec_2x2: Dictionary = _find_prop_spec(specs, Vector2i(2, 2), "prop_2x2")
	var spec_2x1: Dictionary = _find_prop_spec(specs, Vector2i(2, 1), "prop_2x1")
	var spec_1x1_fallback: Dictionary = _find_prop_spec(specs, Vector2i(1, 1), "prop_1x1")
	var pool_l: Array = _filter_existing_specs(preset.get("prop_pool_l", []))
	var pool_3x1: Array = _filter_existing_specs(preset.get("prop_pool_3x1", []))
	var pool_2x1: Array = _filter_existing_specs(preset.get("prop_pool_2x1", []))
	var pool_1x2: Array = _filter_existing_specs(preset.get("prop_pool_1x2", []))
	var pool_tall_1x1: Array = _filter_existing_specs(preset.get("prop_tall_1x1", []))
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
	var has_2x2_tex: bool = _spec_tex_exists(spec_2x2)

	# 灵活令牌桶全局状态（100% 确定性纯局部变量，按占地格数累加全局积分）
	var bucket_state: Dictionary = {
		"total_score": 0.0,
		"last_score": {},
		"placed_positions": {},
		"placed_count": {},
	}

	# Pass 1: 满底 2x2 盘根巨石阵（冷却未满时自动让位给更小形态）
	if has_2x2_tex:
		var pool_2x2: Array = [spec_2x2]
		for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x1001):
			var fp: Array[Vector2i] = [c, c + Vector2i(1, 0), c + Vector2i(0, 1), c + Vector2i(1, 1)]
			if _footprint_hits_set(fp, mech_center_set):
				continue
			if not _can_place_footprint(fp, obs_set, occupied):
				continue
			var center_v := Vector2(c) + Vector2(0.5, 0.5)
			var chosen_2x2: Dictionary = _pick_prop_token_bucket(pool_2x2, center_v, bucket_state, seed_salt ^ 0x1100, true)
			if chosen_2x2.is_empty():
				continue
			_mark_occupied(fp, occupied)
			_commit_prop_bucket(chosen_2x2, center_v, fp.size(), bucket_state)
			results.append({
				"size": Vector2i(2, 2),
				"origin_cell": c,
				"rule_id": str(chosen_2x2.get("id", "prop_2x2")),
				"tier": int(chosen_2x2.get("tier", 3)),
				"tex": str(chosen_2x2.get("tex", "")),
				"overhang_px": clampf(float(chosen_2x2.get("overhang_px", 20.0)), 16.0, 140.0),
				"flip_h": _hash_01(c.x, c.y, seed_salt ^ 0x1111) > 0.5,
				"scale_var": 0.98 + _hash_01(c.x, c.y, seed_salt ^ 0x1122) * 0.06,
				"jitter": Vector2((_hash_01(c.x, c.y, seed_salt ^ 0x1133) - 0.5) * 4.0, 0.0),
				"footprint": fp,
			})

	# Pass 2: L 型 3 格拐角（BL / BR，保持顶光一致仅做 flip_h）
	if not pool_l.is_empty():
		for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x1401):
			var fp_bl: Array[Vector2i] = [c, c + Vector2i(0, 1), c + Vector2i(1, 1)]
			var fp_br: Array[Vector2i] = [c + Vector2i(1, 0), c + Vector2i(0, 1), c + Vector2i(1, 1)]
			var matched_fp: Array[Vector2i] = []
			var flip_l: bool = false
			if _can_place_footprint(fp_bl, obs_set, occupied) and not obs_set.has(c + Vector2i(1, 0)) and not _footprint_hits_set(fp_bl, mech_center_set):
				matched_fp = fp_bl
				flip_l = false
			elif _can_place_footprint(fp_br, obs_set, occupied) and not obs_set.has(c) and not _footprint_hits_set(fp_br, mech_center_set):
				matched_fp = fp_br
				flip_l = true
			if matched_fp.is_empty():
				continue
			var center_l := Vector2(c) + Vector2(0.5, 0.5)
			var chosen_l: Dictionary = _pick_prop_token_bucket(pool_l, center_l, bucket_state, seed_salt ^ 0x1500, true)
			if chosen_l.is_empty():
				continue
			_mark_occupied(matched_fp, occupied)
			_commit_prop_bucket(chosen_l, center_l, matched_fp.size(), bucket_state)
			results.append({
				"size": Vector2i(2, 2),
				"origin_cell": c,
				"rule_id": str(chosen_l.get("id", "prop_l")),
				"tier": int(chosen_l.get("tier", 2)),
				"tex": str(chosen_l.get("tex", "")),
				"overhang_px": clampf(float(chosen_l.get("overhang_px", 20.0)), 16.0, 140.0),
				"flip_h": flip_l,
				"scale_var": 0.98 + _hash_01(c.x, c.y, seed_salt ^ 0x1515) * 0.05,
				"jitter": Vector2.ZERO,
				"footprint": matched_fp,
			})

	# Pass 3: 3x1 横向长倒木
	if not pool_3x1.is_empty():
		for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x1701):
			var fp_3x1: Array[Vector2i] = [c, c + Vector2i(1, 0), c + Vector2i(2, 0)]
			if _footprint_hits_set(fp_3x1, mech_center_set):
				continue
			if not _can_place_footprint(fp_3x1, obs_set, occupied):
				continue
			var center_3 := Vector2(c) + Vector2(1.0, 0.0)
			var chosen_3: Dictionary = _pick_prop_token_bucket(pool_3x1, center_3, bucket_state, seed_salt ^ 0x1800, true)
			if chosen_3.is_empty():
				continue
			_mark_occupied(fp_3x1, occupied)
			_commit_prop_bucket(chosen_3, center_3, fp_3x1.size(), bucket_state)
			results.append({
				"size": Vector2i(3, 1),
				"origin_cell": c,
				"rule_id": str(chosen_3.get("id", "prop_3x1")),
				"tier": int(chosen_3.get("tier", 3)),
				"tex": str(chosen_3.get("tex", "")),
				"overhang_px": clampf(float(chosen_3.get("overhang_px", 18.0)), 16.0, 140.0),
				"flip_h": _hash_01(c.x, c.y, seed_salt ^ 0x1818) > 0.5,
				"scale_var": 0.98 + _hash_01(c.x, c.y, seed_salt ^ 0x1828) * 0.05,
				"jitter": Vector2(0.0, (_hash_01(c.x, c.y, seed_salt ^ 0x1838) - 0.5) * 3.0),
				"footprint": fp_3x1,
			})

	# Pass 4: 2x1 横向（大树桩改绑 2x1 / 双树冠高树 / 横倒木，令牌桶控频 + 防正交连拼）
	var wide_2x1_cells: Dictionary = {}
	var eff_pool_2x1: Array = pool_2x1 if not pool_2x1.is_empty() else [spec_2x1]
	for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x2101):
		var fp_2x1: Array[Vector2i] = [c, c + Vector2i(1, 0)]
		if _footprint_hits_set(fp_2x1, mech_center_set):
			continue
		if not _can_place_footprint(fp_2x1, obs_set, occupied):
			continue
		if _has_adjacent_in_set(fp_2x1, wide_2x1_cells):
			continue
		var center_2 := Vector2(c) + Vector2(0.5, 0.0)
		var avail_2x1: Array = []
		for raw_s: Variant in eff_pool_2x1:
			var sd: Dictionary = raw_s as Dictionary
			var s_oh: float = float(sd.get("overhang_px", 18.0))
			if s_oh >= 48.0 and (low_props_only or _prop_overhang_hits_beacons(c, Vector2i(2, 1), s_oh, protected_beacons)):
				continue
			avail_2x1.append(sd)
		if avail_2x1.is_empty():
			continue
		var chosen_2x1: Dictionary = _pick_prop_token_bucket(avail_2x1, center_2, bucket_state, seed_salt ^ 0x2200, true)
		if chosen_2x1.is_empty():
			continue
		_mark_occupied(fp_2x1, occupied)
		_mark_occupied(fp_2x1, wide_2x1_cells)
		_commit_prop_bucket(chosen_2x1, center_2, fp_2x1.size(), bucket_state)
		var oh_2x1: float = float(chosen_2x1.get("overhang_px", 18.0))
		results.append({
			"size": Vector2i(2, 1),
			"origin_cell": c,
			"rule_id": str(chosen_2x1.get("id", "prop_2x1")),
			"tier": int(chosen_2x1.get("tier", 2)),
			"tex": str(chosen_2x1.get("tex", "")),
			"overhang_px": clampf(oh_2x1, 16.0, 140.0),
			"flip_h": _hash_01(c.x, c.y, seed_salt ^ 0x2222) > 0.5,
			"scale_var": 0.96 + _hash_01(c.x, c.y, seed_salt ^ 0x2233) * 0.07,
			"jitter": Vector2((_hash_01(c.x, c.y, seed_salt ^ 0x2244) - 0.5) * 5.0, 0.0 if oh_2x1 >= 48.0 else (_hash_01(c.x, c.y, seed_salt ^ 0x2255) - 0.5) * 3.0),
			"footprint": fp_2x1,
		})

	# Pass 5: 1x2 纵向倒木/苔岩脊
	if not pool_1x2.is_empty():
		for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x2801):
			var fp_1x2: Array[Vector2i] = [c, c + Vector2i(0, 1)]
			if _footprint_hits_set(fp_1x2, mech_center_set):
				continue
			if not _can_place_footprint(fp_1x2, obs_set, occupied):
				continue
			var center_v := Vector2(c) + Vector2(0.0, 0.5)
			var chosen_v: Dictionary = _pick_prop_token_bucket(pool_1x2, center_v, bucket_state, seed_salt ^ 0x2900, true)
			if chosen_v.is_empty():
				continue
			_mark_occupied(fp_1x2, occupied)
			_commit_prop_bucket(chosen_v, center_v, fp_1x2.size(), bucket_state)
			results.append({
				"size": Vector2i(1, 2),
				"origin_cell": c,
				"rule_id": str(chosen_v.get("id", "prop_1x2")),
				"tier": int(chosen_v.get("tier", 2)),
				"tex": str(chosen_v.get("tex", "")),
				"overhang_px": clampf(float(chosen_v.get("overhang_px", 18.0)), 16.0, 140.0),
				"flip_h": _hash_01(c.x, c.y, seed_salt ^ 0x2929) > 0.5,
				"scale_var": 0.96 + _hash_01(c.x, c.y, seed_salt ^ 0x2939) * 0.07,
				"jitter": Vector2((_hash_01(c.x, c.y, seed_salt ^ 0x2949) - 0.5) * 4.0, 0.0),
				"footprint": fp_1x2,
			})

	# Pass 6: 1x1 统一令牌桶池（合并 T1 普通石/苔石、T2 树墩、T3 高树防相邻、T4 稀有路牌<=2）
	var tall_cells: Dictionary = {}
	var sign_count: int = 0
	var sign_id: String = str(landmark_1x1.get("id", ""))
	var tall_id_set: Dictionary = {}
	for tspec: Variant in pool_tall_1x1:
		tall_id_set[str((tspec as Dictionary).get("id", ""))] = true

	for c: Vector2i in _deterministic_shuffle_cells(sorted_cells, seed_salt ^ 0x3101):
		var fp_1x1: Array[Vector2i] = [c]
		if not _can_place_footprint(fp_1x1, obs_set, occupied):
			continue
		_mark_occupied(fp_1x1, occupied)

		var is_mech_cell: bool = mech_center_set.has(c)
		var candidates_1x1: Array = []
		for base_spec: Variant in pool_1x1:
			candidates_1x1.append(base_spec)
		if not is_mech_cell and not low_props_only and not _has_adjacent_in_set(fp_1x1, tall_cells) and not _prop_overhang_hits_beacons(c, Vector2i(1, 1), 104.0, protected_beacons):
			for t_spec: Variant in pool_tall_1x1:
				candidates_1x1.append(t_spec)
		if not is_mech_cell and not landmark_1x1.is_empty() and sign_count < 2:
			candidates_1x1.append(landmark_1x1)
		if candidates_1x1.is_empty():
			candidates_1x1.append(spec_1x1_fallback)

		var center_1 := Vector2(c)
		var chosen: Dictionary = _pick_prop_token_bucket(candidates_1x1, center_1, bucket_state, seed_salt ^ 0x3300, false)
		if chosen.is_empty():
			chosen = spec_1x1_fallback

		var rule_id: String = str(chosen.get("id", "prop_1x1"))
		if not sign_id.is_empty() and rule_id == sign_id:
			sign_count += 1
		if tall_id_set.has(rule_id):
			tall_cells[c] = true
		_commit_prop_bucket(chosen, center_1, 1, bucket_state)

		var oh_1x1: float = float(chosen.get("overhang_px", 16.0))
		var jitter_y: float = 0.0 if (is_mech_cell or oh_1x1 >= 48.0) else (_hash_01(c.x, c.y, seed_salt ^ 0x3355) - 0.5) * 4.0
		results.append({
			"size": Vector2i(1, 1),
			"origin_cell": c,
			"rule_id": rule_id,
			"tier": int(chosen.get("tier", 1)),
			"tex": str(chosen.get("tex", "")),
			"overhang_px": clampf(oh_1x1, 16.0, 140.0),
			"flip_h": _hash_01(c.x, c.y, seed_salt ^ 0x3322) > 0.5,
			"scale_var": 0.94 + _hash_01(c.x, c.y, seed_salt ^ 0x3333) * 0.10,
			"jitter": Vector2((_hash_01(c.x, c.y, seed_salt ^ 0x3344) - 0.5) * 6.0, jitter_y),
			"footprint": fp_1x1,
		})

	return results


static func _deterministic_shuffle_cells(cells: Array[Vector2i], salt: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = cells.duplicate()
	var n: int = out.size()
	for i: int in range(n - 1, 0, -1):
		var r: float = _hash_01(out[i].x + i, out[i].y, salt ^ (i * 2654435761))
		var j: int = clampi(int(floor(r * float(i + 1))), 0, i)
		var tmp: Vector2i = out[i]
		out[i] = out[j]
		out[j] = tmp
	return out


func _get_prop_bucket_params(spec: Dictionary) -> Dictionary:
	var tier: int = clampi(int(spec.get("tier", 1)), 1, 4)
	var base: Dictionary = RARITY_TIERS.get(tier, RARITY_TIERS[1])
	return {
		"tier": tier,
		"cooldown": float(spec.get("cooldown", base["cooldown"])),
		"min_dist": float(spec.get("min_dist", base["min_dist"])),
		"weight": float(spec.get("weight", base["weight"])),
		"soft_ratio": float(spec.get("soft_ratio", base["soft_ratio"])),
		"count_decay": float(spec.get("count_decay", base["count_decay"])),
	}


func _nearest_same_prop_dist(rule_id: String, pos: Vector2, placed_positions: Dictionary) -> float:
	if not placed_positions.has(rule_id):
		return 9999.0
	var arr: Array = placed_positions[rule_id]
	var min_d: float = 9999.0
	for raw_p: Variant in arr:
		var d: float = pos.distance_to(raw_p as Vector2)
		if d < min_d:
			min_d = d
	return min_d


## 3 档弹性令牌桶抽样：1) 完全就绪加权抽样 → 2) 柔化半就绪加权抽样 → 3) 多格让位或单格最远最久兜底
func _pick_prop_token_bucket(
	pool: Array,
	pos: Vector2,
	state: Dictionary,
	salt: int,
	allow_skip_when_cooled: bool
) -> Dictionary:
	if pool.is_empty():
		return {}
	var total_score: float = float(state["total_score"])
	var last_score: Dictionary = state["last_score"]
	var placed_positions: Dictionary = state["placed_positions"]
	var placed_count: Dictionary = state["placed_count"]

	var ready_entries: Array[Dictionary] = []
	var soft_entries: Array[Dictionary] = []
	var best_fallback: Dictionary = {}
	var best_fallback_score: float = -9999.0

	for i: int in range(pool.size()):
		var spec: Dictionary = pool[i] as Dictionary
		var rid: String = str(spec.get("id", ""))
		var params: Dictionary = _get_prop_bucket_params(spec)
		var base_cd: float = float(params["cooldown"])
		var min_dist: float = float(params["min_dist"])
		var soft_ratio: float = float(params["soft_ratio"])
		var jitter_mul: float = 0.88 + 0.24 * _hash_01(int(round(pos.x * 2.0)) + i, int(round(pos.y * 2.0)), salt ^ 0x5A17)
		var eff_cd: float = maxf(0.5, base_cd * jitter_mul)
		var prev_s: float = float(last_score.get(rid, -999.0))
		var elapsed: float = total_score - prev_s
		var dist: float = _nearest_same_prop_dist(rid, pos, placed_positions)
		var count: int = int(placed_count.get(rid, 0))
		var eff_weight: float = maxf(0.01, float(params["weight"]) * pow(float(params["count_decay"]), float(count)))

		if elapsed >= eff_cd and dist >= min_dist:
			ready_entries.append({"spec": spec, "w": eff_weight})
		elif elapsed >= eff_cd * soft_ratio and dist >= maxf(1.5, min_dist * 0.65):
			var ramp: float = clampf(elapsed / maxf(eff_cd, 0.1), 0.25, 1.0)
			soft_entries.append({"spec": spec, "w": eff_weight * ramp})

		var fb_score: float = minf(dist, 12.0) / maxf(min_dist, 1.0) + 0.65 * clampf(elapsed / maxf(eff_cd, 1.0), 0.0, 2.0)
		fb_score += _hash_01(int(round(pos.x * 2.0)) + i, int(round(pos.y * 2.0)), salt ^ 0x9B31) * 0.12
		if fb_score > best_fallback_score:
			best_fallback_score = fb_score
			best_fallback = spec

	var chosen_pool: Array[Dictionary] = ready_entries if not ready_entries.is_empty() else soft_entries
	if not chosen_pool.is_empty():
		var w_sum: float = 0.0
		for e: Dictionary in chosen_pool:
			w_sum += float(e["w"])
		var pick_val: float = _hash_01(int(round(pos.x * 2.0)), int(round(pos.y * 2.0)), salt ^ 0x77E1) * w_sum
		var acc: float = 0.0
		for e: Dictionary in chosen_pool:
			acc += float(e["w"])
			if pick_val <= acc:
				return e["spec"] as Dictionary
		return chosen_pool[chosen_pool.size() - 1]["spec"] as Dictionary

	if allow_skip_when_cooled:
		return {}
	return best_fallback


static func _commit_prop_bucket(spec: Dictionary, pos: Vector2, tile_cost: int, state: Dictionary) -> void:
	var rid: String = str(spec.get("id", ""))
	var new_total: float = float(state["total_score"]) + float(maxi(1, tile_cost))
	state["total_score"] = new_total
	var last_score: Dictionary = state["last_score"]
	last_score[rid] = new_total
	var placed_count: Dictionary = state["placed_count"]
	placed_count[rid] = int(placed_count.get(rid, 0)) + 1
	var placed_positions: Dictionary = state["placed_positions"]
	var arr: Array = placed_positions.get(rid, [])
	arr.append(pos)
	placed_positions[rid] = arr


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
	ao_layer.z_index = -1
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
		var overhang: float = clampf(float(slot.get("overhang_px", 18.0)), 16.0, 140.0)
		var foot_px: Vector2 = Vector2(sz) * float(GridMetrics.CELL_PX)
		var base_center: Vector2 = GridMetrics.cell_to_pos(origin) + foot_px * 0.5
		var jitter: Vector2 = slot.get("jitter", Vector2.ZERO)
		var scale_var: float = float(slot.get("scale_var", 1.0))

		var sp: Sprite2D = Sprite2D.new()
		sp.texture = tex
		sp.position = base_center + Vector2(0.0, foot_px.y * 0.36) + jitter
		sp.offset = Vector2(0.0, -foot_px.y * 0.36 - overhang * 0.34)
		sp.flip_h = bool(slot.get("flip_h", false))
		sp.scale = Vector2(scale_var, scale_var)
		props_root.add_child(sp)

		var sh: Sprite2D = Sprite2D.new()
		sh.name = "PropShadow"
		sh.texture = shadow_tex
		sh.modulate = shadow_tint
		sh.show_behind_parent = true
		sh.position = Vector2(0.0, 0.0)
		sh.scale = Vector2(float(sz.x) * 1.48, float(sz.y) * 1.25)
		sp.add_child(sh)

		# 高大物件（2x1 大树桩 / 场内 1x1 与 2x1 高树）登记真实树冠包围盒与北侧遮挡区
		if overhang >= 48.0:
			var occlude_set: Dictionary = {}
			var rows_up: int = 2 if overhang >= 100.0 else 1
			for dy: int in range(1, rows_up + 1):
				for dx: int in range(0, sz.x):
					occlude_set[origin + Vector2i(dx, -dy)] = true
			if overhang >= 100.0:
				occlude_set[origin + Vector2i(-1, -1)] = true
				occlude_set[origin + Vector2i(sz.x, -1)] = true
			_occludable_props.append({
				"sprite": sp,
				"world_rect": _compute_sprite_canopy_rect(sp),
				"sort_y": sp.position.y,
				"cells": occlude_set,
				"faded": false,
				"tween": null,
			})

	return want_props_only and all_loaded


static func _compute_sprite_canopy_rect(sp: Sprite2D) -> Rect2:
	if sp == null or sp.texture == null:
		return Rect2()
	var sz: Vector2 = sp.texture.get_size() * sp.scale.abs()
	var center: Vector2 = sp.position + sp.offset * sp.scale
	var top_left: Vector2 = center - sz * 0.5
	var max_bottom: float = sp.position.y + 8.0
	var bottom: float = minf(top_left.y + sz.y, max_bottom)
	var h: float = maxf(0.0, bottom - top_left.y)
	return Rect2(top_left.x, top_left.y, sz.x, h)


## 高大障碍与外围灌木遮挡平滑虚化：支持传入 Vector2i 格或 {"rect": Rect2, "sort_y": float}
## 仅当活跃实体位于精灵排序基准线北侧（item_sort_y < entry_sort_y）且实际像素包围盒重叠时淡出至 0.36
func update_occlusion_reveal(active_items: Array, reduced_motion: bool = false) -> void:
	if _occludable_props.is_empty():
		return
	var norm_items: Array[Dictionary] = []
	var half_cell: float = float(GridMetrics.CELL_PX) * 0.42
	for raw: Variant in active_items:
		if raw is Dictionary:
			var d: Dictionary = raw as Dictionary
			if d.has("rect"):
				norm_items.append({"rect": d["rect"] as Rect2, "sort_y": float(d.get("sort_y", 0.0))})
		elif raw is Vector2i:
			var c: Vector2i = raw as Vector2i
			var cc: Vector2 = GridMetrics.cell_center(c)
			norm_items.append({
				"rect": Rect2(cc.x - half_cell, cc.y - half_cell, half_cell * 2.0, half_cell * 2.0),
				"sort_y": cc.y,
			})
	for entry: Dictionary in _occludable_props:
		var sp: Sprite2D = entry.get("sprite") as Sprite2D
		if sp == null or not is_instance_valid(sp):
			continue
		var entry_rect: Rect2 = entry.get("world_rect", Rect2()) as Rect2
		var entry_sort_y: float = float(entry.get("sort_y", sp.position.y))
		var hit_rect: Rect2 = entry_rect.grow(-6.0) if (entry_rect.size.x > 16.0 and entry_rect.size.y > 16.0) else entry_rect
		var hit: bool = false
		for item: Dictionary in norm_items:
			if float(item["sort_y"]) < entry_sort_y and hit_rect.size.x > 0.0 and hit_rect.size.y > 0.0:
				if hit_rect.intersects(item["rect"] as Rect2):
					hit = true
					break
		if hit == bool(entry["faded"]):
			continue
		entry["faded"] = hit
		var target_a: float = 0.36 if hit else 1.0
		var prev_tw: Tween = entry.get("tween") as Tween
		if prev_tw != null and prev_tw.is_valid():
			prev_tw.kill()
		if reduced_motion:
			sp.self_modulate = Color(1.0, 1.0, 1.0, target_a)
			entry["tween"] = null
		else:
			var tw: Tween = sp.create_tween()
			tw.tween_property(sp, "self_modulate:a", target_a, 0.14).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			entry["tween"] = tw


func _build_morning_atmosphere(
	world: Node2D,
	board_origin: Vector2i,
	board_size: Vector2i,
	preset: Dictionary,
	reduced_motion: bool,
	dist_info: Dictionary
) -> void:
	if not bool(preset.get("morning_atmosphere", false)):
		return
	var board_px: Vector2 = Vector2(board_size) * float(GridMetrics.CELL_PX)
	var origin_px: Vector2 = Vector2(board_origin) * float(GridMetrics.CELL_PX)
	var margin: float = float(GridMetrics.CELL_PX) * 3.5
	var center: Vector2 = origin_px + board_px * 0.5
	var size_sc: Vector2 = board_px + Vector2(margin * 2.0, margin * 2.0)
	var red_val: float = 1.0 if reduced_motion else 0.0

	var mist_shader: Shader = _load_shader(SHADER_MORNING_MIST)
	if mist_shader != null:
		var mist_mat: ShaderMaterial = ShaderMaterial.new()
		mist_mat.shader = mist_shader
		mist_mat.set_shader_parameter("reduced_motion", red_val)
		if dist_info.has("tex"):
			mist_mat.set_shader_parameter("use_board_mask", 1.0)
			mist_mat.set_shader_parameter("board_dist_tex", dist_info["tex"])
			mist_mat.set_shader_parameter("mask_origin_world", dist_info["origin_world"])
			mist_mat.set_shader_parameter("mask_size_world", dist_info["size_world"])
		var mist_sp: Sprite2D = Sprite2D.new()
		mist_sp.name = "MorningMistOverlay"
		mist_sp.texture = _get_or_create_white_1x1_tex()
		mist_sp.position = center
		mist_sp.scale = size_sc
		mist_sp.z_index = 2
		mist_sp.material = mist_mat
		world.add_child(mist_sp)
		_motion_mats.append(mist_mat)

	var ray_shader: Shader = _load_shader(SHADER_GOD_RAYS)
	if ray_shader != null:
		var ray_mat: ShaderMaterial = ShaderMaterial.new()
		ray_mat.shader = ray_shader
		ray_mat.set_shader_parameter("reduced_motion", red_val)
		if dist_info.has("tex"):
			ray_mat.set_shader_parameter("use_board_mask", 1.0)
			ray_mat.set_shader_parameter("board_dist_tex", dist_info["tex"])
			ray_mat.set_shader_parameter("mask_origin_world", dist_info["origin_world"])
			ray_mat.set_shader_parameter("mask_size_world", dist_info["size_world"])
		var ray_sp: Sprite2D = Sprite2D.new()
		ray_sp.name = "GodRaysOverlay"
		ray_sp.texture = _get_or_create_white_1x1_tex()
		ray_sp.position = center
		ray_sp.scale = size_sc
		ray_sp.z_index = 4
		ray_sp.material = ray_mat
		world.add_child(ray_sp)
		_motion_mats.append(ray_mat)


static func _spec_tex_exists(spec: Dictionary) -> bool:
	var p: String = str(spec.get("tex", ""))
	return not p.is_empty() and ResourceLoader.exists(p)


static func _filter_existing_specs(raw_pool: Array) -> Array:
	var out: Array = []
	for raw: Variant in raw_pool:
		var spec: Dictionary = raw as Dictionary
		if _spec_tex_exists(spec):
			out.append(spec)
	return out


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
	base_mat.set_shader_parameter("obs_shade_enabled", 0.0)

	obstacles.material = base_mat
	if blend_layer != null:
		blend_layer.material = base_mat

	var grass_tex: Texture2D = null
	if use_splat:
		grass_tex = load(str(preset.get("grass_seamless_tex", ""))) as Texture2D
	var splat_active: bool = use_splat and grass_tex != null
	var has_obs_shade: bool = not obstacle_set.is_empty()

	if not splat_active and not has_obs_shade:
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
	ground_mat.set_shader_parameter("splat_tex", splat_tex)
	ground_mat.set_shader_parameter("splat_origin_world", ground.to_global(splat_origin_local))
	ground_mat.set_shader_parameter("splat_size_world", splat_size_local * ground.global_scale.abs())
	if splat_active:
		ground_mat.set_shader_parameter("grass_blend_enabled", 1.0)
		ground_mat.set_shader_parameter("grass_tex", grass_tex)
		ground_mat.set_shader_parameter("grass_tex_scale", 0.0036)
		ground_mat.set_shader_parameter("grass_edge_softness", 0.115)
		grass_splat_active = true
	else:
		ground_mat.set_shader_parameter("grass_blend_enabled", 0.0)
		grass_splat_active = false
	if has_obs_shade:
		ground_mat.set_shader_parameter("obs_shade_enabled", 1.0)
		ground_mat.set_shader_parameter("obs_shade_color", preset.get("shadow_color", Color("#2A3328")))
		ground_mat.set_shader_parameter("obs_shade_strength", 0.36)
	else:
		ground_mat.set_shader_parameter("obs_shade_enabled", 0.0)
	ground.material = ground_mat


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

	# 1 次轻量 3x3 高斯平滑草土权重
	var grass_smooth: PackedFloat32Array = PackedFloat32Array()
	grass_smooth.resize(w * h)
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
			grass_smooth[gy * w + gx] = clampf(acc / maxf(w_sum, 1.0), 0.0, 1.0)

	# 升级至 FORMAT_RG8（每格 8x8 子像素）：.r = 双线性平滑草土权重，.g = 不可走障碍格 2 轮可分离 5-tap 高斯圆润遮罩
	const SUB := 8
	var tw: int = w * SUB
	var th: int = h * SUB
	var obs_buf: PackedFloat32Array = PackedFloat32Array()
	obs_buf.resize(tw * th)
	var obs_tmp: PackedFloat32Array = PackedFloat32Array()
	obs_tmp.resize(tw * th)
	for py: int in range(th):
		@warning_ignore("integer_division")
		var cgy: int = py / SUB
		for px: int in range(tw):
			@warning_ignore("integer_division")
			var cgx: int = px / SUB
			var c: Vector2i = Vector2i(ox + cgx, oy + cgy)
			obs_buf[py * tw + px] = 1.0 if obstacle_set.has(c) else 0.0

	for _pass: int in range(2):
		for py: int in range(th):
			var row_off: int = py * tw
			for px: int in range(tw):
				var s: float = (
					obs_buf[row_off + clampi(px - 2, 0, tw - 1)] * 1.0
					+ obs_buf[row_off + clampi(px - 1, 0, tw - 1)] * 4.0
					+ obs_buf[row_off + px] * 6.0
					+ obs_buf[row_off + clampi(px + 1, 0, tw - 1)] * 4.0
					+ obs_buf[row_off + clampi(px + 2, 0, tw - 1)] * 1.0
				) / 16.0
				obs_tmp[row_off + px] = s
		for py: int in range(th):
			var y_m2: int = clampi(py - 2, 0, th - 1) * tw
			var y_m1: int = clampi(py - 1, 0, th - 1) * tw
			var y_0: int = py * tw
			var y_p1: int = clampi(py + 1, 0, th - 1) * tw
			var y_p2: int = clampi(py + 2, 0, th - 1) * tw
			for px: int in range(tw):
				var s: float = (
					obs_tmp[y_m2 + px] * 1.0
					+ obs_tmp[y_m1 + px] * 4.0
					+ obs_tmp[y_0 + px] * 6.0
					+ obs_tmp[y_p1 + px] * 4.0
					+ obs_tmp[y_p2 + px] * 1.0
				) / 16.0
				obs_buf[y_0 + px] = s

	var img: Image = Image.create(tw, th, false, Image.FORMAT_RG8)
	for py: int in range(th):
		var fy: float = (float(py) + 0.5) / float(SUB) - 0.5
		var y0: int = clampi(int(floor(fy)), 0, h - 1)
		var y1: int = clampi(y0 + 1, 0, h - 1)
		var ty: float = clampf(fy - float(y0), 0.0, 1.0)
		for px: int in range(tw):
			var fx: float = (float(px) + 0.5) / float(SUB) - 0.5
			var x0: int = clampi(int(floor(fx)), 0, w - 1)
			var x1: int = clampi(x0 + 1, 0, w - 1)
			var tx: float = clampf(fx - float(x0), 0.0, 1.0)
			var g00: float = grass_smooth[y0 * w + x0]
			var g10: float = grass_smooth[y0 * w + x1]
			var g01: float = grass_smooth[y1 * w + x0]
			var g11: float = grass_smooth[y1 * w + x1]
			var g_val: float = lerpf(lerpf(g00, g10, tx), lerpf(g01, g11, tx), ty)
			var o_val: float = clampf(obs_buf[py * tw + px], 0.0, 1.0)
			img.set_pixel(px, py, Color(g_val, o_val, 0.0, 1.0))

	return ImageTexture.create_from_image(img)


func _apply_contact_shadows(config: Dictionary, preset: Dictionary) -> void:
	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))
	var shadow_tex: ImageTexture = _get_or_create_oval_shadow_tex()
	var shadow_tint: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 1.0)

	var head_sp: Sprite2D = config.get("head_sprite") as Sprite2D
	if head_sp != null:
		_ensure_contact_shadow(head_sp, shadow_tex, shadow_tint, Vector2(0.0, -19.0), Vector2(0.98, 0.72))

	var tail_sp: Sprite2D = config.get("tail_sprite") as Sprite2D
	if tail_sp != null:
		_ensure_contact_shadow(tail_sp, shadow_tex, shadow_tint, Vector2(0.0, -14.0), Vector2(1.34, 0.96))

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
			_ensure_contact_shadow(mech_node, shadow_tex, shadow_tint, Vector2(0.0, -30.0), Vector2(1.02, 0.78), true)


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


func _build_void_backdrop(level_root: Node, world: Node2D, preset: Dictionary) -> void:
	var bg_node: CanvasItem = world.get_node_or_null("Bg") as CanvasItem
	if bg_node != null:
		bg_node.visible = false

	var layer: CanvasLayer = CanvasLayer.new()
	layer.name = "VoidBackdropLayer"
	layer.layer = -10

	var rect: ColorRect = ColorRect.new()
	rect.name = "VoidRect"
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.color = preset.get("void_color", Color("#000000"))
	layer.add_child(rect)
	level_root.add_child(layer)


func _build_board_dist_texture(
	ground: TileMapLayer,
	floor_set: Dictionary,
	board_origin: Vector2i,
	board_size: Vector2i
) -> Dictionary:
	var pad_cells: int = 4
	var sub: int = 2
	var max_dist_cells: float = 2.6
	var grid_w: int = maxi(4, board_size.x + pad_cells * 2)
	var grid_h: int = maxi(4, board_size.y + pad_cells * 2)
	var tex_w: int = grid_w * sub
	var tex_h: int = grid_h * sub
	var ox: int = board_origin.x - pad_cells
	var oy: int = board_origin.y - pad_cells

	var floor_coords: Array[Vector2] = []
	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		floor_coords.append(Vector2(float(c.x) + 0.5, float(c.y) + 0.5))

	var raw_vals: PackedFloat32Array = PackedFloat32Array()
	raw_vals.resize(tex_w * tex_h)
	for py: int in range(tex_h):
		var wy: float = float(oy) + (float(py) + 0.5) / float(sub)
		for px: int in range(tex_w):
			var wx: float = float(ox) + (float(px) + 0.5) / float(sub)
			var cell: Vector2i = Vector2i(int(floor(wx)), int(floor(wy)))
			if floor_set.has(cell):
				raw_vals[py * tex_w + px] = 0.0
				continue
			var min_d2: float = 999999.0
			for fc: Vector2 in floor_coords:
				var dx: float = maxf(0.0, absf(wx - fc.x) - 0.5)
				var dy: float = maxf(0.0, absf(wy - fc.y) - 0.5)
				var d2: float = dx * dx + dy * dy
				if d2 < min_d2:
					min_d2 = d2
			var norm_d: float = clampf(sqrt(min_d2) / max_dist_cells, 0.0, 1.0)
			raw_vals[py * tex_w + px] = norm_d

	# 1 次 3x3 平滑，消除子格锯齿过渡
	var img: Image = Image.create(tex_w, tex_h, false, Image.FORMAT_R8)
	for py: int in range(tex_h):
		for px: int in range(tex_w):
			var acc: float = 0.0
			var w_sum: float = 0.0
			for ky: int in range(-1, 2):
				var sy: int = clampi(py + ky, 0, tex_h - 1)
				var wy_k: float = 2.0 if ky == 0 else 1.0
				for kx: int in range(-1, 2):
					var sx: int = clampi(px + kx, 0, tex_w - 1)
					var wx_k: float = 2.0 if kx == 0 else 1.0
					var kw: float = wx_k * wy_k
					acc += raw_vals[sy * tex_w + sx] * kw
					w_sum += kw
			var v: float = clampf(acc / maxf(w_sum, 1.0), 0.0, 1.0)
			img.set_pixel(px, py, Color(v, v, v, 1.0))

	var tex: ImageTexture = ImageTexture.create_from_image(img)
	var origin_local: Vector2 = Vector2(ox, oy) * float(GridMetrics.CELL_PX)
	var size_local: Vector2 = Vector2(grid_w, grid_h) * float(GridMetrics.CELL_PX)
	return {
		"tex": tex,
		"origin_world": ground.to_global(origin_local),
		"size_world": size_local * ground.global_scale.abs(),
	}


func _build_outskirt_rim(
	world: Node2D,
	ground: TileMapLayer,
	obstacles: TileMapLayer,
	floor_set: Dictionary,
	preset: Dictionary,
	dist_info: Dictionary,
	seed_salt: int
) -> void:
	outskirt_rim_count = 0
	var rim_paths: Dictionary = preset.get("rim_assets", {})
	if rim_paths.is_empty():
		return

	var rim_tex: Dictionary = {}
	for key_var: Variant in rim_paths.keys():
		var key: String = str(key_var)
		var path: String = str(rim_paths[key])
		if path.is_empty() or not ResourceLoader.exists(path):
			continue
		var loaded: Texture2D = load(path) as Texture2D
		if loaded != null:
			rim_tex[key] = loaded
	if rim_tex.is_empty():
		return

	var ring1_set: Dictionary = {}
	for k: Variant in floor_set.keys():
		var c: Vector2i = k as Vector2i
		for oy: int in range(-1, 2):
			for ox: int in range(-1, 2):
				if ox == 0 and oy == 0:
					continue
				var n: Vector2i = c + Vector2i(ox, oy)
				if not floor_set.has(n):
					ring1_set[n] = true

	var ring2_set: Dictionary = {}
	for k: Variant in ring1_set.keys():
		var c: Vector2i = k as Vector2i
		for oy: int in range(-1, 2):
			for ox: int in range(-1, 2):
				if ox == 0 and oy == 0:
					continue
				var n: Vector2i = c + Vector2i(ox, oy)
				if not floor_set.has(n) and not ring1_set.has(n):
					ring2_set[n] = true

	var rim_shader: Shader = _load_shader(SHADER_RIM_VOID_FADE)
	var rim_mat: ShaderMaterial = null
	var rim_back_mat: ShaderMaterial = null
	if rim_shader != null and dist_info.has("tex"):
		rim_mat = ShaderMaterial.new()
		rim_mat.shader = rim_shader
		rim_mat.set_shader_parameter("board_dist_tex", dist_info["tex"])
		rim_mat.set_shader_parameter("mask_origin_world", dist_info["origin_world"])
		rim_mat.set_shader_parameter("mask_size_world", dist_info["size_world"])
		rim_mat.set_shader_parameter("void_color", preset.get("void_color", Color("#000000")))
		rim_mat.set_shader_parameter("darken_start", 0.16)
		rim_mat.set_shader_parameter("darken_end", 0.80)
		rim_mat.set_shader_parameter("fade_start", 0.44)
		rim_mat.set_shader_parameter("fade_end", 0.96)

		rim_back_mat = rim_mat.duplicate() as ShaderMaterial
		rim_back_mat.set_shader_parameter("darken_start", 0.08)
		rim_back_mat.set_shader_parameter("darken_end", 0.72)
		rim_back_mat.set_shader_parameter("fade_start", 0.34)
		rim_back_mat.set_shader_parameter("fade_end", 0.94)

	var back_root: Node2D = Node2D.new()
	back_root.name = "OutskirtRimBack"
	back_root.z_index = -2
	back_root.y_sort_enabled = true
	world.add_child(back_root)
	world.move_child(back_root, ground.get_index())

	var front_root: Node2D = Node2D.new()
	front_root.name = "OutskirtRimFront"
	front_root.z_index = 0
	front_root.y_sort_enabled = true
	world.add_child(front_root)
	var ao_node: Node = world.get_node_or_null("WallAoLayer")
	var front_idx: int = (ao_node.get_index() + 1) if ao_node != null else obstacles.get_index()
	world.move_child(front_root, mini(front_idx, obstacles.get_index()))

	var shadow_color: Color = preset.get("shadow_color", Color("#2A3328"))
	var shadow_tex: ImageTexture = _get_or_create_oval_shadow_tex()
	var cushion_tex: ImageTexture = _get_or_create_rim_cushion_tex()

	# 1. Ring 1 柔和径向暗影垫（消除树干后黑孔且绝无硬树叶被 Ground 切边）+ Ring 2 外圈暗冠（外推避开 Ground 边界）
	var ring1_list: Array[Vector2i] = _sorted_cell_keys(ring1_set)
	var ring2_list: Array[Vector2i] = _sorted_cell_keys(ring2_set)
	var floor_centers: Array[Vector2] = []
	for fk: Variant in floor_set.keys():
		var fc: Vector2i = fk as Vector2i
		floor_centers.append(Vector2(fc))
	var outer_tex: Texture2D = rim_tex.get("outer_puff", rim_tex.get("canopy_broad", null)) as Texture2D
	var broad_tex: Texture2D = rim_tex.get("canopy_broad", outer_tex) as Texture2D
	for c: Vector2i in ring1_list:
		var pos_u: Vector2 = GridMetrics.cell_center(c) + Vector2(
			(_hash_01(c.x, c.y, seed_salt ^ 0x1A2B) * 2.0 - 1.0) * 6.0,
			(_hash_01(c.x, c.y, seed_salt ^ 0x2B3C) * 2.0 - 1.0) * 6.0
		)
		var sc_u: float = 1.05 + _hash_01(c.x, c.y, seed_salt ^ 0x3C4D) * 0.16
		var sp_u: Sprite2D = _spawn_rim_sprite(back_root, cushion_tex, pos_u, Vector2.ZERO, sc_u, false, Color.WHITE, null, null, Color.TRANSPARENT)
		sp_u.name = "RimCushion"
		outskirt_rim_count += 1
	for c: Vector2i in ring2_list:
		if outer_tex == null:
			continue
		var is_south_outer: bool = ring1_set.has(c + Vector2i.UP) and not ring1_set.has(c + Vector2i.DOWN)
		var pick_tex: Texture2D = outer_tex if (is_south_outer or _hash_01(c.x, c.y, seed_salt ^ 0x1144) > 0.28) else broad_tex
		# 沿远离最近地板格的方向外推 16px，避免外二圈树叶伸入 Ground 下方被切一半
		var push_away: Vector2 = Vector2.ZERO
		if not floor_centers.is_empty():
			var cv: Vector2 = Vector2(c)
			var nearest: Vector2 = floor_centers[0]
			var best_d2: float = cv.distance_squared_to(nearest)
			for fpos: Vector2 in floor_centers:
				var d2: float = cv.distance_squared_to(fpos)
				if d2 < best_d2:
					best_d2 = d2
					nearest = fpos
			var diff: Vector2 = cv - nearest
			if diff.length_squared() > 0.001:
				push_away = diff.normalized() * 16.0
		var pos: Vector2 = GridMetrics.cell_center(c) + push_away
		pos += Vector2(
			(_hash_01(c.x, c.y, seed_salt ^ 0x2233) * 2.0 - 1.0) * 10.0,
			(_hash_01(c.x, c.y, seed_salt ^ 0x3344) * 2.0 - 1.0) * 8.0
		)
		var sc: float = (0.86 if is_south_outer else 0.90) + _hash_01(c.x, c.y, seed_salt ^ 0x4455) * 0.14
		var flip_h: bool = _hash_01(c.x, c.y, seed_salt ^ 0x5566) > 0.5
		var tint: Color = Color(0.64, 0.70, 0.66, 0.96) if not is_south_outer else Color(0.52, 0.58, 0.54, 0.92)
		_spawn_rim_sprite(back_root, pick_tex, pos, Vector2.ZERO, sc, flip_h, tint, rim_back_mat, null, Color.TRANSPARENT)
		outskirt_rim_count += 1

	# 2. Ring 1 贴边森林围墙（统一 2.5D 接地 Y-Sort：根部钉死接地点，北高南低、岛状空位仅刷中低矮灌木）
	var consumed_north: Dictionary = {}
	var shrub_keys: Array[String] = []
	for k_sh: String in ["shrub_a", "shrub_b", "shrub_c"]:
		if rim_tex.has(k_sh):
			shrub_keys.append(k_sh)
	var side_keys: Array[String] = shrub_keys.duplicate()
	if rim_tex.has("tree_clump"):
		side_keys.append("tree_clump")
	var south_keys: Array[String] = []
	for k_south: String in ["south_low_a", "south_low_b"]:
		if rim_tex.has(k_south):
			south_keys.append(k_south)
	var wide_keys: Array[String] = []
	for k_wide: String in ["canopy_wide", "canopy_broad"]:
		if rim_tex.has(k_wide):
			wide_keys.append(k_wide)

	for c: Vector2i in ring1_list:
		if consumed_north.has(c):
			continue
		var has_n: bool = floor_set.has(c + Vector2i.UP)
		var has_s: bool = floor_set.has(c + Vector2i.DOWN)
		var has_l: bool = floor_set.has(c + Vector2i.LEFT)
		var has_r: bool = floor_set.has(c + Vector2i.RIGHT)
		var is_pure_south: bool = has_n and not has_s and not has_l and not has_r
		var is_pure_north: bool = has_s and not has_n and not has_l and not has_r
		var is_north_concave: bool = has_s and not has_n and (has_l or has_r)
		var is_island_pocket: bool = has_n and not is_pure_south
		var flip_h: bool = _hash_01(c.x, c.y, seed_salt ^ 0x7711) > 0.5
		var jx: float = (_hash_01(c.x, c.y, seed_salt ^ 0x8822) * 2.0 - 1.0) * 5.0
		var jy: float = (_hash_01(c.x, c.y, seed_salt ^ 0x9933) * 2.0 - 1.0) * 3.0
		var cc: Vector2 = GridMetrics.cell_center(c)

		# 2a. 纯南缘：低矮收边灌木，贴合底边不挡底行可走格
		if is_pure_south and not south_keys.is_empty():
			var sk: String = south_keys[posmod(c.x * 31 + c.y * 17 + seed_salt, south_keys.size())]
			var stex: Texture2D = rim_tex[sk] as Texture2D
			var spos: Vector2 = Vector2(cc.x + jx, cc.y + 22.0 + jy)
			var ssc: float = 1.12 + _hash_01(c.x, c.y, seed_salt ^ 0xAA44) * 0.12
			var sp_s: Sprite2D = _spawn_rim_sprite(front_root, stex, spos, Vector2(0.0, -float(stex.get_height()) * 0.24), ssc, flip_h, Color(0.76, 0.80, 0.78, 1.0), rim_mat, null, Color.TRANSPARENT)
			_register_occludable_rim_sprite(sp_s)
			outskirt_rim_count += 1
			continue

		# 2b. 中间岛状空位（北侧紧贴可走格）：禁刷高大树冠，仅用中低矮灌木/盘根堆保持北通道可读
		if is_island_pocket and not shrub_keys.is_empty():
			var ik: String = shrub_keys[posmod((c.x * 73856093) ^ (c.y * 19349663) ^ seed_salt, shrub_keys.size())]
			var itex: Texture2D = rim_tex[ik] as Texture2D
			var ipos: Vector2 = Vector2(cc.x + jx, cc.y + 22.0 + jy)
			var isc: float = 0.88 + _hash_01(c.x, c.y, seed_salt ^ 0xAB12) * 0.14
			var sh_tint_i: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 0.44)
			var sp_i: Sprite2D = _spawn_rim_sprite(front_root, itex, ipos, Vector2(0.0, -float(itex.get_height()) * 0.34), isc, flip_h, Color(0.92, 0.96, 0.93, 1.0), rim_mat, shadow_tex, sh_tint_i)
			_register_occludable_rim_sprite(sp_i)
			outskirt_rim_count += 1
			continue

		# 2c. 纯北缘直边：优先横向 2 格连拼高大双树冠，根部钉在 cell_bottom - 8（恒在最北行管道/花/阿吉后方）
		if is_pure_north and not wide_keys.is_empty():
			var c_right: Vector2i = c + Vector2i.RIGHT
			var right_is_pure_north: bool = ring1_set.has(c_right) and not consumed_north.has(c_right) \
				and floor_set.has(c_right + Vector2i.DOWN) and not floor_set.has(c_right + Vector2i.UP) \
				and not floor_set.has(c_right + Vector2i.LEFT) and not floor_set.has(c_right + Vector2i.RIGHT)
			if right_is_pure_north and _hash_01(c.x, c.y, seed_salt ^ 0xBB55) < 0.78:
				consumed_north[c] = true
				consumed_north[c_right] = true
				var wk: String = wide_keys[posmod(c.x * 13 + c.y * 29 + seed_salt, wide_keys.size())]
				var wtex: Texture2D = rim_tex[wk] as Texture2D
				var wpos: Vector2 = Vector2((cc.x + GridMetrics.cell_center(c_right).x) * 0.5 + jx * 0.5, cc.y + 40.0 + jy)
				var wsc: float = 1.06 + _hash_01(c.x, c.y, seed_salt ^ 0xCC66) * 0.14
				var sh_tint_w: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 0.58)
				_spawn_rim_sprite(front_root, wtex, wpos, Vector2(0.0, -float(wtex.get_height()) * 0.42), wsc, flip_h, Color(0.95, 0.98, 0.95, 1.0), rim_mat, shadow_tex, sh_tint_w)
				outskirt_rim_count += 1
				continue

		if side_keys.is_empty():
			continue

		# 2d. 单格纯北缘 / L 型内凹转角 / 左右侧边 / 外拐角
		var idx: int = posmod((c.x * 73856093) ^ (c.y * 19349663) ^ seed_salt, side_keys.size())
		var pkey: String = side_keys[idx]
		if is_pure_north and rim_tex.has("tree_clump") and _hash_01(c.x, c.y, seed_salt ^ 0xDD77) < 0.65:
			pkey = "tree_clump"
		var ptex: Texture2D = rim_tex[pkey] as Texture2D
		var pull_x: float = 0.0
		var base_y_off: float = 28.0
		var off_ratio: float = 0.34
		if is_pure_north:
			base_y_off = 40.0
			off_ratio = 0.42
		elif is_north_concave:
			base_y_off = 34.0
			off_ratio = 0.36
			if has_l:
				pull_x -= 10.0
			if has_r:
				pull_x += 10.0
		else:
			if has_l:
				pull_x -= 14.0
			if has_r:
				pull_x += 14.0
			if pull_x == 0.0:
				for d: Vector2i in DIAGONAL_DIRS:
					if floor_set.has(c + d):
						pull_x += float(d.x) * 5.0
						break
		var base_pos: Vector2 = Vector2(cc.x + pull_x + jx, cc.y + base_y_off + jy)
		var psc: float = (1.02 if pkey == "tree_clump" else 0.96) + _hash_01(c.x, c.y, seed_salt ^ 0xEE88) * 0.16
		var sh_tint: Color = Color(shadow_color.r, shadow_color.g, shadow_color.b, 0.48)
		var sp_rim: Sprite2D = _spawn_rim_sprite(front_root, ptex, base_pos, Vector2(0.0, -float(ptex.get_height()) * off_ratio), psc, flip_h, Color(0.92, 0.96, 0.93, 1.0), rim_mat, shadow_tex, sh_tint)
		if not is_pure_north:
			_register_occludable_rim_sprite(sp_rim)
		outskirt_rim_count += 1


func _register_occludable_rim_sprite(sp: Sprite2D) -> void:
	if sp == null or sp.texture == null:
		return
	var canopy: Rect2 = _compute_sprite_canopy_rect(sp)
	if canopy.size.y < 18.0:
		return
	_occludable_props.append({
		"sprite": sp,
		"world_rect": canopy,
		"sort_y": sp.position.y,
		"cells": {},
		"faded": false,
		"tween": null,
	})


func _spawn_rim_sprite(
	parent: Node2D,
	tex: Texture2D,
	pos: Vector2,
	offset: Vector2,
	scale_val: float,
	flip_h: bool,
	tint: Color,
	mat: ShaderMaterial,
	shadow_tex: Texture2D,
	shadow_tint: Color
) -> Sprite2D:
	var sp: Sprite2D = Sprite2D.new()
	sp.texture = tex
	sp.position = pos
	sp.offset = offset
	sp.scale = Vector2(scale_val, scale_val)
	sp.flip_h = flip_h
	sp.modulate = tint
	if mat != null:
		sp.material = mat
	parent.add_child(sp)
	if shadow_tex != null and shadow_tint.a > 0.01:
		var sh: Sprite2D = Sprite2D.new()
		sh.name = "RimShadow"
		sh.texture = shadow_tex
		sh.modulate = shadow_tint
		sh.show_behind_parent = true
		sh.position = Vector2(0.0, offset.y + float(tex.get_height()) * 0.28)
		sh.scale = Vector2(float(tex.get_width()) / 64.0 * 1.05, float(tex.get_height()) / 64.0 * 0.55)
		sp.add_child(sh)
	return sp


static func _sorted_cell_keys(cell_set: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for k: Variant in cell_set.keys():
		out.append(k as Vector2i)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)
	return out


func _build_dappled_light(
	world: Node2D,
	board_origin: Vector2i,
	board_size: Vector2i,
	preset: Dictionary,
	reduced_motion: bool,
	dist_info: Dictionary = {}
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
	if dist_info.has("tex"):
		mat.set_shader_parameter("use_board_mask", 1.0)
		mat.set_shader_parameter("board_dist_tex", dist_info["tex"])
		mat.set_shader_parameter("mask_origin_world", dist_info["origin_world"])
		mat.set_shader_parameter("mask_size_world", dist_info["size_world"])
		mat.set_shader_parameter("mask_fade_start", 0.08)
		mat.set_shader_parameter("mask_fade_end", 0.46)
	else:
		mat.set_shader_parameter("use_board_mask", 0.0)
	_dappled_mat = mat

	var board_px: Vector2 = Vector2(board_size) * float(GridMetrics.CELL_PX)
	var origin_px: Vector2 = Vector2(board_origin) * float(GridMetrics.CELL_PX)
	var margin: float = float(GridMetrics.CELL_PX) * 3.5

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


func _get_or_create_rim_cushion_tex() -> ImageTexture:
	if _tex_cache.has("rim_cushion"):
		return _tex_cache["rim_cushion"] as ImageTexture
	var size: int = 192
	var img: Image = Image.create(size, size, false, Image.FORMAT_RGBA8)
	var half: float = float(size) * 0.5
	var base_col: Color = Color("#142016")
	for y: int in range(size):
		for x: int in range(size):
			var dx: float = (float(x) + 0.5 - half) / half
			var dy: float = (float(y) + 0.5 - half) / half
			var r: float = sqrt(dx * dx + dy * dy)
			var t: float = clampf((r - 0.18) / 0.80, 0.0, 1.0)
			var falloff: float = 1.0 - (t * t * (3.0 - 2.0 * t))
			img.set_pixel(x, y, Color(base_col.r, base_col.g, base_col.b, 0.94 * falloff))
	var tex: ImageTexture = ImageTexture.create_from_image(img)
	_tex_cache["rim_cushion"] = tex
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
