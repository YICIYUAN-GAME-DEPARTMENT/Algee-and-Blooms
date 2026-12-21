shader_type canvas_item;

// 世界空间宏观水彩晕染 + 统一细腻水彩纸纹 + 可选 Splatmap 双材质草土水彩混合。
uniform vec4 wash_tint_warm : source_color = vec4(1.04, 1.01, 0.94, 1.0);
uniform vec4 wash_tint_cool : source_color = vec4(0.94, 0.98, 1.03, 1.0);
uniform float wash_strength : hint_range(0.0, 0.25) = 0.065;
uniform float wash_scale : hint_range(0.0005, 0.01) = 0.0022;
uniform float paper_strength : hint_range(0.0, 0.2) = 0.045;
uniform float paper_scale : hint_range(0.01, 0.5) = 0.085;

// 第 1 幕等土坪 × 草径 Splatmap 混合参数（grass_blend_enabled=0 时完全退回纯水彩晕染）
uniform float grass_blend_enabled : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D grass_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D splat_tex : repeat_disable, filter_linear;
uniform vec2 splat_origin_world = vec2(0.0, 0.0);
uniform vec2 splat_size_world = vec2(960.0, 960.0);
uniform float grass_tex_scale : hint_range(0.0005, 0.02) = 0.0036;
uniform float grass_edge_softness : hint_range(0.02, 0.4) = 0.075;

// 不可走障碍格底板圆润水彩压暗（复用 splat_tex.g 模糊距离场，零额外节点与 DrawCall）
uniform float obs_shade_enabled : hint_range(0.0, 1.0) = 0.0;
uniform vec4 obs_shade_color : source_color = vec4(0.14, 0.19, 0.14, 1.0);
uniform float obs_shade_strength : hint_range(0.0, 0.8) = 0.34;

varying vec2 v_world_pos;

float hash21(vec2 p) {
	vec2 q = fract(p * vec2(123.34, 456.21));
	q += dot(q, q + 45.32);
	return fract(q.x * q.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm2(vec2 p) {
	float v = 0.0;
	v += 0.65 * value_noise(p);
	v += 0.35 * value_noise(p * 2.07 + vec2(17.3, 9.2));
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	vec3 base_rgb = COLOR.rgb;

	if (grass_blend_enabled > 0.5 || obs_shade_enabled > 0.5) {
		vec2 splat_uv = clamp((v_world_pos - splat_origin_world) / max(splat_size_world, vec2(1.0)), vec2(0.001), vec2(0.999));
		vec2 rot_p = vec2(v_world_pos.x * 0.7071 - v_world_pos.y * 0.7071,
		                  v_world_pos.x * 0.7071 + v_world_pos.y * 0.7071);

		if (grass_blend_enabled > 0.5) {
			float base_lum = dot(tex.rgb, vec3(0.2126, 0.7152, 0.0722));
			// 保护外缘深褐土石悬崖断面与炭墨描边，仅在浅亮土坪顶面混入草坪
			float soil_mask = smoothstep(0.54, 0.65, base_lum);
			float raw_w = texture(splat_tex, splat_uv).r;

			float macro_wobble = (fbm2(v_world_pos * 0.011) - 0.5) * 0.24
			                   + (fbm2(rot_p * 0.019 + vec2(7.3, 13.1)) - 0.5) * 0.14;
			float blade_fuzz = (value_noise(rot_p * 0.045 + vec2(3.7, 9.2)) - 0.5) * 0.08;
			float w = raw_w + macro_wobble + blade_fuzz;

			float blend = smoothstep(0.50 - grass_edge_softness, 0.50 + grass_edge_softness, w) * soil_mask * grass_blend_enabled;
			vec3 grass_rgb = texture(grass_tex, v_world_pos * grass_tex_scale).rgb;
			// 水彩湿边轻微沉淀（柔和暗化交界 ~7%）
			float edge_pool = sin(blend * 3.14159) * 0.070;
			base_rgb = mix(base_rgb, grass_rgb, blend) * (1.0 - edge_pool);
		}

		if (obs_shade_enabled > 0.5) {
			float obs_raw = texture(splat_tex, splat_uv).g;
			float obs_noise = (fbm2(rot_p * 0.024 + vec2(11.3, 5.7)) - 0.5) * 0.14;
			float obs_mask = smoothstep(0.38, 0.74, obs_raw + obs_noise) * obs_shade_enabled;
			vec3 shaded_rgb = mix(base_rgb * 0.52, obs_shade_color.rgb, 0.32);
			base_rgb = mix(base_rgb, shaded_rgb, obs_mask * obs_shade_strength);
		}
	}

	float wash_n = fbm2(v_world_pos * wash_scale);
	float wash_mix = smoothstep(0.22, 0.78, wash_n);
	vec3 wash_tint = mix(wash_tint_cool.rgb, wash_tint_warm.rgb, wash_mix);

	// 在默认 wash_strength=0.065 时产生约 ±5%–8% 的冷暖色移与柔和水渍明暗变化
	float strength_norm = clamp(wash_strength / 0.065, 0.0, 3.85);
	vec3 tint_factor = mix(vec3(1.0), wash_tint, clamp(strength_norm * 0.85, 0.0, 1.5));
	float value_pooling = 1.0 + (wash_n - 0.5) * 1.4 * wash_strength;

	// 世界空间细颗粒水彩纸纹（双八度值噪声）
	float grain_a = value_noise(v_world_pos * paper_scale);
	float grain_b = value_noise(v_world_pos * paper_scale * 2.31 + vec2(31.7, 14.9));
	float paper = ((grain_a * 0.6 + grain_b * 0.4) - 0.5) * 2.0;
	float paper_mod = 1.0 + paper * paper_strength;

	COLOR.rgb = clamp(base_rgb * tint_factor * value_pooling * paper_mod, vec3(0.0), vec3(1.0));
}
