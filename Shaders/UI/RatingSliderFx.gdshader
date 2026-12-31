shader_type canvas_item;

uniform float fill_ratio : hint_range(0.0, 1.0) = 0.0;
uniform float overdrive : hint_range(0.0, 1.0) = 0.0;
uniform float active_state : hint_range(0.0, 1.0) = 0.0;
uniform vec2 box_size = vec2(304.0, 52.0);
uniform float track_height = 18.0;
uniform float orb_mode : hint_range(0.0, 1.0) = 0.0;
uniform float pulse_speed = 2.8;

uniform vec4 color_bg : source_color = vec4(0.16, 0.22, 0.20, 0.20);
uniform vec4 color_border : source_color = vec4(0.24, 0.34, 0.30, 0.34);
uniform vec4 color_low : source_color = vec4(0.37, 0.66, 0.48, 1.0);
uniform vec4 color_mid : source_color = vec4(0.85, 0.61, 0.26, 1.0);
uniform vec4 color_high : source_color = vec4(0.87, 0.42, 0.37, 1.0);
uniform vec4 color_overdrive_a : source_color = vec4(0.96, 0.78, 0.42, 1.0);
uniform vec4 color_overdrive_b : source_color = vec4(0.37, 0.89, 0.91, 1.0);

float sd_round_box(vec2 p, vec2 b, float r) {
	vec2 q = abs(p) - b + vec2(r);
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void fragment() {
	vec2 sz = max(box_size, vec2(1.0));
	vec2 px = (UV - vec2(0.5)) * sz;

	// 在滑条高度与正圆按钮之间平滑插值，实现“滑满收缩成圆球”的质感
	float cur_h = mix(track_height, min(sz.x, sz.y) - 4.0, orb_mode);
	float cur_w = mix(sz.x - 4.0, cur_h, orb_mode);
	vec2 half_ext = vec2(cur_w * 0.5, cur_h * 0.5);
	float rad = min(half_ext.x, half_ext.y);
	float d = sd_round_box(px, half_ext, rad);

	float aa = 1.4;
	float shape_mask = 1.0 - smoothstep(-aa, aa, d);
	float border_mask = shape_mask * smoothstep(-3.2, -0.8, d);

	// 填充进度：草绿 -> 暖琥珀 -> 珊瑚红
	float t = clamp(fill_ratio, 0.0, 1.0);
	vec3 grad_base = t < 0.5
		? mix(color_low.rgb, color_mid.rgb, t * 2.0)
		: mix(color_mid.rgb, color_high.rgb, (t - 0.5) * 2.0);

	float fill_x = mix(-half_ext.x, half_ext.x, t);
	float fill_mask = mix(
		1.0 - smoothstep(fill_x - 1.5, fill_x + 1.5, px.x),
		1.0,
		orb_mode
	) * mix(active_state, 1.0, orb_mode);

	// 常规微光扫过
	float shimmer = 0.06 * sin(UV.x * 10.0 - TIME * 1.8) + 0.04;
	vec3 normal_col = mix(color_bg.rgb, grad_base + vec3(shimmer * fill_mask), clamp(fill_mask, 0.0, 1.0));
	float normal_a = mix(color_bg.a, 0.96, clamp(fill_mask, 0.0, 1.0));

	// Overdrive 高能流光波纹（鎏金 <-> 青金呼吸极光）
	float wave = 0.5 + 0.5 * sin(UV.x * 7.5 + UV.y * 4.5 - TIME * pulse_speed);
	float swirl = 0.5 + 0.5 * sin(length(px) * 0.28 - TIME * (pulse_speed * 1.35));
	vec3 od_col = mix(color_overdrive_a.rgb, color_overdrive_b.rgb, clamp(wave * 0.65 + swirl * 0.35, 0.0, 1.0));
	float od_rim = pow(clamp(1.0 - abs(d) / max(rad, 1.0), 0.0, 1.0), 2.2);
	od_col += vec3(0.22, 0.20, 0.16) * (0.5 + 0.5 * sin(TIME * 4.2)) * od_rim;

	// 圆形按钮态绘制简洁回退箭头图标（纯 SDF/几何，无字体依赖）
	if (orb_mode > 0.5) {
		vec2 ap = px / max(rad, 1.0);
		float s1 = abs((ap.y - 0.02) + (ap.x + 0.10) * 0.95);
		float s2 = abs((ap.y - 0.02) - (ap.x + 0.10) * 0.95);
		float chev = (step(ap.x, 0.24) * step(-0.28, ap.x)) * (1.0 - smoothstep(0.06, 0.13, min(s1, s2)));
		od_col = mix(od_col, vec3(0.14, 0.20, 0.18), chev * 0.85 * orb_mode);
	}

	vec3 final_rgb = mix(normal_col, od_col, overdrive);
	float final_a = mix(normal_a, 0.98, overdrive);

	// 柔和外圈光晕（仅在 overdrive 激活且靠近边框）
	float glow = (1.0 - smoothstep(0.0, 6.0, max(d, 0.0))) * overdrive * (0.35 + 0.18 * sin(TIME * 3.8));
	vec3 edge_rgb = mix(color_border.rgb, color_overdrive_a.rgb, overdrive * 0.85);
	final_rgb = mix(final_rgb, edge_rgb, border_mask * mix(0.65, 0.90, overdrive));

	COLOR = vec4(mix(od_col, final_rgb, shape_mask), max(final_a * shape_mask, glow * 0.45));
}
