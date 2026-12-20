shader_type canvas_item;
render_mode blend_add;

// 清晨密林丁达尔斜射光束（域扭曲 FBM + 非公约多频混沌波防机械循环，叠加极微浮尘闪烁）。
uniform vec4 ray_color : source_color = vec4(1.0, 0.955, 0.82, 1.0);
uniform float ray_strength : hint_range(0.0, 0.35) = 0.14;
uniform float drift_speed : hint_range(0.0, 1.0) = 0.16;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;
uniform float use_board_mask : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D board_dist_tex : filter_linear, repeat_disable;
uniform vec2 mask_origin_world = vec2(0.0, 0.0);
uniform vec2 mask_size_world = vec2(1000.0, 1000.0);
uniform float mask_fade_start : hint_range(0.0, 1.0) = 0.05;
uniform float mask_fade_end : hint_range(0.0, 1.0) = 0.56;

varying vec2 v_world_pos;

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

float fbm3(vec2 p) {
	float v = 0.0;
	float amp = 0.54;
	mat2 rot = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));
	for (int i = 0; i < 3; i++) {
		v += amp * value_noise(p);
		p = rot * p * 2.07 + vec2(13.7, 29.3);
		amp *= 0.48;
	}
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	float t = (reduced_motion >= 0.5) ? 0.0 : TIME * drift_speed;

	// 左上 ~40° 斜射坐标系（对齐全项目主光方向）
	const float cs = 0.7660444;
	const float sn = 0.6427876;
	vec2 light_uv = vec2(
		v_world_pos.x * cs + v_world_pos.y * sn,
		-v_world_pos.x * sn + v_world_pos.y * cs
	);

	// 域扭曲混沌漂移 + 非公约倍频（1.0 / 1.618 / 2.718），避免机械周期重复
	float w1 = fbm3(light_uv * vec2(0.0021, 0.0014) + vec2(t * 0.24, -t * 0.09));
	float w2 = fbm3(light_uv * vec2(0.0038, 0.0022) + vec2(-t * 0.14, t * 0.17) + vec2(w1 * 1.4, -w1 * 0.8));
	float x_warp = light_uv.x * 0.0062 + (w1 - 0.5) * 1.35 + (w2 - 0.5) * 0.72;

	float chaos_band = 0.46 * sin(x_warp * 1.0 + t * 0.43)
		+ 0.34 * sin(x_warp * 1.618 - t * 0.29 + w1 * 2.4)
		+ 0.20 * sin(x_warp * 2.718 + t * 0.19 - w2 * 3.1);
	float rays = smoothstep(0.18, 0.90, chaos_band * 0.5 + 0.5);

	// 树冠晃动切割出的明暗闪烁与纵向衰减（左上更亮，向右下渐散）
	float canopy_break = smoothstep(0.28, 0.78, fbm3(v_world_pos * 0.0044 + vec2(t * 0.21, t * 0.13) + vec2(w2 * 1.1)));
	float breath = 0.78 + 0.22 * sin(t * 0.73 + w1 * 5.2) * cos(t * 0.41 + w2 * 3.7);
	float diag_falloff = smoothstep(1.08, 0.08, UV.x * 0.56 + UV.y * 0.52);

	// 极细微浮尘闪烁亮点（仅在光束内显现）
	float mote_grid = hash21(floor(v_world_pos * 0.065) + floor(vec2(t * 0.5, -t * 0.35)));
	float mote = smoothstep(0.992, 0.999, mote_grid) * (0.45 + 0.55 * sin(t * 6.5 + mote_grid * 62.8)) * rays;

	float intensity = (rays * (0.48 + 0.52 * canopy_break) * diag_falloff * breath + mote * 0.55) * ray_strength;

	float board_vis = 1.0;
	if (use_board_mask >= 0.5) {
		vec2 safe_size = max(mask_size_world, vec2(1.0));
		vec2 dist_uv = (v_world_pos - mask_origin_world) / safe_size;
		float inside = step(0.0, dist_uv.x) * step(dist_uv.x, 1.0) * step(0.0, dist_uv.y) * step(dist_uv.y, 1.0);
		float sampled_d = texture(board_dist_tex, clamp(dist_uv, 0.0, 1.0)).r;
		float d = mix(1.0, sampled_d, inside);
		board_vis = 1.0 - smoothstep(mask_fade_start, mask_fade_end, d);
	}

	COLOR = vec4(ray_color.rgb, clamp(intensity * board_vis, 0.0, 0.32));
}
