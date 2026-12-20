shader_type canvas_item;

// 查理复古终端修饰 Shader（微水平扫描线 + 极轻青蓝流光）
// 用于 HUD 管道身长条与查理对话铭牌，与阿吉纸质手账形成材质对比。
uniform float scanline_strength : hint_range(0.0, 0.35) = 0.14;
uniform float scanline_px : hint_range(2.0, 8.0) = 3.0;
uniform vec4 glow_color : source_color = vec4(0.271, 0.847, 0.91, 1.0);
uniform float shimmer_strength : hint_range(0.0, 0.4) = 0.18;
uniform float shimmer_speed : hint_range(0.1, 2.0) = 0.55;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec4 src = texture(TEXTURE, UV) * COLOR;
	if (src.a < 0.01) {
		COLOR = src;
	} else {
		float sy = SCREEN_UV.y * 1080.0;
		float scan = 0.5 + 0.5 * sin(sy * 3.14159265 / scanline_px * 2.0);
		vec3 col = src.rgb * (1.0 - scan * scanline_strength);

		if (reduced_motion < 0.5 && shimmer_strength > 0.001) {
			float pos = fract(TIME * shimmer_speed) * 1.6 - 0.3;
			float sweep = exp(-pow((UV.x - pos) / 0.14, 2.0));
			col += glow_color.rgb * sweep * shimmer_strength;
		}
		COLOR = vec4(col, src.a);
	}
}
