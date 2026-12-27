render_mode skip_vertex_transform, ambient_light_disabled;

// ============================================================================
// mtoon_v3_common.gdshaderinc — 基于 addons/Godot-MToon-Shader (MIT v3.4.0) 改造
// ----------------------------------------------------------------------------
// 完整保留原版 MToon 核心管线并兼容 inspector_mtoon.gd 面板参数名：
//   · _Color/_MainTex + _ShadeColor/_ShadeTexture 双色硬影（_ShadeToony / _ShadeShift）
//   · _ReceiveShadowRate/_ReceiveShadowTexture（屏蔽花朵自阴影黑斑，仍投射硬影）
//   · _ShadingGradeRate/_ShadingGradeTexture（AO 推进干净硬阴影带）
//   · _RimColor/_RimFresnelPower/_RimLift/_RimLightingMix + _SphereAdd MatCap + _Emission*
//   · _OutlineWidthMode(0=None/1=World/2=Screen)/_OutlineWidth/_OutlineColorMode/_OutlineColor
// 本项目 4 项扩展适配：
//   1. ambient_light_disabled 锁定 Forward+/Mobile/Compatibility 一致曝光；
//   2. _UseVertexColor + _UseDitherFade 支持 Blender 顶点色与 MultiMesh Dither 遮挡透视；
//   3. _UseUv2OutlineNormal 读取 UV2 八面体平滑法线，消除硬边超厚描边裂口；
//   4. 表面与 IS_OUTLINE 共享完全同源的 _SwayAmp/_SwaySpeed 顶点摇曳，根治描边穿模黑斑。
// ============================================================================

#ifdef IS_OUTLINE
const float isOutline = 1.0;
#else
const float isOutline = 0.0;
#endif

// ── 原版 Godot-MToon-Shader 标准参数（与 inspector_mtoon.gd 100% 对齐）──
uniform float _AlphaCutoutEnable : hint_range(0, 1, 1) = 0.0;
uniform float _Cutoff : hint_range(0, 1) = 0.5;
uniform vec4 _Color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform vec4 _ShadeColor : source_color = vec4(0.56, 0.64, 0.68, 1.0);
uniform sampler2D _MainTex : source_color, hint_default_white;
uniform vec4 _MainTex_ST = vec4(1.0, 1.0, 0.0, 0.0);
uniform sampler2D _ShadeTexture : source_color, hint_default_white;
uniform float _BumpScale : hint_range(-16, 16) = 1.0;
uniform sampler2D _BumpMap : hint_normal;
uniform sampler2D _ReceiveShadowTexture : hint_default_white;
uniform float _ReceiveShadowRate : hint_range(0.0, 1.0) = 1.0;
uniform sampler2D _ShadingGradeTexture : hint_default_white;
uniform float _ShadingGradeRate : hint_range(0.0, 1.0) = 0.55;
uniform float _ShadeShift : hint_range(-1.0, 1.0) = 0.02;
uniform float _ShadeToony : hint_range(0.0, 1.0) = 0.96;
uniform float _LightColorAttenuation : hint_range(0.0, 1.0) = 0.0;
uniform float _IndirectLightIntensity : hint_range(0.0, 1.0) = 0.15;
uniform sampler2D _RimTexture : source_color, hint_default_white;
uniform vec4 _RimColor : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float _RimLightingMix : hint_range(0.0, 1.0) = 0.5;
uniform float _RimFresnelPower : hint_range(0.0, 100.0) = 3.0;
uniform float _RimLift : hint_range(0.0, 1.0) = 0.0;
uniform vec4 _MatcapColor : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform sampler2D _SphereAdd : source_color, hint_default_black;
uniform vec4 _EmissionColor : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float _EmissionMultiplier = 1.0;
uniform sampler2D _EmissionMap : source_color, hint_default_white;
uniform float _OutlineWidthMode : hint_range(0, 2, 1) = 2.0;
uniform sampler2D _OutlineWidthTexture : hint_default_white;
uniform float _OutlineWidth : hint_range(0.01, 2.0) = 0.65;
uniform float _OutlineScaledMaxDistance : hint_range(1.0, 10.0) = 2.0;
uniform float _OutlineColorMode : hint_range(0, 1, 1) = 1.0;
uniform vec4 _OutlineColor : source_color = vec4(0.157, 0.188, 0.180, 1.0);
uniform float _OutlineLightingMix : hint_range(0.0, 1.0) = 0.35;
uniform sampler2D _UvAnimMaskTexture : hint_default_white;
uniform float _UvAnimScrollX = 0.0;
uniform float _UvAnimRotation = 0.0;
uniform float _UvAnimScrollY = 0.0;
uniform float _DebugMode : hint_range(0, 3, 1) = 0.0;
uniform float _MToonVersion = 33.0;

// ── 本项目 V3 扩展适配参数 ──
uniform bool _UseVertexColor = true;
uniform bool _UseDitherFade = true;
uniform bool _UseUv2OutlineNormal = true;
uniform float _SwayAmp : hint_range(0.0, 0.12) = 0.0;
uniform float _SwaySpeed : hint_range(0.0, 6.0) = 1.6;
uniform float _ReducedMotion : hint_range(0.0, 1.0) = 0.0;
uniform float _FadeAlpha : hint_range(0.0, 1.0) = 1.0;

const float PI_2 = 6.283185307180;
const float EPS_COL = 0.00001;

varying vec3 tspace0;
varying vec3 tspace1;
varying vec3 tspace2;
varying vec4 lit;
varying vec4 shade;
varying vec3 rim;
varying vec3 fragment_albedo_output;
varying vec2 mainUv;
varying vec3 viewNormal;

vec3 decode_oct_normal(vec2 e) {
	vec2 f = e * 2.0 - 1.0;
	vec3 n = vec3(f.x, f.y, 1.0 - abs(f.x) - abs(f.y));
	float t = clamp(-n.z, 0.0, 1.0);
	n.x += (n.x >= 0.0) ? -t : t;
	n.y += (n.y >= 0.0) ? -t : t;
	return normalize(n);
}

float bayer4x4(vec2 frag_xy) {
	int x = int(mod(frag_xy.x, 4.0));
	int y = int(mod(frag_xy.y, 4.0));
	int idx = x + y * 4;
	float m[16] = float[16](
		0.0, 8.0, 2.0, 10.0,
		12.0, 4.0, 14.0, 6.0,
		3.0, 11.0, 1.0, 9.0,
		15.0, 7.0, 13.0, 5.0
	);
	return (m[idx] + 0.5) / 16.0;
}

void vertex() {
	UV = UV * _MainTex_ST.xy + _MainTex_ST.zw;
	COLOR = COLOR;

	// 表面与描边严格共享同源轻风摇曳，彻底杜绝摇曳描边穿模
	vec3 local_pos = VERTEX;
	if (_SwayAmp > 0.0001 && _ReducedMotion < 0.5) {
		float h_fac = clamp(local_pos.y, 0.0, 1.0);
		float phase = MODEL_MATRIX[3].x * 1.3 + MODEL_MATRIX[3].z * 1.9;
		float wave = sin(TIME * _SwaySpeed + phase) * _SwayAmp * h_fac;
		local_pos.x += wave;
		local_pos.z += wave * 0.6;
	}

	if (isOutline == 1.0) {
		vec3 view_pos = (MODELVIEW_MATRIX * vec4(local_pos, 1.0)).xyz;
		if (_OutlineWidthMode < 0.5) {
			VERTEX = view_pos;
		} else {
			float outlineTex = textureLod(_OutlineWidthTexture, UV, 0.0).r;
			vec3 out_n = _UseUv2OutlineNormal ? decode_oct_normal(UV2) : NORMAL;
			if (_OutlineWidthMode < 1.5) {
				// WorldCoordinates 模式
				float nlen = max(length(mat3(transpose(MODEL_MATRIX)) * out_n), 0.001);
				vec3 outlineOffset = 0.025 * _OutlineWidth * outlineTex * (1.0 / nlen) * out_n;
				vec3 world_v = (MODELVIEW_MATRIX * vec4(local_pos + outlineOffset, 1.0)).xyz;
				VERTEX = vec3(world_v.xy, world_v.z - 0.006);
			} else {
				// 物体比例自适应硬描边（按世界单位随物体等比缩放，同时加屏幕像素安全上下限防大关断线/小关发胖）
				vec4 clipPos = PROJECTION_MATRIX * vec4(view_pos, 1.0);
				vec4 nearUpperRight = INV_PROJECTION_MATRIX * vec4(1.0, 1.0, 0.0, 1.0);
				float aspect = abs(nearUpperRight.y / max(abs(nearUpperRight.x), 0.0001));
				vec3 viewN = normalize(mat3(MODELVIEW_MATRIX) * out_n);
				vec3 clipN = mat3(PROJECTION_MATRIX) * viewN;
				vec2 projN = length(clipN.xy) > 0.0001 ? normalize(clipN.xy) : vec2(0.0);
				float inv_w = 1.0 / max(abs(clipPos.w), 1.0);
				float world_to_ndc = abs(PROJECTION_MATRIX[1][1]) * inv_w;
				float desired_ndc = 0.048 * _OutlineWidth * outlineTex * world_to_ndc;
				float min_ndc = 0.0032 * clamp(_OutlineWidth, 0.35, 1.25);
				float max_ndc = 0.0130;
				float ndc_w = clamp(desired_ndc, min_ndc, max_ndc) * max(abs(clipPos.w), 1.0);
				projN.x *= aspect;
				clipPos.xy += ndc_w * projN;
				vec4 pushed = INV_PROJECTION_MATRIX * clipPos;
				VERTEX = vec3(pushed.xy / max(abs(pushed.w), 0.0001), view_pos.z - 0.012);
			}
		}
	} else {
		VERTEX = (MODELVIEW_MATRIX * vec4(local_pos, 1.0)).xyz;
	}

	vec3 worldNormal = mat3(MODELVIEW_MATRIX) * NORMAL;
	vec3 worldTangent = mat3(MODELVIEW_MATRIX) * TANGENT;
	vec3 worldBitangent = mat3(MODELVIEW_MATRIX) * BINORMAL;
	tspace0 = vec3(worldTangent.x, worldBitangent.x, worldNormal.x);
	tspace1 = vec3(worldTangent.y, worldBitangent.y, worldNormal.y);
	tspace2 = vec3(worldTangent.z, worldBitangent.z, worldNormal.z);
}

vec3 UnpackScaleNormal(vec4 normalmap, float scale) {
	normalmap.xy = scale * (normalmap.xy * 2.0 - 1.0);
	normalmap.z = sqrt(max(0.0, 1.0 - dot(normalmap.xy, normalmap.xy)));
	return normalmap.xyz;
}

vec3 calculateLighting(
	vec2 uv,
	float dotNL,
	float lightAttenuation,
	vec4 shade_arg,
	vec4 lit_arg,
	vec3 lightColor,
	out vec3 col,
	out float lightIntensity
) {
	float shadingGrade = 1.0 - _ShadingGradeRate * (1.0 - texture(_ShadingGradeTexture, uv).r);
	lightIntensity = dotNL * 0.5 + 0.5;
	lightIntensity *= lightAttenuation;
	lightIntensity *= shadingGrade;
	lightIntensity = lightIntensity * 2.0 - 1.0;
	float maxIntensityThreshold = mix(1.0, _ShadeShift, _ShadeToony);
	float minIntensityThreshold = _ShadeShift;
	lightIntensity = clamp(
		(lightIntensity - minIntensityThreshold) / max(EPS_COL, (maxIntensityThreshold - minIntensityThreshold)),
		0.0,
		1.0
	);
	col = mix(shade_arg.rgb, lit_arg.rgb, lightIntensity);
	vec3 lighting = lightColor / 3.14159;
	lighting = mix(lighting, vec3(max(EPS_COL, max(lighting.x, max(lighting.y, lighting.z)))), _LightColorAttenuation);
	return lighting;
}

void fragment() {
	// 表面与描边同步执行屏幕空间 Bayer Dither 透视淡出
	float eff_alpha = _FadeAlpha * (_UseVertexColor ? COLOR.a : 1.0);
	if (_UseDitherFade && eff_alpha < 0.995 && eff_alpha < bayer4x4(FRAGCOORD.xy)) {
		discard;
	}

	bool _NORMALMAP = textureSize(_BumpMap, 0).x > 8;
	bool MTOON_OUTLINE_COLOR_FIXED = _OutlineColorMode < 0.5;
	bool MTOON_OUTLINE_COLOR_MIXED = _OutlineColorMode >= 0.5;

	mainUv = UV;
	float uvAnim = texture(_UvAnimMaskTexture, mainUv).r * TIME * (1.0 - _ReducedMotion);
	mainUv += vec2(_UvAnimScrollX, -_UvAnimScrollY) * uvAnim;
	float rotateRad = _UvAnimRotation * PI_2 * uvAnim;
	const vec2 rotatePivot = vec2(0.5, 0.5);
	mainUv = mat2(vec2(cos(rotateRad), sin(rotateRad)), vec2(-sin(rotateRad), cos(rotateRad))) * (mainUv - rotatePivot) + rotatePivot;

	vec4 mainTex = texture(_MainTex, mainUv);
	float alpha = _Color.a * mainTex.a;
	shade = texture(_ShadeTexture, mainUv) * _ShadeColor;
	lit = mainTex * _Color;
	if (_UseVertexColor) {
		lit.rgb *= COLOR.rgb;
		shade.rgb *= COLOR.rgb;
	}
	vec3 emission = texture(_EmissionMap, mainUv).rgb * _EmissionColor.rgb * _EmissionMultiplier;

	vec3 tangentNormal = vec3(0.0, 0.0, 1.0);
	if (_NORMALMAP) {
		tangentNormal = UnpackScaleNormal(texture(_BumpMap, mainUv), _BumpScale);
	}
	viewNormal = _NORMALMAP
		? vec3(dot(tspace0, tangentNormal), dot(tspace1, tangentNormal), dot(tspace2, tangentNormal))
		: vec3(tspace0.z, tspace1.z, tspace2.z);
	vec3 viewView = VIEW;
	viewNormal *= step(0.0, dot(viewView, viewNormal)) * 2.0 - 1.0;
	viewNormal *= mix(+1.0, -1.0, isOutline);
	viewNormal = normalize(viewNormal);

	fragment_albedo_output = max(lit.rgb, vec3(0.0001));

	// MToon Parametric Rim + MatCap
	rim = pow(clamp(1.0 - dot(viewNormal, viewView) + _RimLift, 0.0, 1.0), max(_RimFresnelPower, 0.001)) * _RimColor.rgb;
	vec3 viewCameraUp = vec3(0.0, 1.0, 0.0);
	vec3 viewViewUp = normalize(viewCameraUp - viewView * dot(viewView, viewCameraUp));
	vec3 viewViewRight = normalize(cross(viewView, viewViewUp));
	vec2 matcapUv = vec2(-dot(viewViewRight, viewNormal), -dot(viewViewUp, viewNormal)) * 0.5 + 0.5;
	vec3 matcapLighting = _MatcapColor.rgb * texture(_SphereAdd, matcapUv).rgb;
	rim = (rim + matcapLighting) * texture(_RimTexture, mainUv).rgb;

	emission += mix(rim * (1.0 - _RimLightingMix), vec3(0.0), isOutline);
	emission = mix(emission, vec3(0.0), isOutline);

	vec3 albedo = fragment_albedo_output;
	NORMAL = viewNormal;

	if (isOutline == 1.0) {
		if (MTOON_OUTLINE_COLOR_FIXED) {
			albedo = vec3(0.0);
			emission = _OutlineColor.rgb;
		} else if (MTOON_OUTLINE_COLOR_MIXED) {
			vec3 mixed_ink = mix(_OutlineColor.rgb, _OutlineColor.rgb * (lit.rgb * 0.55 + vec3(0.45)), _OutlineLightingMix);
			albedo = vec3(0.0);
			emission = mixed_ink;
		}
	}

	if (_DebugMode >= 1.0) {
		emission = vec3(0.0);
		albedo = vec3(0.0);
		if (_DebugMode == 1.0) {
			emission = ((mat3(INV_VIEW_MATRIX) * viewNormal * vec3(1.0, 1.0, -1.0)) * 0.5 + vec3(0.5));
		} else if (_DebugMode == 2.0) {
			albedo = vec3(1.0);
		}
	}

	ALBEDO = albedo;
	EMISSION = emission;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
	SPECULAR = 0.0;
	if (_AlphaCutoutEnable > 0.5 && alpha < _Cutoff) {
		discard;
	}
}

void light() {
	if (isOutline > 0.5) {
		DIFFUSE_LIGHT += vec3(0.0);
	} else {
		float dotNL = dot(normalize(viewNormal), LIGHT);
		float shadowMask = _ReceiveShadowRate * texture(_ReceiveShadowTexture, mainUv).r;
		float lightAttenuation = mix(1.0, clamp(ATTENUATION, 0.0, 1.0), shadowMask);
		vec3 col;
		float lightIntensity;
		vec3 lighting = calculateLighting(mainUv, dotNL, lightAttenuation, shade, lit, LIGHT_COLOR, col, lightIntensity);
		vec3 diffuse_output = col * lighting;
		if (_DebugMode == 2.0) {
			diffuse_output = vec3(lightIntensity);
		}
		DIFFUSE_LIGHT += diffuse_output / fragment_albedo_output;
		SPECULAR_LIGHT += rim * _RimLightingMix * lighting;
	}
}
