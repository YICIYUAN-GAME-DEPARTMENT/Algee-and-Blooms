shader_type canvas_item;

// 方案 A · 按钮波浪扫过 + 孔版网点动态交互（由 JuicyButton 驱动 hover_t）
// 保留原 9-Slice 贴图 alpha 与炭墨描边，仅在明亮按钮内部叠双色波浪与斜向网点。
uniform float hover_t : hint_range(0.0, 1.0) = 0.0;
uniform vec4 wave_cyan : source_color = vec4(0.271, 0.847, 0.91, 1.0);
uniform vec4 wave_apricot : source_color = vec4(0.949, 0.62, 0.373, 1.0);
uniform vec4 dot_tint : source_color = vec4(0.157, 0.188, 0.18, 1.0);
uniform float wave_strength : hint_range(0.0, 0.8) = 0.30;
uniform float rim_boost : hint_range(0.0, 0.35) = 0.06;
uniform float dot_cell_px : hint_range(5.0, 16.0) = 8.0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec4 src = texture(TEXTURE, UV) * COLOR;
	if (src.a < 0.01) {
		COLOR = src;
	} else {
		vec3 col = src.rgb;
		float lum = dot(src.rgb, vec3(0.299, 0.587, 0.114));
		// 仅作用于按钮内部底面，不污染外框深炭墨线与阴影
		float interior = smoothstep(0.30, 0.56, lum);
		vec2 sp = SCREEN_UV * vec2(1920.0, 1080.0);

		// 常驻极淡右下角落印刷网点（静止态也有手账印刷质感）
		float ca = 0.70710678;
		vec2 rsp = vec2((sp.x - sp.y) * ca, (sp.x + sp.y) * ca);
		float d_dot = length(fract(rsp / dot_cell_px) - 0.5);
		float base_corner = smoothstep(0.55, 1.35, UV.x * 0.85 + UV.y * 0.55);
		float base_r = base_corner * (0.20 + 0.14 * hover_t);
		float dot_hit = (1.0 - smoothstep(base_r - 0.06, base_r + 0.05, d_dot)) * step(0.05, base_corner);
		col = mix(col, dot_tint.rgb, dot_hit * (0.07 + 0.09 * hover_t) * interior);

		// 悬停/聚焦时从左下向右上涌起的双色柔和波浪带
		if (hover_t > 0.01) {
			float phase = (reduced_motion >= 0.5) ? 0.0 : TIME * 3.2;
			float wave = sin(UV.x * 9.0 - phase) * 0.09 + sin(UV.x * 4.5 + phase * 0.6) * 0.05;
			float sweep = mix(-0.35, 1.18, hover_t);
			float dist = (UV.x * 0.75 + (1.0 - UV.y) * 0.55) - sweep + wave;
			float band_cyan = smoothstep(-0.22, -0.04, dist) * (1.0 - smoothstep(-0.04, 0.14, dist));
			float band_apricot = smoothstep(-0.08, 0.08, dist) * (1.0 - smoothstep(0.08, 0.24, dist));

			float wave_alpha = wave_strength * hover_t * interior;
			col = mix(col, wave_cyan.rgb, band_cyan * wave_alpha);
			col = mix(col, wave_apricot.rgb, band_apricot * wave_alpha * 0.9);
			// 清晰整体高光提亮反馈（主按钮可调高 rim_boost）
			col += vec3(rim_boost * 1.0, rim_boost * 0.95, rim_boost * 0.78) * hover_t * interior;
		}
		COLOR = vec4(clamp(col, 0.0, 1.0), src.a);
	}
}
