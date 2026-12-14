shader_type canvas_item;

// 轻量 4–6 FPS 绘本沸腾线（Line Boil）UV 阶梯微动，尊重 reduced_motion。
uniform float boil_fps : hint_range(1.0, 12.0) = 5.0;
uniform float boil_amp_px : hint_range(0.0, 3.0) = 1.1;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

float hash21(vec2 p) {
	vec2 q = fract(p * vec2(127.1, 311.7));
	q += dot(q, q + 34.23);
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

void fragment() {
	vec4 base_tex = texture(TEXTURE, UV);
	float active = (reduced_motion >= 0.5 || boil_amp_px <= 0.001) ? 0.0 : 1.0;
	if (active > 0.5) {
		float step_t = floor(TIME * boil_fps);
		vec2 px_size = max(TEXTURE_PIXEL_SIZE, vec2(0.00001));
		vec2 sample_pos = UV / px_size * 0.14;
		float nx = value_noise(sample_pos + vec2(step_t * 3.7, step_t * 1.9)) - 0.5;
		float ny = value_noise(sample_pos + vec2(step_t * 2.3 + 19.1, step_t * 4.1 + 7.3)) - 0.5;
		vec2 uv_offset = vec2(nx, ny) * 2.0 * boil_amp_px * px_size;

		vec2 min_uv = 0.5 * px_size;
		vec2 max_uv = vec2(1.0) - 0.5 * px_size;
		vec4 boiled_tex = texture(TEXTURE, clamp(UV + uv_offset, min_uv, max_uv));

		// 保留原节点 modulate（含收集渐隐时的 modulate.a）
		float mod_alpha = (base_tex.a > 0.01) ? (COLOR.a / base_tex.a) : 1.0;
		COLOR = vec4(boiled_tex.rgb, boiled_tex.a * mod_alpha);
	}
}
