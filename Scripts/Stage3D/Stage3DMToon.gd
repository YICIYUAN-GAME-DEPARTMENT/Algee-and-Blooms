class_name Stage3DMToon
extends RefCounted
## ============================================================================
## Stage3DMToon — 真 MToon V3 材质工厂（基于 addons/Godot-MToon-Shader 管线）
## ----------------------------------------------------------------------------
## 职责：
##   · 统一构造 mtoon_v3.gdshader + next_pass mtoon_outline_v3.gdshader 材质对；
##   · 保证主表面与描边 pass 的摇曳参数、Dither 淡出、UV2 法线、描边粗细严格同源；
##   · 集中管理 4 幕冷暖阴影色板（_ShadeColor）与描边线宽阶梯（希望管道 > 障碍/花 > 嫩芽）。
## 不负责：
##   · 网格生成或玩法逻辑。
## 对外入口：make_material / set_sway / set_base_color / set_shade_tint / set_surface_textures / shade_color_from_tint / make_outline_pass
## ============================================================================

const MTOON_SURFACE_SHADER := preload("res://Resources/Shaders/V3/mtoon_v3.gdshader")
const MTOON_OUTLINE_SHADER := preload("res://Resources/Shaders/V3/mtoon_outline_v3.gdshader")

## 线宽阶梯（ScreenCoordinates 模式，1080p 下约 3.5px ~ 6.5px 醒目绘本硬描边）
const OUTLINE_PIPE := 1.08
const OUTLINE_TERRAIN := 0.94
const OUTLINE_PROP := 0.90
const OUTLINE_FLORA := 0.82
const OUTLINE_SUBTLE := 0.62


## 由分幕暗部偏色 tint 转换为适合乘在顶点色上的 MToon _ShadeColor（干净冷暖影、绝不发黑）。
static func shade_color_from_tint(shadow_tint: Color) -> Color:
	return Color(
		clampf(shadow_tint.r * 1.45 + 0.34, 0.38, 0.76),
		clampf(shadow_tint.g * 1.45 + 0.34, 0.38, 0.76),
		clampf(shadow_tint.b * 1.45 + 0.36, 0.40, 0.78),
		1.0
	)


## 构造真 MToon V3 材质（含可选同源 Screen-Space 硬描边 next_pass）。
static func make_material(cfg: Dictionary = {}) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = MTOON_SURFACE_SHADER

	var base_col: Color = cfg.get("color", Color.WHITE)
	var shadow_tint: Color = cfg.get("shadow_tint", Color("#1F2D3A"))
	var shade_col: Color = cfg.get("shade_color", shade_color_from_tint(shadow_tint))
	var outline_width: float = float(cfg.get("outline_width", OUTLINE_PROP))
	var outline_mode: float = float(cfg.get("outline_mode", 2.0))
	var outline_col: Color = cfg.get("outline_color", Color("#1A2220"))
	var outline_color_mode: float = float(cfg.get("outline_color_mode", 1.0))
	var outline_mix: float = float(cfg.get("outline_mix", 0.20))
	var use_uv2: bool = bool(cfg.get("use_uv2_normal", true))
	var use_vcol: bool = bool(cfg.get("use_vertex_color", true))
	var use_dither: bool = bool(cfg.get("use_dither", true))
	var recv_shadow: float = float(cfg.get("receive_shadow_rate", 1.0))
	var shading_grade_rate: float = float(cfg.get("shading_grade_rate", 0.45))
	var toony: float = float(cfg.get("shade_toony", 0.96))
	var shift: float = float(cfg.get("shade_shift", 0.02))
	var rim_col: Color = cfg.get("rim_color", Color(0.0, 0.0, 0.0, 1.0))
	var rim_power: float = float(cfg.get("rim_power", 3.2))
	var rim_mix: float = float(cfg.get("rim_mix", 0.6))
	var sway_amp: float = float(cfg.get("sway_amp", 0.0))
	var sway_speed: float = float(cfg.get("sway_speed", 1.6))
	var reduced_motion: bool = bool(cfg.get("reduced_motion", false))

	mat.set_shader_parameter("_Color", base_col)
	mat.set_shader_parameter("_ShadeColor", shade_col)
	mat.set_shader_parameter("_ShadeToony", toony)
	mat.set_shader_parameter("_ShadeShift", shift)
	mat.set_shader_parameter("_ReceiveShadowRate", recv_shadow)
	mat.set_shader_parameter("_ShadingGradeRate", shading_grade_rate)
	if cfg.has("shading_grade_tex") and cfg["shading_grade_tex"] != null:
		mat.set_shader_parameter("_ShadingGradeTexture", cfg["shading_grade_tex"])
	if cfg.has("main_tex") and cfg["main_tex"] != null:
		mat.set_shader_parameter("_MainTex", cfg["main_tex"])
	if cfg.has("main_tex_st"):
		mat.set_shader_parameter("_MainTex_ST", cfg["main_tex_st"])
	if cfg.has("shade_tex") and cfg["shade_tex"] != null:
		mat.set_shader_parameter("_ShadeTexture", cfg["shade_tex"])
	if cfg.has("matcap_tex") and cfg["matcap_tex"] != null:
		mat.set_shader_parameter("_SphereAdd", cfg["matcap_tex"])
		mat.set_shader_parameter("_MatcapColor", cfg.get("matcap_color", Color(0.22, 0.32, 0.35, 1.0)))
	elif cfg.has("matcap_color"):
		mat.set_shader_parameter("_MatcapColor", cfg["matcap_color"])
	mat.set_shader_parameter("_RimColor", rim_col)
	mat.set_shader_parameter("_RimFresnelPower", rim_power)
	mat.set_shader_parameter("_RimLightingMix", rim_mix)
	mat.set_shader_parameter("_UseVertexColor", use_vcol)
	mat.set_shader_parameter("_UseDitherFade", use_dither)
	mat.set_shader_parameter("_UseUv2OutlineNormal", use_uv2)
	mat.set_shader_parameter("_SwayAmp", sway_amp)
	mat.set_shader_parameter("_SwaySpeed", sway_speed)
	mat.set_shader_parameter("_ReducedMotion", 1.0 if reduced_motion else 0.0)
	mat.set_shader_parameter("_OutlineWidthMode", outline_mode if outline_width > 0.001 else 0.0)
	mat.set_shader_parameter("_OutlineWidth", maxf(outline_width, 0.01))
	mat.set_shader_parameter("_OutlineColorMode", outline_color_mode)
	mat.set_shader_parameter("_OutlineColor", outline_col)
	mat.set_shader_parameter("_OutlineLightingMix", outline_mix)

	if outline_width > 0.001 and outline_mode >= 0.5:
		var out_mat := mat.duplicate() as ShaderMaterial
		out_mat.shader = MTOON_OUTLINE_SHADER
		out_mat.next_pass = null
		mat.next_pass = out_mat

	return mat


## 同步更新主表面与描边 pass 的摇曳参数（保证二者 100% 锁定零穿模）。
static func set_sway(mat: ShaderMaterial, amp: float, speed: float, reduced_motion: bool) -> void:
	if mat == null:
		return
	var rm := 1.0 if reduced_motion else 0.0
	mat.set_shader_parameter("_SwayAmp", amp)
	mat.set_shader_parameter("_SwaySpeed", speed)
	mat.set_shader_parameter("_ReducedMotion", rm)
	var np := mat.next_pass as ShaderMaterial
	if np != null:
		np.set_shader_parameter("_SwayAmp", amp)
		np.set_shader_parameter("_SwaySpeed", speed)
		np.set_shader_parameter("_ReducedMotion", rm)


static func set_reduced_motion(mat: ShaderMaterial, reduced_motion: bool) -> void:
	if mat == null:
		return
	var rm := 1.0 if reduced_motion else 0.0
	mat.set_shader_parameter("_ReducedMotion", rm)
	var np := mat.next_pass as ShaderMaterial
	if np != null:
		np.set_shader_parameter("_ReducedMotion", rm)


static func set_base_color(mat: ShaderMaterial, col: Color) -> void:
	if mat == null:
		return
	mat.set_shader_parameter("_Color", col)
	var np := mat.next_pass as ShaderMaterial
	if np != null:
		np.set_shader_parameter("_Color", col)


static func set_shade_tint(mat: ShaderMaterial, shadow_tint: Color) -> void:
	if mat == null:
		return
	var sc := shade_color_from_tint(shadow_tint)
	mat.set_shader_parameter("_ShadeColor", sc)
	var np := mat.next_pass as ShaderMaterial
	if np != null:
		np.set_shader_parameter("_ShadeColor", sc)


## 热切换 MToon 主纹理 / 阴影纹理 / 水彩玻璃 MatCap 槽位（传 null 则自动清空回退纯色）。
static func set_surface_textures(
	mat: ShaderMaterial,
	main_tex: Texture2D,
	shade_tex: Texture2D = null,
	matcap_tex: Texture2D = null,
	matcap_color: Color = Color(0.0, 0.0, 0.0, 1.0)
) -> void:
	if mat == null:
		return
	mat.set_shader_parameter("_MainTex", main_tex)
	mat.set_shader_parameter("_ShadeTexture", shade_tex if shade_tex != null else main_tex)
	mat.set_shader_parameter("_SphereAdd", matcap_tex)
	mat.set_shader_parameter("_MatcapColor", matcap_color if matcap_tex != null else Color(0.0, 0.0, 0.0, 1.0))
	var np := mat.next_pass as ShaderMaterial
	if np != null:
		np.set_shader_parameter("_MainTex", main_tex)


## 构造独立的真 MToon Screen-Space 描边 pass（供地形壳体 / 3D 管道挂作 next_pass）。
static func make_outline_pass(cfg: Dictionary = {}) -> ShaderMaterial:
	var out_mat := ShaderMaterial.new()
	out_mat.shader = MTOON_OUTLINE_SHADER
	out_mat.set_shader_parameter("_OutlineWidthMode", float(cfg.get("outline_mode", 2.0)))
	out_mat.set_shader_parameter("_OutlineWidth", float(cfg.get("outline_width", OUTLINE_TERRAIN)))
	out_mat.set_shader_parameter("_OutlineColorMode", float(cfg.get("outline_color_mode", 0.0)))
	out_mat.set_shader_parameter("_OutlineColor", cfg.get("outline_color", Color("#1A2220")))
	out_mat.set_shader_parameter("_OutlineLightingMix", float(cfg.get("outline_mix", 0.15)))
	out_mat.set_shader_parameter("_UseUv2OutlineNormal", bool(cfg.get("use_uv2_normal", true)))
	out_mat.set_shader_parameter("_UseDitherFade", false)
	out_mat.set_shader_parameter("_UseVertexColor", false)
	return out_mat
