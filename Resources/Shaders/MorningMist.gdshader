shader_type canvas_item;

// 清晨林间轻盈薄雾水汽：三层域扭曲混沌 FBM 流场，棋盘中心极淡保持清晰，林缘与树根处微浓，向外无痕淡入纯黑。
uniform vec4 mist_color : source_color = vec4(0.84, 0.925, 0.894, 1.0);
uniform float center_alpha : hint_range(0.0, 0.15) = 0.036;
uniform float edge_alpha : hint_range(0.0, 0.30) = 0.128;
uniform float drift_speed : hint_range(0.0, 1.0) = 0.14;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;
uniform float use_board_mask : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D board_dist_tex : filter_linear, repeat_disable;
uniform vec2 mask_origin_world = vec2(0.0, 0.0);
uniform vec2 mask_size_world = vec2(1000.0, 1000.0);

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

float fbm3(vec2 p) {
	float v = 0.0;
	float amp = 0.52;
	mat2 rot = mat2(vec2(0.76, -0.65), vec2(0.65, 0.76));
	for (int i = 0; i < 3; i++) {
		v += amp * value_noise(p);
		p = rot * p * 2.03 + vec2(19.1, 7.7);
		amp *= 0.49;
	}
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	float t = (reduced_motion >= 0.5) ? 0.0 : TIME * drift_speed;

	// 三层域扭曲（q -> r -> mist），模拟林间漩涡慢流而非死板平移
	vec2 p = v_world_pos * 0.0024;
	vec2 q = vec2(
		fbm3(p + vec2(t * 0.16, -t * 0.08)),
		fbm3(p + vec2(5.2, 1.3) + vec2(-t * 0.11, t * 0.13))
	);
	vec2 r = vec2(
		fbm3(p * 1.45 + q * 1.65 + vec2(1.7, 9.2) + vec2(t * 0.19, t * 0.07)),
		fbm3(p * 1.45 + q * 1.65 + vec2(8.3, 2.8) + vec2(-t * 0.12, -t * 0.15))
	);
	float mist_density = fbm3(p * 1.7 + r * 1.55);
	float wisp = smoothstep(0.22, 0.84, mist_density);
	float pulse = 0.86 + 0.14 * sin(t * 0.618 + q.x * 4.5 + r.y * 3.1);

	// 中心极淡、林缘与树根微浓，向外进入纯黑前归零
	float band_alpha = center_alpha;
	if (use_board_mask >= 0.5) {
		vec2 safe_size = max(mask_size_world, vec2(1.0));
		vec2 dist_uv = (v_world_pos - mask_origin_world) / safe_size;
		float inside = step(0.0, dist_uv.x) * step(dist_uv.x, 1.0) * step(0.0, dist_uv.y) * step(dist_uv.y, 1.0);
		float sampled_d = texture(board_dist_tex, clamp(dist_uv, 0.0, 1.0)).r;
		float d = mix(1.0, sampled_d, inside);

		float rim_rise = smoothstep(0.0, 0.24, d);
		float void_fade = 1.0 - smoothstep(0.32, 0.72, d);
		band_alpha = mix(center_alpha, edge_alpha, rim_rise) * void_fade;
	}

	float out_a = clamp(band_alpha * (0.45 + 0.90 * wisp) * pulse, 0.0, 0.22);
	COLOR = vec4(mist_color.rgb, out_a);
}
