shader_type canvas_item;

// 脐带管道能量脉冲：日常柔和青色流动；剩余步数 <= 2 时保持深炭黑底与荧光青蓝环，
// 仅在外轮廓与青蓝环边缘叠加柔和呼吸的杏橙（#F29E5F）光晕，不染黄管道本体。
uniform vec4 calm_color : source_color = vec4(0.271, 0.847, 0.910, 1.0);
uniform vec4 urgent_color : source_color = vec4(0.949, 0.620, 0.373, 1.0);
uniform float flow_speed : hint_range(0.0, 10.0) = 2.4;
uniform float urgency : hint_range(0.0, 1.0) = 0.0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

varying vec2 v_local_pos;

float calc_cyan_mask(vec4 c) {
	return smoothstep(0.08, 0.28, c.b - c.r) * smoothstep(0.06, 0.24, c.g - c.r) * step(0.15, c.a);
}

vec2 clamp_tile_uv(vec2 sample_uv, vec2 base_uv, vec2 px_size) {
	vec2 tex_size = vec2(1.0) / max(px_size, vec2(0.00001));
	if (tex_size.x >= 192.0 && abs(fract(tex_size.x / 96.0 + 0.5) - 0.5) < 0.01) {
		vec2 tile_origin = floor(base_uv * tex_size / 96.0) * 96.0;
		vec2 min_uv = (tile_origin + vec2(0.5)) * px_size;
		vec2 max_uv = (tile_origin + vec2(95.5)) * px_size;
		return clamp(sample_uv, min_uv, max_uv);
	}
	return clamp(sample_uv, 0.5 * px_size, vec2(1.0) - 0.5 * px_size);
}

void vertex() {
	v_local_pos = VERTEX;
}

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	float cyan_mask = calc_cyan_mask(tex);

	float t_motion = TIME * mix(flow_speed, flow_speed * 1.65, urgency) * (1.0 - reduced_motion);
	float wave = 0.5 + 0.5 * sin(t_motion - (v_local_pos.x + v_local_pos.y) * 0.04);
	float steady_wave = mix(wave, 0.65, reduced_motion);

	// 日常柔和青色流光：完整保留深炭黑（#28302E）与荧光青蓝（#45D8E8）本体色
	vec3 base_rgb = COLOR.rgb + calm_color.rgb * cyan_mask * (0.06 + 0.14 * steady_wave);
	float out_a = COLOR.a;

	if (urgency > 0.001) {
		vec2 step_uv = TEXTURE_PIXEL_SIZE * 2.0;
		vec4 n_r = texture(TEXTURE, clamp_tile_uv(UV + vec2(step_uv.x, 0.0), UV, TEXTURE_PIXEL_SIZE));
		vec4 n_l = texture(TEXTURE, clamp_tile_uv(UV - vec2(step_uv.x, 0.0), UV, TEXTURE_PIXEL_SIZE));
		vec4 n_d = texture(TEXTURE, clamp_tile_uv(UV + vec2(0.0, step_uv.y), UV, TEXTURE_PIXEL_SIZE));
		vec4 n_u = texture(TEXTURE, clamp_tile_uv(UV - vec2(0.0, step_uv.y), UV, TEXTURE_PIXEL_SIZE));

		float min_na = min(min(n_r.a, n_l.a), min(n_d.a, n_u.a));
		float max_na = max(max(n_r.a, n_l.a), max(n_d.a, n_u.a));

		// 外轮廓外缘光晕 + 轮廓内侧边缘 + 青蓝环边缘检测
		float outer_halo = clamp(max_na * (1.0 - tex.a), 0.0, 1.0);
		float inner_rim = clamp(tex.a * (1.0 - min_na), 0.0, 1.0);

		float c_r = calc_cyan_mask(n_r);
		float c_l = calc_cyan_mask(n_l);
		float c_d = calc_cyan_mask(n_d);
		float c_u = calc_cyan_mask(n_u);
		float min_nc = min(min(c_r, c_l), min(c_d, c_u));
		float max_nc = max(max(c_r, c_l), max(c_d, c_u));
		float cyan_edge = clamp((max_nc - cyan_mask) * 0.9 + cyan_mask * (1.0 - min_nc) * 0.75, 0.0, 1.0);

		float breath = 0.5 + 0.5 * sin(TIME * flow_speed * 2.2 * (1.0 - reduced_motion));
		breath = mix(breath, 0.7, reduced_motion);
		float halo_strength = urgency * (0.45 + 0.55 * breath);

		// 仅在边缘叠加安全杏橙（#F29E5F）呼吸光晕，绝不染黄管道本体或青环中心
		float rim_weight = clamp(inner_rim * 0.42 + cyan_edge * 0.28, 0.0, 0.55) * halo_strength;
		base_rgb = mix(base_rgb, urgent_color.rgb, outer_halo);
		base_rgb += urgent_color.rgb * rim_weight;
		out_a = max(out_a, outer_halo * halo_strength * 0.55);
	}

	COLOR = vec4(base_rgb, out_a);
}
