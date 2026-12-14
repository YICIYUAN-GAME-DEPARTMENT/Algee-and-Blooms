shader_type canvas_item;

// 查理主体 CRT 屏幕与青色罐体呼吸微光；剩余步数 <= 2 时转为青-琥珀急促闪烁。
uniform vec4 cyan_glow : source_color = vec4(0.34, 0.92, 0.98, 1.0);
uniform vec4 amber_glow : source_color = vec4(1.0, 0.68, 0.30, 1.0);
uniform float pulse_speed : hint_range(0.0, 12.0) = 2.6;
uniform float urgency : hint_range(0.0, 1.0) = 0.0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	float cyan_mask = smoothstep(0.08, 0.28, tex.b - tex.r) * smoothstep(0.05, 0.24, tex.g - tex.r);
	float speed = mix(pulse_speed, pulse_speed * 2.5, urgency);
	float breath = 0.5 + 0.5 * sin(TIME * speed * (1.0 - reduced_motion));
	float flicker = 0.5 + 0.5 * sin(TIME * 14.0 * (1.0 - reduced_motion));
	float wave = mix(breath, mix(breath, flicker, 0.45), urgency);
	wave = mix(wave, 0.55, reduced_motion);

	vec3 target_col = mix(cyan_glow.rgb, mix(cyan_glow.rgb, amber_glow.rgb, 0.65 + 0.35 * flicker), urgency);
	COLOR.rgb = mix(COLOR.rgb, target_col, cyan_mask * (0.12 + 0.35 * urgency));
	COLOR.rgb += target_col * cyan_mask * (0.14 + 0.22 * urgency) * wave;
}
