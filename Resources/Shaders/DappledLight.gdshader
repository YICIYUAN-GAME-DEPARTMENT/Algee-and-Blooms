shader_type canvas_item;

// 棋盘上空轻柔斑驳光影叠层：0=密林树影斜光，1=高架云影斜光，2=温室格栅光影，3=档案库冷顶灯微光。
uniform vec4 sun_color : source_color = vec4(1.0, 0.96, 0.84, 1.0);
uniform vec4 shadow_color : source_color = vec4(0.165, 0.20, 0.157, 1.0);
uniform float light_strength : hint_range(0.0, 0.4) = 0.14;
uniform float shadow_strength : hint_range(0.0, 0.4) = 0.12;
uniform float drift_speed : hint_range(0.0, 2.0) = 0.18;
uniform int pattern_mode : hint_range(0, 3) = 0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;
uniform float use_board_mask : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D board_dist_tex : filter_linear, repeat_disable;
uniform vec2 mask_origin_world = vec2(0.0, 0.0);
uniform vec2 mask_size_world = vec2(1000.0, 1000.0);
uniform float mask_fade_start : hint_range(0.0, 1.0) = 0.08;
uniform float mask_fade_end : hint_range(0.0, 1.0) = 0.46;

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

float fbm2(vec2 p) {
	float v = 0.0;
	v += 0.62 * value_noise(p);
	v += 0.38 * value_noise(p * 2.13 + vec2(11.4, 27.8));
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	float t = (reduced_motion >= 0.5) ? 0.0 : TIME * drift_speed;
	// 45度斜光坐标系
	vec2 rot45 = vec2(v_world_pos.x + v_world_pos.y, v_world_pos.y - v_world_pos.x) * 0.70710678;

	float mask = 0.0;
	if (pattern_mode == 0) {
		// 0: 密林树影斜光 — 柔和斜射林间光柱 + 缓慢飘移叶片斑驳影
		float beam = sin(rot45.x * 0.0055 + t * 0.35) * 0.5 + 0.5;
		float canopy = fbm2(v_world_pos * 0.0042 + vec2(t * 0.22, t * 0.11));
		float leaf_dapple = value_noise(v_world_pos * 0.011 + vec2(-t * 0.16, t * 0.14));
		float combined = beam * 0.45 + canopy * 0.35 + leaf_dapple * 0.20;
		mask = (combined - 0.5) * 2.0;
	} else if (pattern_mode == 1) {
		// 1: 高架云影斜光 — 舒缓大尺度斜向云隙阳光与云影推移
		float cloud = fbm2(rot45 * vec2(0.0018, 0.0026) + vec2(t * 0.28, -t * 0.09));
		float broad_ray = 0.5 + 0.5 * sin(rot45.x * 0.0032 + t * 0.2);
		float combined = cloud * 0.72 + broad_ray * 0.28;
		mask = (combined - 0.5) * 2.0;
	} else if (pattern_mode == 2) {
		// 2: 温室格栅光影 — 斜向玻璃穹顶框条阴影与柔和散射天光
		float bar_u = abs(sin(rot45.x * 0.014 + t * 0.12));
		float bar_v = abs(sin(rot45.y * 0.007 - t * 0.08));
		float grid_light = smoothstep(0.16, 0.48, bar_u) * smoothstep(0.12, 0.42, bar_v);
		float mist = fbm2(v_world_pos * 0.0035 + vec2(t * 0.15, t * 0.06));
		mask = mix(-0.75, 0.85, grid_light * (0.65 + 0.35 * mist));
	} else {
		// 3: 档案库冷顶灯微光 — 低对比度室内灯池柔光 + 极轻缓呼吸
		vec2 cell_uv = sin(v_world_pos * 0.0095);
		float pool = smoothstep(-0.35, 0.75, cell_uv.x * cell_uv.y);
		float hum = 0.92 + 0.08 * sin(t * 2.4 + v_world_pos.x * 0.002);
		float air_dust = fbm2(v_world_pos * 0.004 + vec2(0.0, t * 0.1));
		mask = mix(-0.65, 0.75, pool * hum * (0.75 + 0.25 * air_dust));
	}

	float sun_w = smoothstep(0.08, 0.78, mask) * light_strength;
	float shd_w = smoothstep(0.08, 0.78, -mask) * shadow_strength;
	float total_w = sun_w + shd_w;
	vec3 out_rgb = (total_w > 0.0001)
		? (sun_color.rgb * sun_w + shadow_color.rgb * shd_w) / total_w
		: sun_color.rgb;
	float out_a = clamp(total_w, 0.0, 0.45);
	if (use_board_mask >= 0.5) {
		vec2 safe_size = max(mask_size_world, vec2(1.0));
		vec2 dist_uv = (v_world_pos - mask_origin_world) / safe_size;
		float inside = step(0.0, dist_uv.x) * step(dist_uv.x, 1.0) * step(0.0, dist_uv.y) * step(dist_uv.y, 1.0);
		float sampled_d = texture(board_dist_tex, clamp(dist_uv, 0.0, 1.0)).r;
		float d = mix(1.0, sampled_d, inside);
		float board_vis = 1.0 - smoothstep(mask_fade_start, mask_fade_end, d);
		out_a *= board_vis;
	}
	COLOR = vec4(out_rgb, out_a);
}
