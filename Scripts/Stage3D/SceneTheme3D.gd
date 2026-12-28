class_name SceneTheme3D
extends RefCounted
## ============================================================================
## SceneTheme3D — V3 Phase 4 四幕 × 八子场景数据驱动配置与随机拓扑智能匹配
## ----------------------------------------------------------------------------
## 职责：
##   · 集中定义 8 个子场景（1A/1B/2A/2B/3A/3B/4A/4B）的底座类型（carved_basin / elevated_span）、
##     视觉色板、水/路/光柱开关、三原语退化倾向、洞底/巨构规格与水彩贴图槽路径；
##   · 结合 (act_id, explicit_theme, topology_kind, seed_salt, tier, is_generated) 确定性解析子场景；
##   · 为所有 Stage3D 模块提供统一主题字典，消除分散的 act_id 硬编码。
## 不负责：
##   · 任何网格生成、材质实例化或玩法规则判定。
## 对外入口：ALL_THEME_IDS / default_theme_for_act / is_valid_theme / resolve_theme_id / get_theme
## ============================================================================

const THEME_FOREST_GLADE := "forest_glade"
const THEME_FOREST_CREEK := "forest_creek"
const THEME_OVERPASS_DECK := "overpass_deck"
const THEME_CITY_STREET := "city_street"
const THEME_SUNKEN_METRO := "sunken_metro"
const THEME_GLASS_CONSERVATORY := "glass_conservatory"
const THEME_ARCHIVE_HALL := "archive_hall"
const THEME_CORE_SANCTUARY := "core_sanctuary"

const ALL_THEME_IDS: Array[String] = [
	THEME_FOREST_GLADE,
	THEME_FOREST_CREEK,
	THEME_OVERPASS_DECK,
	THEME_CITY_STREET,
	THEME_SUNKEN_METRO,
	THEME_GLASS_CONSERVATORY,
	THEME_ARCHIVE_HALL,
	THEME_CORE_SANCTUARY,
]

const TEX_TERRAIN_ACT1 := "res://Art3D/Textures/TEX_Terrain_Act1_Forest.png"
const TEX_TERRAIN_ACT2 := "res://Art3D/Textures/TEX_Terrain_Act2_Urban.png"
const TEX_TERRAIN_ACT3 := "res://Art3D/Textures/TEX_Terrain_Act3_Metro.png"
const TEX_TERRAIN_ACT4 := "res://Art3D/Textures/TEX_Terrain_Act4_Archive.png"
const TEX_ROAD_ASPHALT := "res://Art3D/Textures/TEX_Road_Asphalt.png"
const TEX_BRUSH_MOSS := "res://Art3D/Textures/TEX_Brush_MossRock.png"
const TEX_BRUSH_CONCRETE := "res://Art3D/Textures/TEX_Brush_Concrete.png"
const TEX_BRUSH_METAL := "res://Art3D/Textures/TEX_Brush_RustMetal.png"
const TEX_BRUSH_ARCHIVE := "res://Art3D/Textures/TEX_Brush_CleanPanel.png"
const TEX_BRUSH_PETAL := "res://Art3D/Textures/TEX_Brush_Petal.png"
const TEX_MATCAP_GLASS := "res://Art3D/Textures/TEX_MatCap_WatercolorGlass.png"


static func default_theme_for_act(act_id: int) -> String:
	match clampi(act_id, 1, 4):
		2:
			return THEME_OVERPASS_DECK
		3:
			return THEME_SUNKEN_METRO
		4:
			return THEME_ARCHIVE_HALL
		_:
			return THEME_FOREST_GLADE


static func is_valid_theme(theme_id: String) -> bool:
	return theme_id in ALL_THEME_IDS


static func extract_topology_kind(template_id: String, tags: Array) -> String:
	const KNOWN := ["ring_island", "twin_chamber", "pocket_corridor", "cluster_pillar"]
	var tid := template_id.strip_edges().to_lower()
	if tid in KNOWN:
		return tid
	for raw_tag: Variant in tags:
		var t := str(raw_tag).strip_edges().to_lower()
		if t in KNOWN:
			return t
	return ""


## 确定性解析当前关卡应使用的 8 子场景 ID：
##   1. 显式 scene_theme 合法时优先采用；
##   2. 手工关且未传拓扑时走各幕默认子场景（保持既有手工关基线稳定）；
##   3. 随机关结合 (act_id, topology_kind, tier, seed_salt) 自动选择最契合的现实地形子场景。
static func resolve_theme_id(
	act_id: int,
	explicit_theme: String = "",
	topology_kind: String = "",
	seed_salt: int = 1,
	tier: String = "",
	is_generated: bool = false
) -> String:
	var clean_explicit := explicit_theme.strip_edges().to_lower()
	if is_valid_theme(clean_explicit):
		return clean_explicit

	var act := clampi(act_id, 1, 4)
	var topo := topology_kind.strip_edges().to_lower()
	if not is_generated and topo.is_empty():
		return default_theme_for_act(act)

	var r := DecorPreset.hash_01(act * 31 + seed_salt, seed_salt ^ 0x5EED4A, seed_salt ^ 0x41B2)
	match act:
		1:
			if topo == "twin_chamber" or r < 0.36:
				return THEME_FOREST_CREEK
			return THEME_FOREST_GLADE
		2:
			if topo == "ring_island" or topo == "twin_chamber":
				return THEME_OVERPASS_DECK
			if topo == "cluster_pillar" or topo == "pocket_corridor":
				return THEME_CITY_STREET
			return THEME_OVERPASS_DECK if r < 0.52 else THEME_CITY_STREET
		3:
			if topo == "cluster_pillar" or topo == "twin_chamber":
				return THEME_GLASS_CONSERVATORY if r < 0.72 else THEME_SUNKEN_METRO
			if topo == "ring_island" or topo == "pocket_corridor":
				return THEME_SUNKEN_METRO if r < 0.72 else THEME_GLASS_CONSERVATORY
			return THEME_SUNKEN_METRO if r < 0.50 else THEME_GLASS_CONSERVATORY
		4:
			if tier.strip_edges().to_lower() == "expert" or topo == "ring_island":
				return THEME_CORE_SANCTUARY
			return THEME_ARCHIVE_HALL
		_:
			return THEME_FOREST_GLADE


static func get_theme(theme_id: String, fallback_act_id: int = 1) -> Dictionary:
	var resolved := theme_id if is_valid_theme(theme_id) else default_theme_for_act(fallback_act_id)
	match resolved:
		THEME_FOREST_CREEK:
			return {
				"id": THEME_FOREST_CREEK,
				"act_id": 1,
				"base_type": "carved_basin",
				"perspective": "recessed",
				"shadow_tint": Color("#24332C"),
				"floor_color": Color(0.64, 0.70, 0.59),
				"wall_color": Color(0.42, 0.49, 0.40),
				"bg_color": Color(0.09, 0.135, 0.125),
				"sun_color": Color(0.99, 0.97, 0.89),
				"has_road": false,
				"road_style": "",
				"has_water": true,
				"water_style": "creek",
				"has_shafts": true,
				"pit_style": "creek_basin",
				"center_primitive": "void",
				"allow_secondary_primitive": true,
				"massing_height": 0.68,
				"massing_color": Color("#4B5B47"),
				"massing_wall_color": Color("#3A4738"),
				"outer_top_color": Color("#2E4A36"),
				"outer_fg_color": Color("#3D5940"),
				"outer_wall_color": Color("#3F4A3B"),
				"albedo_tex_path": TEX_TERRAIN_ACT1,
				"road_albedo_tex_path": "",
				"prop_brush_tex_path": TEX_BRUSH_MOSS,
				"matcap_tex_path": "",
				"matcap_color": Color(0.0, 0.0, 0.0, 1.0),
			}
		THEME_OVERPASS_DECK:
			return {
				"id": THEME_OVERPASS_DECK,
				"act_id": 2,
				"base_type": "elevated_span",
				"perspective": "elevated",
				"shadow_tint": Color("#1F2D3A"),
				"floor_color": Color(0.71, 0.72, 0.73),
				"wall_color": Color(0.47, 0.50, 0.53),
				"bg_color": Color(0.11, 0.145, 0.175),
				"sun_color": Color(1.0, 0.95, 0.84),
				"has_road": true,
				"road_style": "overpass",
				"has_water": false,
				"water_style": "",
				"has_shafts": false,
				"pit_style": "abyss_fracture",
				"center_primitive": "void",
				"allow_secondary_primitive": true,
				"massing_height": 0.58,
				"massing_color": Color("#5B6063"),
				"massing_wall_color": Color("#44494D"),
				"outer_top_color": Color("#36454F"),
				"outer_fg_color": Color("#36454F"),
				"outer_wall_color": Color("#475053"),
				"albedo_tex_path": TEX_TERRAIN_ACT2,
				"road_albedo_tex_path": TEX_ROAD_ASPHALT,
				"prop_brush_tex_path": TEX_BRUSH_CONCRETE,
				"matcap_tex_path": "",
				"matcap_color": Color(0.0, 0.0, 0.0, 1.0),
			}
		THEME_CITY_STREET:
			return {
				"id": THEME_CITY_STREET,
				"act_id": 2,
				"base_type": "carved_basin",
				"perspective": "recessed",
				"shadow_tint": Color("#242E38"),
				"floor_color": Color(0.73, 0.72, 0.69),
				"wall_color": Color(0.51, 0.48, 0.45),
				"bg_color": Color(0.13, 0.145, 0.16),
				"sun_color": Color(1.0, 0.96, 0.86),
				"has_road": true,
				"road_style": "city_street",
				"has_water": false,
				"water_style": "",
				"has_shafts": false,
				"pit_style": "utility_pit",
				"center_primitive": "massing",
				"allow_secondary_primitive": true,
				"massing_height": 0.60,
				"massing_color": Color("#556A4C"),
				"massing_wall_color": Color("#7D5246"),
				"outer_top_color": Color("#5B5752"),
				"outer_fg_color": Color("#6A665F"),
				"outer_wall_color": Color("#514A44"),
				"albedo_tex_path": TEX_TERRAIN_ACT2,
				"road_albedo_tex_path": TEX_ROAD_ASPHALT,
				"prop_brush_tex_path": TEX_BRUSH_CONCRETE,
				"matcap_tex_path": "",
				"matcap_color": Color(0.0, 0.0, 0.0, 1.0),
			}
		THEME_SUNKEN_METRO:
			return {
				"id": THEME_SUNKEN_METRO,
				"act_id": 3,
				"base_type": "carved_basin",
				"perspective": "recessed",
				"shadow_tint": Color("#1B2D36"),
				"floor_color": Color(0.63, 0.69, 0.71),
				"wall_color": Color(0.39, 0.46, 0.50),
				"bg_color": Color(0.085, 0.125, 0.155),
				"sun_color": Color(0.92, 0.97, 1.0),
				"has_road": false,
				"road_style": "",
				"has_water": true,
				"water_style": "metro",
				"has_shafts": true,
				"pit_style": "metro_rails",
				"center_primitive": "void",
				"allow_secondary_primitive": true,
				"massing_height": 0.74,
				"massing_color": Color("#495961"),
				"massing_wall_color": Color("#38474E"),
				"outer_top_color": Color("#3E4B52"),
				"outer_fg_color": Color("#46555C"),
				"outer_wall_color": Color("#3F4E54"),
				"albedo_tex_path": TEX_TERRAIN_ACT3,
				"road_albedo_tex_path": "",
				"prop_brush_tex_path": TEX_BRUSH_METAL,
				"matcap_tex_path": TEX_MATCAP_GLASS,
				"matcap_color": Color(0.14, 0.22, 0.25, 1.0),
			}
		THEME_GLASS_CONSERVATORY:
			return {
				"id": THEME_GLASS_CONSERVATORY,
				"act_id": 3,
				"base_type": "carved_basin",
				"perspective": "recessed",
				"shadow_tint": Color("#1E3331"),
				"floor_color": Color(0.67, 0.70, 0.66),
				"wall_color": Color(0.36, 0.48, 0.44),
				"bg_color": Color(0.095, 0.145, 0.14),
				"sun_color": Color(0.96, 0.99, 0.95),
				"has_road": false,
				"road_style": "",
				"has_water": true,
				"water_style": "irrigation",
				"has_shafts": true,
				"pit_style": "irrigation_basin",
				"center_primitive": "massing",
				"allow_secondary_primitive": true,
				"massing_height": 0.64,
				"massing_color": Color("#435E45"),
				"massing_wall_color": Color("#755046"),
				"outer_top_color": Color("#2E483E"),
				"outer_fg_color": Color("#445D4E"),
				"outer_wall_color": Color("#324A42"),
				"albedo_tex_path": TEX_TERRAIN_ACT3,
				"road_albedo_tex_path": "",
				"prop_brush_tex_path": TEX_BRUSH_METAL,
				"matcap_tex_path": TEX_MATCAP_GLASS,
				"matcap_color": Color(0.22, 0.34, 0.32, 1.0),
			}
		THEME_ARCHIVE_HALL:
			return {
				"id": THEME_ARCHIVE_HALL,
				"act_id": 4,
				"base_type": "carved_basin",
				"perspective": "recessed",
				"shadow_tint": Color("#242E38"),
				"floor_color": Color(0.76, 0.79, 0.78),
				"wall_color": Color(0.55, 0.60, 0.62),
				"bg_color": Color(0.125, 0.155, 0.175),
				"sun_color": Color(0.98, 0.99, 1.0),
				"has_road": false,
				"road_style": "",
				"has_water": false,
				"water_style": "",
				"has_shafts": false,
				"pit_style": "cable_trench",
				"center_primitive": "massing",
				"allow_secondary_primitive": true,
				"massing_height": 0.72,
				"massing_color": Color("#7A878A"),
				"massing_wall_color": Color("#5C676C"),
				"outer_top_color": Color("#6D777A"),
				"outer_fg_color": Color("#646E71"),
				"outer_wall_color": Color("#5D666A"),
				"albedo_tex_path": TEX_TERRAIN_ACT4,
				"road_albedo_tex_path": "",
				"prop_brush_tex_path": TEX_BRUSH_ARCHIVE,
				"matcap_tex_path": TEX_MATCAP_GLASS,
				"matcap_color": Color(0.20, 0.30, 0.34, 1.0),
			}
		THEME_CORE_SANCTUARY:
			return {
				"id": THEME_CORE_SANCTUARY,
				"act_id": 4,
				"base_type": "elevated_span",
				"perspective": "elevated",
				"shadow_tint": Color("#1D2C3A"),
				"floor_color": Color(0.80, 0.83, 0.83),
				"wall_color": Color(0.62, 0.68, 0.71),
				"bg_color": Color(0.065, 0.105, 0.145),
				"sun_color": Color(0.95, 0.99, 1.0),
				"has_road": false,
				"road_style": "",
				"has_water": false,
				"water_style": "",
				"has_shafts": true,
				"pit_style": "cavern_stardust",
				"center_primitive": "void",
				"allow_secondary_primitive": true,
				"massing_height": 0.78,
				"massing_color": Color("#BAC6C9"),
				"massing_wall_color": Color("#7D8E95"),
				"outer_top_color": Color("#6B7C85"),
				"outer_fg_color": Color("#6B7C85"),
				"outer_wall_color": Color("#596B75"),
				"albedo_tex_path": TEX_TERRAIN_ACT4,
				"road_albedo_tex_path": "",
				"prop_brush_tex_path": TEX_BRUSH_ARCHIVE,
				"matcap_tex_path": TEX_MATCAP_GLASS,
				"matcap_color": Color(0.24, 0.38, 0.42, 1.0),
			}
		_:
			return {
				"id": THEME_FOREST_GLADE,
				"act_id": 1,
				"base_type": "carved_basin",
				"perspective": "recessed",
				"shadow_tint": Color("#2A3328"),
				"floor_color": Color(0.73, 0.76, 0.63),
				"wall_color": Color(0.47, 0.51, 0.40),
				"bg_color": Color(0.10, 0.14, 0.115),
				"sun_color": Color(1.0, 0.96, 0.86),
				"has_road": false,
				"road_style": "",
				"has_water": false,
				"water_style": "",
				"has_shafts": true,
				"pit_style": "root_hollow",
				"center_primitive": "massing",
				"allow_secondary_primitive": true,
				"massing_height": 0.62,
				"massing_color": Color("#435A3B"),
				"massing_wall_color": Color("#4B4232"),
				"outer_top_color": Color("#324E2D"),
				"outer_fg_color": Color("#425D3A"),
				"outer_wall_color": Color("#434E39"),
				"albedo_tex_path": TEX_TERRAIN_ACT1,
				"road_albedo_tex_path": "",
				"prop_brush_tex_path": TEX_BRUSH_MOSS,
				"matcap_tex_path": "",
				"matcap_color": Color(0.0, 0.0, 0.0, 1.0),
			}
