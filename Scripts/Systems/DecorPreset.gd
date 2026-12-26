class_name DecorPreset
extends RefCounted
## ============================================================================
## DecorPreset — 装饰预设 / 种子路由 / 确定性哈希与噪声工具（纯数据 + 静态函数）
## ----------------------------------------------------------------------------
## 职责：
##   1. 维护 1-4 幕生态预设（ACT_PRESETS）、稀有度令牌桶默认配置、特殊种子预设与 Shader 路径常量；
##   2. 跨平台确定性种子路由（FNV-1a）、机关花核变体 / 镜像选型；
##   3. 确定性 2D 值噪声 / fBm、格集合 / 可走格 / 邻接判定 / 排序等无状态工具。
## 不负责：节点创建、绘制顺序、材质缓存或任何玩法规则判定。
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
	"ROAD_2LANE": {"road_lane_count": 2, "road_lane_width_px": 144.0},
	"ROAD_4LANE": {"road_lane_count": 4, "road_lane_width_px": 128.0},
	"ROAD_STRAIGHT": {"road_shape": "straight"},
	"ROAD_CURVE": {"road_shape": "gentle_curve"},
	"ROAD_BEND": {"road_shape": "fillet_bend"},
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
	return clampi(int(floor(hash_01(cell.x, cell.y, seed_salt ^ 0x4D454348) * 4.0)), 0, 3)


## 机关花核确定性左右镜像（配合 3 种姿态倍增视觉多样性，同种子跨设备 100% 一致）
static func pick_mech_flip_h(cell: Vector2i, seed_salt: int) -> bool:
	return hash_01(cell.x, cell.y, seed_salt ^ 0x464C4950) > 0.5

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
		"perspective": "elevated",
		"rim_style": "elevated_overpass",
		"ground_tileset": "res://Art/Tiles/TerrainAct2Overpass.tres",
		"path_blend_tex": "",
		"road_enabled": true,
		"road_lane_count_mode": "seed_random",
		"road_lane_count": 2,
		"road_lane_width_px": 144.0,
		"road_lane_width_2lane_px": 144.0,
		"road_lane_width_4lane_px": 128.0,
		"road_curb_width_px": 15.0,
		"road_curb_len_px": 384.0,
		"road_asphalt_tex": "res://Art/Tiles/TILE_Act2_AsphaltSeamless.png",
		"road_curb_tex": "res://Art/Tiles/TILE_Act2_CurbStrip.png",
		"hide_obstacle_tiles_when_props_ready": true,
		"decal_atlas_tex": "res://Art/Decals/DECALS_Act2.png",
		"decal_zone_variants": {
			"asphalt": [0, 1, 2, 3],
			"curb": [],
			"sidewalk": [4, 5, 6, 7],
		},
		"prop_specs": [
			{"id": "act2_ruin_2x2", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act2_Ruin_2x2.png", "overhang_px": 20.0, "tier": 3, "zones": ["sidewalk"]},
			{"id": "act2_barrier_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act2_Barrier_2x1.png", "overhang_px": 18.0, "tier": 2, "zones": ["asphalt"]},
			{"id": "act2_pillar_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act2_Pillar_1x1.png", "overhang_px": 16.0, "tier": 1, "zones": ["asphalt", "curb", "sidewalk"]},
		],
		"prop_pool_l": [
			{"id": "act2_corner_wall_l", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act2_CornerWall_L.png", "overhang_px": 20.0, "tier": 2, "zones": ["sidewalk"]},
			{"id": "act2_corner_guard_l", "size": Vector2i(2, 2), "tex": "res://Art/Props/PROP_Act2_CornerGuard_L.png", "overhang_px": 18.0, "tier": 2, "zones": ["asphalt"]},
		],
		"prop_pool_3x1": [
			{"id": "act2_guardrail_3x1", "size": Vector2i(3, 1), "tex": "res://Art/Props/PROP_Act2_Guardrail_3x1.png", "overhang_px": 18.0, "tier": 3, "zones": ["asphalt"]},
		],
		"prop_pool_2x1": [
			{"id": "act2_barrier_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act2_Barrier_2x1.png", "overhang_px": 18.0, "tier": 2, "zones": ["asphalt"]},
			{"id": "act2_guardrail_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act2_Guardrail_2x1.png", "overhang_px": 18.0, "tier": 2, "zones": ["asphalt"]},
			{"id": "act2_ruinwall_2x1", "size": Vector2i(2, 1), "tex": "res://Art/Props/PROP_Act2_RuinWall_2x1.png", "overhang_px": 20.0, "tier": 2, "zones": ["sidewalk"]},
		],
		"prop_pool_1x2": [
			{"id": "act2_barrier_1x2", "size": Vector2i(1, 2), "tex": "res://Art/Props/PROP_Act2_Barrier_1x2.png", "overhang_px": 18.0, "tier": 2, "zones": ["asphalt"]},
			{"id": "act2_ruinwall_1x2", "size": Vector2i(1, 2), "tex": "res://Art/Props/PROP_Act2_RuinWall_1x2.png", "overhang_px": 20.0, "tier": 2, "zones": ["sidewalk"]},
		],
		"prop_tall_1x1": [
			{"id": "act2_lamp_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act2_Lamp_1x1.png", "overhang_px": 108.0, "tier": 3, "zones": ["sidewalk", "curb"]},
		],
		"prop_pool_1x1": [
			{"id": "act2_pillar_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act2_Pillar_1x1.png", "overhang_px": 16.0, "tier": 1, "zones": ["asphalt", "curb", "sidewalk"]},
			{"id": "act2_barrier_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act2_Barrier_1x1.png", "overhang_px": 16.0, "tier": 1, "zones": ["asphalt", "curb"]},
			{"id": "act2_cones_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act2_Cones_1x1.png", "overhang_px": 16.0, "tier": 1, "zones": ["asphalt"]},
			{"id": "act2_rubble_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act2_Rubble_1x1.png", "overhang_px": 16.0, "tier": 1, "zones": ["sidewalk", "curb"]},
			{"id": "act2_ebox_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act2_EBox_1x1.png", "overhang_px": 18.0, "tier": 2, "zones": ["sidewalk"]},
		],
		"prop_landmark_1x1": {"id": "act2_sign_1x1", "size": Vector2i(1, 1), "tex": "res://Art/Props/PROP_Act2_Sign_1x1.png", "overhang_px": 24.0, "tier": 4, "zones": ["sidewalk", "curb"]},
		"rim_assets": {
			"pier": "res://Art/Props/Rim/RIM_Act2_Pier.png",
			"underpass_hole": "res://Art/Props/Rim/RIM_Act2_UnderpassHole.png",
			"ramp_diag_a": "res://Art/Props/Rim/RIM_Act2_Ramp_A.png",
			"ramp_diag_b": "res://Art/Props/Rim/RIM_Act2_Ramp_B.png",
			"rooftop_a": "res://Art/Props/Rim/RIM_Act2_Rooftop_A.png",
			"rooftop_b": "res://Art/Props/Rim/RIM_Act2_Rooftop_B.png",
			"lower_canopy_a": "res://Art/Props/Rim/RIM_Act2_Canopy_A.png",
			"lower_canopy_b": "res://Art/Props/Rim/RIM_Act2_Canopy_B.png",
		},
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

static func get_act_preset(act_id: int) -> Dictionary:
	var clamped_id: int = clampi(act_id, 1, 4)
	return ACT_PRESETS.get(clamped_id, ACT_PRESETS[1])

static func hash_01(ix: int, iy: int, salt: int) -> float:
	var h: int = (ix * 374761393) ^ (iy * 668265263) ^ (salt * 1442695041)
	h = (h ^ (h >> 13)) * 1274126177
	h = h ^ (h >> 16)
	var masked: int = h & 0x7fffffff
	return float(masked) / 2147483647.0


static func value_noise_2d(x: float, y: float, salt: int) -> float:
	var ix: int = int(floor(x))
	var iy: int = int(floor(y))
	var fx: float = x - float(ix)
	var fy: float = y - float(iy)
	var ux: float = fx * fx * (3.0 - 2.0 * fx)
	var uy: float = fy * fy * (3.0 - 2.0 * fy)
	var a: float = hash_01(ix, iy, salt)
	var b: float = hash_01(ix + 1, iy, salt)
	var c: float = hash_01(ix, iy + 1, salt)
	var d: float = hash_01(ix + 1, iy + 1, salt)
	return lerpf(lerpf(a, b, ux), lerpf(c, d, ux), uy)


static func fbm_value_2d(x: float, y: float, salt: int) -> float:
	var v: float = 0.0
	v += 0.68 * value_noise_2d(x, y, salt)
	v += 0.32 * value_noise_2d(x * 2.05 + 11.3, y * 2.05 + 7.1, salt ^ 0x4F1BBCDC)
	return v

static func sorted_cell_keys(cell_set: Dictionary) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for k: Variant in cell_set.keys():
		out.append(k as Vector2i)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)
	return out

static func pick_track_dir(
	spawn_cell: Vector2i,
	trail_dir: Vector2i,
	floor_set: Dictionary,
	obstacle_set: Dictionary
) -> Vector2i:
	if trail_dir != Vector2i.ZERO:
		return trail_dir
	for d: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
		var n: Vector2i = spawn_cell + d
		if is_walkable_floor(n, floor_set, obstacle_set):
			return d
	return Vector2i.RIGHT


static func build_cell_set(cells: Array) -> Dictionary:
	var result: Dictionary = {}
	for raw: Variant in cells:
		result[raw as Vector2i] = true
	return result


static func is_walkable_floor(c: Vector2i, floor_set: Dictionary, obstacle_set: Dictionary) -> bool:
	return floor_set.has(c) and not obstacle_set.has(c)


## footprint 中任一格或其四邻域命中 target_set 即返回 true（道具防相邻与贴花去重共用）。
static func has_adjacent_in_set(footprint: Array[Vector2i], target_set: Dictionary) -> bool:
	for c: Vector2i in footprint:
		if target_set.has(c):
			return true
		for d: Vector2i in CARDINAL_DIRS:
			if target_set.has(c + d):
				return true
	return false
