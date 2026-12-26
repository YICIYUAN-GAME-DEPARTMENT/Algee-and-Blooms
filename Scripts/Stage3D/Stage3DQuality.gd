class_name Stage3DQuality
extends RefCounted
## ============================================================================
## Stage3DQuality — V3 三档画质分级与轻薄本 HiDPI 3D 内部分辨率钳制
## ----------------------------------------------------------------------------
## 职责：
##   · 集中定义省电 / 标准 / 精致三档渲染参数（单一真源）；
##   · 按窗口实际高度计算主视口 scaling_3d_scale（仅缩放 3D，2D HUD 保持原生锐利）；
##   · 统一配置主方向光的单级正交阴影（禁 CSM 多级级联）。
## 不负责：
##   · 设置持久化或 UI 控件绑定（由 SettingsManager / SettingsOverlay 负责）；
##   · 玩法规则或场景组装。
## 对外入口：get_preset_config / compute_3d_scale / apply_viewport_scaling / apply_sun_quality
## ============================================================================

const QUALITY_POWER_SAVE := 0
const QUALITY_STANDARD := 1
const QUALITY_HIGH := 2

const PRESET_LABELS: Array[String] = [
	"省电（轻薄本续航）",
	"标准（推荐）",
	"精致",
]

const PRESET_CONFIGS: Dictionary = {
	QUALITY_POWER_SAVE: {
		"name": "省电",
		"max_3d_height": 900,
		"realtime_shadows": false,
		"shadow_size": 0,
		"shadow_blur": 0.0,
		"msaa": Viewport.MSAA_DISABLED,
		"screen_space_aa": Viewport.SCREEN_SPACE_AA_DISABLED,
		"particle_scale": 0.5,
		"enable_mist_scroll": false,
	},
	QUALITY_STANDARD: {
		"name": "标准",
		"max_3d_height": 1080,
		"realtime_shadows": true,
		"shadow_size": 2048,
		"shadow_blur": 0.60,
		"msaa": Viewport.MSAA_DISABLED,
		"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
		"particle_scale": 1.0,
		"enable_mist_scroll": true,
	},
	QUALITY_HIGH: {
		"name": "精致",
		"max_3d_height": 1440,
		"realtime_shadows": true,
		"shadow_size": 2048,
		"shadow_blur": 0.70,
		"msaa": Viewport.MSAA_2X,
		"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
		"particle_scale": 1.0,
		"enable_mist_scroll": true,
	},
}


## 获取指定档位的只读配置字典；越界自动钳制到 0..2。
static func get_preset_config(preset: int) -> Dictionary:
	var clamped: int = clampi(preset, QUALITY_POWER_SAVE, QUALITY_HIGH)
	return (PRESET_CONFIGS[clamped] as Dictionary).duplicate()


## 计算 3D 内部缩放比：窗口高度超过档位上限时按比例下采样，下限 0.5，上限 1.0。
static func compute_3d_scale(window_height_px: int, preset: int) -> float:
	if window_height_px <= 0:
		return 1.0
	var cfg: Dictionary = get_preset_config(preset)
	var max_h: int = int(cfg["max_3d_height"])
	if window_height_px <= max_h:
		return 1.0
	return clampf(float(max_h) / float(window_height_px), 0.5, 1.0)


## 对主视口应用 HiDPI 3D 内部分辨率钳制与抗锯齿策略；headless 下直接返回理论 scale。
static func apply_viewport_scaling(vp: Viewport, preset: int) -> float:
	if vp == null:
		return 1.0
	var win_h: int = int(roundf(vp.get_visible_rect().size.y))
	if DisplayServer.get_name() != "headless":
		var win_size: Vector2i = DisplayServer.window_get_size()
		if win_size.y > 0:
			win_h = win_size.y
	var scale: float = compute_3d_scale(win_h, preset)
	if DisplayServer.get_name() == "headless":
		return scale
	var cfg: Dictionary = get_preset_config(preset)
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	vp.scaling_3d_scale = scale
	vp.msaa_3d = int(cfg["msaa"]) as Viewport.MSAA
	vp.screen_space_aa = int(cfg["screen_space_aa"]) as Viewport.ScreenSpaceAA
	return scale


## 应用主方向光阴影质量：单级正交 2048 + Soft Low 滤波（供 MToon Shader 阈值再锐化去波浪锯齿）。
static func apply_sun_quality(sun: DirectionalLight3D, preset: int) -> void:
	if sun == null:
		return
	var cfg: Dictionary = get_preset_config(preset)
	var use_shadows: bool = bool(cfg["realtime_shadows"])
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.shadow_enabled = use_shadows
	sun.shadow_blur = float(cfg["shadow_blur"])
	sun.shadow_bias = 0.05
	sun.shadow_normal_bias = 2.4
	if DisplayServer.get_name() == "headless":
		return
	RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	if use_shadows:
		var shadow_size: int = int(cfg["shadow_size"])
		if shadow_size > 0:
			RenderingServer.directional_shadow_atlas_set_size(shadow_size, true)
