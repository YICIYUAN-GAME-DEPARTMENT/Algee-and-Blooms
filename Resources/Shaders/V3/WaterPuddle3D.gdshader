shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, blend_mix;

// V3 第 3 幕地下轻量化假水洼着色器：零 SSR / 零平面反射，仅用无缝噪声低频涟漪与假天光条纹。

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform vec4 water_deep : source_color = vec4(0.19, 0.30, 0.36, 0.72);
uniform vec4 sky_sheen : source_color = vec4(0.66, 0.84, 0.90, 0.92);
uniform vec4 rim_color : source_color = vec4(0.15, 0.22, 0.26, 0.48);
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_world_pos;
varying vec2 v_local_uv;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_local_uv = UV;
}

void fragment() {
	float t = TIME * (1.0 - reduced_motion);
	vec2 centered = (v_local_uv - vec2(0.5)) * 2.0;
	float radial = length(centered);
	float shape_n = texture(noise_tex, v_world_pos.xz * 0.42).r;
	float edge_dist = radial + (shape_n - 0.5) * 0.42;
	float body_mask = 1.0 - smoothstep(0.56, 0.78, edge_dist);
	if (body_mask < 0.02) {
		discard;
	}

	// 低频缓慢水波扰动
	vec2 ripple_uv = v_world_pos.xz * 0.55 + vec2(t * 0.045, -t * 0.032);
	float wave_a = texture(noise_tex, ripple_uv).r;
	float wave_b = texture(noise_tex, v_world_pos.xz * 0.92 + vec2(-t * 0.028, t * 0.040)).r;
	float wave = (wave_a + wave_b) * 0.5;

	// 假天窗斜向天光反光带（完全离线计算，无场景采样开销）
	float skylight_coord = v_world_pos.x * 0.65 + v_world_pos.z * 0.48 + (wave - 0.5) * 0.85;
	float sheen_band = smoothstep(0.66, 0.86, sin(skylight_coord * 3.1) * 0.5 + 0.5);
	float sparkle = smoothstep(0.74, 0.88, wave) * 0.42;

	float rim_band = smoothstep(0.48, 0.68, edge_dist) * body_mask;
	vec3 col = mix(water_deep.rgb, sky_sheen.rgb, clamp(sheen_band * 0.55 + sparkle, 0.0, 0.82));
	col = mix(col, rim_color.rgb, rim_band * 0.55);

	ALBEDO = col;
	ALPHA = body_mask * mix(water_deep.a, sky_sheen.a, sheen_band * 0.35);
}
