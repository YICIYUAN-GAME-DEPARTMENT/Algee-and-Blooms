shader_type canvas_item;

// 全屏轻量幕次调色与偏色柔暗角（不使用纯黑）。
uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;
uniform vec4 grade_tint : source_color = vec4(0.99, 1.01, 0.96, 1.0);
uniform float grade_strength : hint_range(0.0, 0.35) = 0.07;
uniform vec4 vignette_color : source_color = vec4(0.165, 0.20, 0.157, 1.0);
uniform float vignette_strength : hint_range(0.0, 0.5) = 0.18;
uniform float vignette_softness : hint_range(0.1, 1.0) = 0.55;

void fragment() {
	vec4 src = texture(screen_texture, SCREEN_UV);
	// 轻量幕次色温倾向：在默认 grade_strength=0.07 下柔顺映射调色力度
	float grade_mix = clamp(grade_strength * 6.0, 0.0, 1.0);
	vec3 graded = mix(src.rgb, src.rgb * grade_tint.rgb, grade_mix);

	// 偏色柔暗角：保持中心棋盘清晰可读，边缘向本幕暗色轻柔过渡
	vec2 centered = SCREEN_UV - vec2(0.5);
	float dist = length(centered * vec2(1.0, 0.92));
	float inner = clamp(0.72 - vignette_softness * 0.55, 0.10, 0.65);
	float outer = clamp(inner + vignette_softness * 0.65, inner + 0.05, 0.95);
	float vig = smoothstep(inner, outer, dist) * vignette_strength;

	vec3 vig_target = min(graded, vignette_color.rgb);
	vec3 final_rgb = mix(graded, vig_target, clamp(vig, 0.0, 0.85));
	COLOR = vec4(final_rgb, src.a);
}
