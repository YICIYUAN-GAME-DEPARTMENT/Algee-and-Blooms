shader_type canvas_item;

// 植物轻柔摇曳与呼吸脉动（用于次回生长花丛预警层 & 终点蓝花）；可选绘本沸腾线微动。
uniform float sway_amp : hint_range(0.0, 8.0) = 1.4;
uniform float sway_speed : hint_range(0.0, 10.0) = 1.7;
uniform float pulse_amp : hint_range(0.0, 0.8) = 0.14;
uniform float pulse_speed : hint_range(0.0, 12.0) = 2.4;
uniform vec4 pulse_tint : source_color = vec4(0.96, 0.54, 0.62, 1.0);
uniform float tint_strength : hint_range(0.0, 1.0) = 0.18;
uniform float urgency : hint_range(0.0, 1.0) = 0.0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;
uniform float use_uv_anchor : hint_range(0.0, 1.0) = 0.0;
uniform float boil_fps : hint_range(1.0, 12.0) = 5.0;
uniform float boil_amp_px : hint_range(0.0, 3.0) = 0.0;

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

void vertex() {
	float anchor = mix(1.0, clamp(1.0 - UV.y, 0.0, 1.0), use_uv_anchor);
	float spd = mix(sway_speed, sway_speed * 1.6, urgency);
	float phase = TIME * spd + VERTEX.x * 0.03 + VERTEX.y * 0.025;
	VERTEX.x += sin(phase) * sway_amp * (1.0 + 0.35 * urgency) * anchor * (1.0 - reduced_motion);
}

void fragment() {
	if (boil_amp_px > 0.001 && reduced_motion < 0.5) {
		vec4 base_tex = texture(TEXTURE, UV);
		vec2 px_size = max(TEXTURE_PIXEL_SIZE, vec2(0.00001));
		vec2 tex_size = vec2(1.0) / px_size;
		float step_t = floor(TIME * boil_fps);
		vec2 sample_pos = UV * tex_size * 0.14;
		float nx = value_noise(sample_pos + vec2(step_t * 3.7, step_t * 1.9)) - 0.5;
		float ny = value_noise(sample_pos + vec2(step_t * 2.3 + 19.1, step_t * 4.1 + 7.3)) - 0.5;
		vec2 uv_offset = vec2(nx, ny) * 2.0 * boil_amp_px * px_size;

		// 若纹理为 96px 瓦片图集，将采样钳位在当前 96x96 瓦片格内，防止跨格/跨行串色
		vec2 min_uv = 0.5 * px_size;
		vec2 max_uv = vec2(1.0) - 0.5 * px_size;
		if (tex_size.x >= 192.0 && abs(fract(tex_size.x / 96.0 + 0.5) - 0.5) < 0.01) {
			vec2 tile_origin = floor(UV * tex_size / 96.0) * 96.0;
			min_uv = (tile_origin + vec2(0.5)) * px_size;
			max_uv = (tile_origin + vec2(95.5)) * px_size;
		}
		vec4 boiled_tex = texture(TEXTURE, clamp(UV + uv_offset, min_uv, max_uv));
		float mod_alpha = (base_tex.a > 0.01) ? (COLOR.a / base_tex.a) : 1.0;
		COLOR = vec4(boiled_tex.rgb, boiled_tex.a * mod_alpha);
	}

	float p_spd = mix(pulse_speed, pulse_speed * 2.25, urgency);
	float breath = 0.5 + 0.5 * sin(TIME * p_spd * (1.0 - reduced_motion));
	breath = mix(breath, 0.55, reduced_motion);
	float str = tint_strength * (0.65 + 0.65 * urgency) * breath;
	COLOR.rgb = mix(COLOR.rgb, COLOR.rgb * (1.0 + pulse_amp * breath) + pulse_tint.rgb * 0.35, str);
	COLOR.a *= clamp(1.0 - pulse_amp * 0.45 * (1.0 - breath) * (1.0 + 0.5 * urgency), 0.35, 1.0);
}
