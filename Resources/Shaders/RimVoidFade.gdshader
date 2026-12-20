shader_type canvas_item;

// 外围密林封边向纯黑背景渐暗羽化：依据世界空间距离场纹理，近棋盘保持清晰手绘细节，远端自然沉入纯黑。
uniform sampler2D board_dist_tex : filter_linear, repeat_disable;
uniform vec2 mask_origin_world = vec2(0.0, 0.0);
uniform vec2 mask_size_world = vec2(1000.0, 1000.0);
uniform vec4 void_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float darken_start : hint_range(0.0, 1.0) = 0.16;
uniform float darken_end : hint_range(0.0, 1.0) = 0.78;
uniform float fade_start : hint_range(0.0, 1.0) = 0.42;
uniform float fade_end : hint_range(0.0, 1.0) = 0.95;

varying vec2 v_world_pos;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	vec4 base_col = texture(TEXTURE, UV) * COLOR;
	vec2 safe_size = max(mask_size_world, vec2(1.0));
	vec2 dist_uv = (v_world_pos - mask_origin_world) / safe_size;
	float inside = step(0.0, dist_uv.x) * step(dist_uv.x, 1.0) * step(0.0, dist_uv.y) * step(dist_uv.y, 1.0);
	float sampled_d = texture(board_dist_tex, clamp(dist_uv, 0.0, 1.0)).r;
	float d = mix(1.0, sampled_d, inside);

	float dark_t = smoothstep(darken_start, darken_end, d);
	vec3 out_rgb = mix(base_col.rgb, void_color.rgb, dark_t * 0.92);
	float fade_t = smoothstep(fade_start, fade_end, d);
	float out_a = base_col.a * (1.0 - fade_t);
	COLOR = vec4(out_rgb, out_a);
}
