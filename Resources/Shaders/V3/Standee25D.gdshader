shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, ambient_light_disabled;

// V3 2.5D 纸艺希望立牌 & 连续程序化贴地管道着色器（Standee25D，对齐 addons/Godot-MToon-Shader 硬阴影公式）。
// - 投受分离：本体 cast_shadow=OFF，仅接收 3D 世界阴影（ALPHA_SCISSOR_THRESHOLD 保证三后端稳定收影）。
// - shape_mode:
//     0 = 阿吉光滑胶囊/头盔球面解析法线（支持 spritesheet 局部帧 UV）
//     1 = 查理 128×128 三面切角方盒法线图
//     2 = 终点蓝花光滑碗状/半球解析法线
//     3 = 散落花瓣微凸枕形解析法线
//     4 = 供氧管道连续程序化贴地条带（零贴图，UV.x=连续弧长，UV.y=横向，COLOR=水平法线 R + 总弧长）

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform sampler2D shape_normal_tex : filter_linear;
uniform int shape_mode : hint_range(0, 4) = 0;
uniform vec2 atlas_grid = vec2(1.0, 1.0);
uniform vec2 frame_coord = vec2(0.0, 0.0);
uniform vec4 shadow_tint : source_color = vec4(0.165, 0.200, 0.157, 1.0);
uniform vec4 sun_tint : source_color = vec4(1.02, 1.0, 0.96, 1.0);
uniform float shading_toony : hint_range(0.0, 0.995) = 0.92;
uniform float shading_shift : hint_range(-1.0, 1.0) = -0.12;
uniform vec4 cyan_glow_color : source_color = vec4(0.271, 0.847, 0.910, 1.0);
uniform vec4 urgent_color : source_color = vec4(0.949, 0.620, 0.373, 1.0);
uniform float emission_strength : hint_range(0.0, 1.5) = 0.36;
uniform float urgency : hint_range(0.0, 1.0) = 0.0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;
uniform float boil_amp : hint_range(0.0, 0.02) = 0.0025;
uniform float pipe_alpha : hint_range(0.0, 1.0) = 1.0;

varying vec2 v_local_uv;
varying vec3 v_pipe_right;
varying float v_pipe_total_len;
varying vec3 v_view_basis_x;
varying vec3 v_view_basis_y;
varying vec3 v_view_basis_z;

float hash_boil(vec2 p, float t_step) {
	return fract(sin(dot(p + t_step, vec2(127.1, 311.7))) * 43758.5453) * 2.0 - 1.0;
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
	v_local_uv = UV;
	mat3 view_rot = mat3(VIEW_MATRIX);
	v_view_basis_x = normalize(view_rot * (MODEL_NORMAL_MATRIX * vec3(1.0, 0.0, 0.0)));
	v_view_basis_y = normalize(view_rot * (MODEL_NORMAL_MATRIX * vec3(0.0, 1.0, 0.0)));
	v_view_basis_z = normalize(view_rot * (MODEL_NORMAL_MATRIX * vec3(0.0, 0.0, 1.0)));
	if (shape_mode == 4) {
		v_pipe_right = normalize(vec3(COLOR.r * 2.0 - 1.0, 0.0, COLOR.b * 2.0 - 1.0) + vec3(0.0001, 0.0, 0.0));
		v_pipe_total_len = max(COLOR.a * 64.0, 0.5);
	} else {
		v_pipe_right = vec3(1.0, 0.0, 0.0);
		v_pipe_total_len = 1.0;
	}
}

void fragment() {
	float t_boil = floor(TIME * 4.0) * (1.0 - reduced_motion);

	if (shape_mode == 4) {
		// ── 连续程序化贴地管道（绝对等距荧光青蓝环带 + 半圆柱法线）──
		float s = UV.x;
		float across = UV.y * 2.0 - 1.0;
		float abs_a = abs(across);
		float total_len = v_pipe_total_len;

		// 炭墨外描边
		float outline_mask = smoothstep(0.78, 0.88, abs_a);
		// 炭黑波纹软管本体
		float rib = 0.5 + 0.5 * sin(s * 34.0);
		vec3 hose_dark = vec3(0.157, 0.188, 0.180);
		vec3 hose_mid = vec3(0.215, 0.258, 0.250);
		vec3 col = mix(hose_dark, hose_mid, rib * 0.65 + (1.0 - abs_a) * 0.25);

		// 绝对等距青蓝荧光环带（每 0.55 格一环）
		float ring_phase = abs(fract(s / 0.55) - 0.5);
		float ring_mask = 1.0 - smoothstep(0.06, 0.13, ring_phase);
		ring_mask *= (1.0 - outline_mask);
		col = mix(col, cyan_glow_color.rgb, ring_mask * 0.92);

		// 两端银灰卡箍收口
		float cap_mask = (1.0 - smoothstep(0.08, 0.14, s)) + (1.0 - smoothstep(0.08, 0.14, max(0.0, total_len - s)));
		cap_mask = clamp(cap_mask, 0.0, 1.0) * (1.0 - outline_mask);
		col = mix(col, vec3(0.66, 0.70, 0.70), cap_mask * 0.88);

		// 外轮廓压回炭墨
		col = mix(col, vec3(0.11, 0.14, 0.13), outline_mask);

		// 光滑半圆柱世界法线
		float ny = sqrt(max(0.05, 1.0 - across * across * 0.85));
		vec3 wn = normalize(v_pipe_right * (across * 0.82) + vec3(0.0, ny, 0.0));
		NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);

		float active = 1.0 - reduced_motion;
		float flow = 0.5 + 0.5 * sin(TIME * 2.6 * active - s * 5.0);
		flow = mix(0.6, flow, active);
		float urg_pulse = 0.5 + 0.5 * sin(TIME * 5.4 * active);
		urg_pulse = mix(0.7, urg_pulse, active);
		vec3 em = cyan_glow_color.rgb * ring_mask * (0.28 + 0.25 * flow);
		em += urgent_color.rgb * outline_mask * urgency * (0.45 + 0.50 * urg_pulse);

		if (pipe_alpha < 0.995 && pipe_alpha < bayer4x4(FRAGCOORD.xy)) {
			discard;
		}
		ALBEDO = col;
		EMISSION = em;
		ALPHA = 1.0;
		ALPHA_SCISSOR_THRESHOLD = 0.35;
		ROUGHNESS = 1.0;
		METALLIC = 0.0;
	} else {
		// ── 2.5D 立牌（阿吉 / 查理 / 终点蓝花 / 散落花瓣）──
		vec2 sub_uv = v_local_uv;
		vec2 sample_uv = sub_uv;
		if (atlas_grid.x > 1.0 || atlas_grid.y > 1.0) {
			vec2 cell_size = vec2(1.0) / atlas_grid;
			vec2 uv_jitter = vec2(0.0);
			if (boil_amp > 0.0001 && reduced_motion < 0.5) {
				uv_jitter = vec2(
					hash_boil(floor(sub_uv * 22.0), t_boil),
					hash_boil(floor(sub_uv * 22.0) + 17.0, t_boil)
				) * boil_amp * cell_size;
			}
			sample_uv = clamp(
				(frame_coord + sub_uv) * cell_size + uv_jitter,
				frame_coord * cell_size + vec2(0.001),
				(frame_coord + vec2(1.0)) * cell_size - vec2(0.001)
			);
		} else if (boil_amp > 0.0001 && reduced_motion < 0.5) {
			vec2 uv_jitter = vec2(
				hash_boil(floor(sub_uv * 20.0), t_boil),
				hash_boil(floor(sub_uv * 20.0) + 13.0, t_boil)
			) * boil_amp;
			sample_uv = clamp(sub_uv + uv_jitter, vec2(0.001), vec2(0.999));
		}

		vec4 tex = texture(albedo_tex, sample_uv);
		// 自动提取青蓝希望阵营自发光遮罩（零额外纹理显存）
		float cyan_mask = smoothstep(0.08, 0.28, tex.b - tex.r) * smoothstep(0.05, 0.24, tex.g - tex.r);

		// 低频光滑几何形状法线（模型稳定空间，绝不随 flip_h 或帧切换跳变）
		vec2 p = sub_uv * 2.0 - 1.0; // -1..1, +Y 向上对应 v 减小
		vec3 mn = vec3(0.0, 0.0, 1.0);
		if (shape_mode == 0) {
			// 阿吉：光滑圆柱 + 顶部头盔微凸法线（Y 分量恒向上，避免下半身朝地背光发黑）
			float x = clamp(p.x * 0.72, -0.72, 0.72);
			float y = mix(0.18, 0.42, clamp(1.0 - sub_uv.y, 0.0, 1.0));
			float z = sqrt(max(0.25, 1.0 - x * x - y * y * 0.5));
			mn = normalize(vec3(x, y, z));
		} else if (shape_mode == 1) {
			// 查理：128×128 三面切角方盒法线贴图
			vec3 nm = texture(shape_normal_tex, sub_uv).rgb * 2.0 - 1.0;
			mn = normalize(nm);
		} else if (shape_mode == 2) {
			// 终点蓝花：碗状/半球解析法线（顶缘受光、下腹微暗）
			float x = clamp(p.x * 0.72, -0.72, 0.72);
			float y = clamp((-p.y) * 0.72 + 0.16, -0.72, 0.86);
			float z = sqrt(max(0.20, 1.0 - x * x * 0.75 - y * y * 0.6));
			mn = normalize(vec3(x, y, z));
		} else {
			// 散落花瓣：贴地微凸枕形法线（绕 X 轴平铺，局部 +Z 朝世界 +Y）
			float x = clamp(p.x * 0.55, -0.55, 0.55);
			float y = clamp((-p.y) * 0.55, -0.55, 0.55);
			float z = sqrt(max(0.45, 1.0 - x * x - y * y));
			mn = normalize(vec3(x, y, z));
		}
		NORMAL = normalize(v_view_basis_x * mn.x + v_view_basis_y * mn.y + v_view_basis_z * mn.z);

		float active = 1.0 - reduced_motion;
		float breath = mix(0.65, 0.5 + 0.5 * sin(TIME * 2.4 * active), active);
		vec3 glow_col = mix(cyan_glow_color.rgb, urgent_color.rgb, urgency * 0.55 * breath);

		ALBEDO = tex.rgb;
		EMISSION = glow_col * cyan_mask * (emission_strength + 0.22 * breath);
		ALPHA = tex.a;
		ALPHA_SCISSOR_THRESHOLD = 0.42;
		ROUGHNESS = 1.0;
		METALLIC = 0.0;
	}
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float feather = max(0.02, 1.0 - clamp(shading_toony, 0.0, 0.98));
	float lit_nd = smoothstep(shading_shift - feather, shading_shift + feather, ndl);
	float lit_sh = smoothstep(0.42, 0.58, ATTENUATION);
	float lit = min(lit_nd, lit_sh);
	vec3 shade_col = mix(vec3(0.46, 0.50, 0.49), shadow_tint.rgb * 1.45 + vec3(0.28), 0.72);
	DIFFUSE_LIGHT += mix(shade_col, sun_tint.rgb, lit);
}
