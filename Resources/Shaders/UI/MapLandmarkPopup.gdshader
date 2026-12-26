shader_type canvas_item;

uniform float hover_t : hint_range(0.0, 1.0) = 0.0;
uniform float selected_t : hint_range(0.0, 1.0) = 0.0;
uniform float idle_t : hint_range(0.0, 1.0) = 0.0;
uniform vec4 rim_color : source_color = vec4(0.985, 0.955, 0.88, 0.92);
uniform vec4 shadow_color : source_color = vec4(0.11, 0.14, 0.13, 0.36);

varying vec4 v_modulate;

void vertex() {
	v_modulate = COLOR;
}

void fragment() {
	vec4 tex = texture(TEXTURE, UV) * v_modulate;
	float lift = max(hover_t, selected_t * 0.78);
	float active = max(lift, idle_t * 0.42);
	if (active <= 0.001) {
		COLOR = tex;
	} else {
		// Sample soft neighbor alpha for warm-cream paper rim around lifted silhouette
		vec2 px = TEXTURE_PIXEL_SIZE * 4.0;
		float max_n = 0.0;
		max_n = max(max_n, texture(TEXTURE, UV + vec2(px.x, 0.0)).a);
		max_n = max(max_n, texture(TEXTURE, UV + vec2(-px.x, 0.0)).a);
		max_n = max(max_n, texture(TEXTURE, UV + vec2(0.0, px.y)).a);
		max_n = max(max_n, texture(TEXTURE, UV + vec2(0.0, -px.y)).a);
		max_n = max(max_n, texture(TEXTURE, UV + vec2(px.x, px.y) * 0.72).a);
		max_n = max(max_n, texture(TEXTURE, UV + vec2(-px.x, px.y) * 0.72).a);
		max_n = max(max_n, texture(TEXTURE, UV + vec2(px.x, -px.y) * 0.72).a);
		max_n = max(max_n, texture(TEXTURE, UV + vec2(-px.x, -px.y) * 0.72).a);

		// Soft drop shadow peeking beneath the lifted cutout (hover/selected only)
		float sh_a = lift > 0.001 ? texture(TEXTURE, UV - vec2(0.0, TEXTURE_PIXEL_SIZE.y * 8.5 * lift)).a : 0.0;
		float rim_mask = clamp((max_n - tex.a) * 1.45, 0.0, 1.0);
		float shadow_mask = clamp(sh_a * (1.0 - tex.a), 0.0, 1.0);

		// Subtle warm brightness lift on the landmark itself
		vec3 lifted_rgb = min(tex.rgb * (1.0 + 0.055 * active) + vec3(0.015 * active), vec3(1.0));
		vec4 out_col = vec4(lifted_rgb, tex.a);

		// Composite rim glow around outer edge (behind solid pixels, over transparent border)
		vec4 rim = vec4(rim_color.rgb, rim_color.a * rim_mask * active * 0.85);
		vec4 shadow = vec4(shadow_color.rgb, shadow_color.a * shadow_mask * lift);

		// Combine shadow -> rim -> lifted landmark
		vec4 bg = shadow;
		float ra = rim.a + bg.a * (1.0 - rim.a);
		if (ra > 0.001) {
			bg = vec4((rim.rgb * rim.a + bg.rgb * bg.a * (1.0 - rim.a)) / ra, ra);
		}
		float fa = out_col.a + bg.a * (1.0 - out_col.a);
		if (fa > 0.001) {
			out_col = vec4((out_col.rgb * out_col.a + bg.rgb * bg.a * (1.0 - out_col.a)) / fa, fa);
		} else {
			out_col = vec4(0.0);
		}
		COLOR = out_col;
	}
}
