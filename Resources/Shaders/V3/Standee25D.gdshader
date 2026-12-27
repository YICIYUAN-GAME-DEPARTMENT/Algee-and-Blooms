shader_type spatial;
render_mode cull_disabled, depth_draw_opaque, ambient_light_disabled;

// V3 2.5D 纸艺希望立牌 & 3D 供氧管道着色器（对齐真 MToon 冷暖硬阴影 + 贴纸厚白裁剪边）。
// - 纸艺立牌（shape_mode 0..3）：投受分离（本体 cast_shadow=OFF），带比 3D 炭墨线更厚的暖白裁剪边 + 极细外切轮廓；
// - 供氧管道（shape_mode 4）：真实 3D 圆柱表面 + next_pass 走真 MToon Screen-Space 超厚硬描边。

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform sampler2D shape_normal_tex : filter_linear;
uniform int shape_mode : hint_range(0, 4) = 0;
uniform vec2 atlas_grid = vec2(1.0, 1.0);
uniform vec2 frame_coord = vec2(0.0, 0.0);
uniform vec4 shadow_tint : source_color = vec4(0.165, 0.200, 0.157, 1.0);
uniform vec4 sun_tint : source_color = vec4(1.02, 1.0, 0.96, 1.0);
uniform float shading_toony : hint_range(0.0, 0.995) = 0.96;
uniform float shading_shift : hint_range(-1.0, 1.0) = -0.10;
uniform float receive_shadow_rate : hint_range(0.0, 1.0) = 0.0;
uniform vec4 cyan_glow_color : source_color = vec4(0.271, 0.847, 0.910, 1.0);
uniform vec4 urgent_color : source_color = vec4(0.949, 0.620, 0.373, 1.0);
uniform float emission_strength : hint_range(0.0, 1.5) = 0.36;
uniform float urgency : hint_range(0.0, 1.0) = 0.0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;
uniform float boil_amp : hint_range(0.0, 0.02) = 0.0020;
uniform float pipe_alpha : hint_range(0.0, 1.0) = 1.0;
uniform float recharge_wave = -1.0;

// 2.5D 纸艺贴纸厚白裁剪边参数
uniform float uv_pad : hint_range(0.0, 0.16) = 0.08;
uniform float paper_border_width : hint_range(0.0, 0.08) = 0.044;
uniform float paper_rim_width : hint_range(0.0, 0.025) = 0.008;
uniform float border_aspect : hint_range(0.4, 2.0) = 1.0;
uniform vec4 paper_border_color : source_color = vec4(0.976, 0.957, 0.910, 1.0);
uniform vec4 paper_rim_color : source_color = vec4(0.175, 0.205, 0.195, 1.0);

varying vec2 v_local_uv;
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

vec4 sample_frame_tex(vec2 sub_uv, vec2 jitter) {
	if (sub_uv.x < 0.0 || sub_uv.x > 1.0 || sub_uv.y < 0.0 || sub_uv.y > 1.0) {
		return vec4(0.0);
	}
	if (atlas_grid.x > 1.0 || atlas_grid.y > 1.0) {
		vec2 cell_size = vec2(1.0) / atlas_grid;
		vec2 uv = clamp(
			(frame_coord + sub_uv) * cell_size + jitter * cell_size,
			frame_coord * cell_size + vec2(0.001),
			(frame_coord + vec2(1.0)) * cell_size - vec2(0.001)
		);
		return texture(albedo_tex, uv);
	}
	vec2 uv = clamp(sub_uv + jitter, vec2(0.001), vec2(0.999));
	return texture(albedo_tex, uv);
}

float sample_dilated_alpha(vec2 sub_uv, float radius) {
	float max_a = 0.0;
	vec2 rad = vec2(radius, radius * border_aspect);
	for (int i = 0; i < 16; i++) {
		float ang = float(i) * 0.39269908;
		vec2 off = vec2(cos(ang), sin(ang)) * rad;
		max_a = max(max_a, sample_frame_tex(sub_uv + off, vec2(0.0)).a);
		if (max_a > 0.5) {
			return max_a;
		}
	}
	// 内圈补采样，防止细尖角（花蕊/耳尖）漏白边
	vec2 half_rad = rad * 0.55;
	for (int i = 0; i < 8; i++) {
		float ang = float(i) * 0.78539816 + 0.1963;
		vec2 off = vec2(cos(ang), sin(ang)) * half_rad;
		max_a = max(max_a, sample_frame_tex(sub_uv + off, vec2(0.0)).a);
		if (max_a > 0.5) {
			return max_a;
		}
	}
	return max_a;
}

void vertex() {
	v_local_uv = UV;
	mat3 view_rot = mat3(VIEW_MATRIX);
	v_view_basis_x = normalize(view_rot * (MODEL_NORMAL_MATRIX * vec3(1.0, 0.0, 0.0)));
	v_view_basis_y = normalize(view_rot * (MODEL_NORMAL_MATRIX * vec3(0.0, 1.0, 0.0)));
	v_view_basis_z = normalize(view_rot * (MODEL_NORMAL_MATRIX * vec3(0.0, 0.0, 1.0)));
	v_pipe_total_len = (shape_mode == 4) ? max(COLOR.a * 64.0, 0.5) : 1.0;
}

void fragment() {
	float t_boil = floor(TIME * 4.0) * (1.0 - reduced_motion);

	if (shape_mode == 4) {
		float s = UV.x;
		float total_len = v_pipe_total_len;

		float rib = 0.5 + 0.5 * sin(s * 34.0);
		vec3 hose_dark = vec3(0.157, 0.188, 0.180);
		vec3 hose_mid = vec3(0.240, 0.285, 0.275);
		vec3 col = mix(hose_dark, hose_mid, rib * 0.72);

		float ring_phase = abs(fract(s / 0.55) - 0.5);
		float ring_mask = 1.0 - smoothstep(0.06, 0.12, ring_phase);
		col = mix(col, cyan_glow_color.rgb, ring_mask * 0.94);

		float cap_mask = (1.0 - smoothstep(0.09, 0.15, s)) + (1.0 - smoothstep(0.09, 0.15, max(0.0, total_len - s)));
		cap_mask = clamp(cap_mask, 0.0, 1.0);
		col = mix(col, vec3(0.68, 0.72, 0.72), cap_mask * 0.92);

		float active = 1.0 - reduced_motion;
		float flow = mix(0.6, 0.5 + 0.5 * sin(TIME * 2.6 * active - s * 5.0), active);
		float urg_pulse = mix(0.7, 0.5 + 0.5 * sin(TIME * 5.4 * active), active);
		vec3 em = cyan_glow_color.rgb * ring_mask * (0.30 + 0.28 * flow);
		em += urgent_color.rgb * ring_mask * urgency * (0.25 + 0.45 * urg_pulse);
		if (recharge_wave >= -0.05) {
			float norm_s = clamp(s / max(total_len, 0.01), 0.0, 1.0);
			float wave_band = 1.0 - smoothstep(0.0, 0.16, abs(norm_s - recharge_wave));
			em += (cyan_glow_color.rgb * 0.95 + vec3(0.45)) * wave_band;
			col = mix(col, vec3(0.82, 0.98, 1.0), wave_band * 0.55);
		}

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
		// 扩充安全留白区，确保厚白纸艺裁剪边 360° 包裹且永不在四边被裁切
		vec2 sub_uv = (v_local_uv - vec2(0.5)) * (1.0 + 2.0 * uv_pad) + vec2(0.5);
		vec2 uv_jitter = vec2(0.0);
		if (boil_amp > 0.0001 && reduced_motion < 0.5) {
			uv_jitter = vec2(
				hash_boil(floor(sub_uv * 22.0), t_boil),
				hash_boil(floor(sub_uv * 22.0) + 17.0, t_boil)
			) * boil_amp;
		}

		vec4 tex = sample_frame_tex(sub_uv, uv_jitter);
		if (tex.a >= 0.42) {
			float cyan_mask = smoothstep(0.08, 0.28, tex.b - tex.r) * smoothstep(0.05, 0.24, tex.g - tex.r);
			vec2 p = clamp(sub_uv, vec2(0.0), vec2(1.0)) * 2.0 - 1.0;
			vec3 mn = vec3(0.0, 0.0, 1.0);
			if (shape_mode == 0) {
				float x = clamp(p.x * 0.72, -0.72, 0.72);
				float y = mix(0.18, 0.42, clamp(1.0 - sub_uv.y, 0.0, 1.0));
				float z = sqrt(max(0.25, 1.0 - x * x - y * y * 0.5));
				mn = normalize(vec3(x, y, z));
			} else if (shape_mode == 1) {
				vec3 nm = texture(shape_normal_tex, clamp(sub_uv, vec2(0.0), vec2(1.0))).rgb * 2.0 - 1.0;
				mn = normalize(nm);
			} else if (shape_mode == 2) {
				float x = clamp(p.x * 0.72, -0.72, 0.72);
				float y = clamp((-p.y) * 0.72 + 0.16, -0.72, 0.86);
				float z = sqrt(max(0.20, 1.0 - x * x * 0.75 - y * y * 0.6));
				mn = normalize(vec3(x, y, z));
			} else {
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
			ALPHA = 1.0;
		} else if (paper_border_width > 0.001) {
			// 厚暖白裁剪纸边（比 3D 炭墨线更粗）+ 最外侧极细压切暗边
			float white_a = sample_dilated_alpha(sub_uv, paper_border_width);
			vec3 card_n = normalize(v_view_basis_y * 0.34 + v_view_basis_z * 0.94);
			NORMAL = card_n;
			if (white_a >= 0.42) {
				ALBEDO = paper_border_color.rgb;
				EMISSION = paper_border_color.rgb * 0.08;
				ALPHA = 1.0;
			} else if (paper_rim_width > 0.0005 && sample_dilated_alpha(sub_uv, paper_border_width + paper_rim_width) >= 0.42) {
				ALBEDO = paper_rim_color.rgb;
				EMISSION = vec3(0.0);
				ALPHA = 1.0;
			} else {
				discard;
			}
		} else {
			discard;
		}
		ALPHA_SCISSOR_THRESHOLD = 0.42;
		ROUGHNESS = 1.0;
		METALLIC = 0.0;
	}
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float feather = max(0.012, 1.0 - clamp(shading_toony, 0.0, 0.988));
	float lit_nd = smoothstep(shading_shift - feather, shading_shift + feather, ndl);
	float lit_sh = mix(1.0, smoothstep(0.485, 0.515, ATTENUATION), receive_shadow_rate);
	float lit = min(lit_nd, lit_sh);
	vec3 shade_col = mix(vec3(0.46, 0.50, 0.49), shadow_tint.rgb * 1.45 + vec3(0.28), 0.72);
	DIFFUSE_LIGHT += mix(shade_col, sun_tint.rgb, lit);
}
