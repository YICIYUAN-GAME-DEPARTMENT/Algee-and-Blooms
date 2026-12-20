shader_type canvas_item;

// 方案 A · 全屏场景切换「圆形孔版网点波浪转场」
// progress=0 完全透明；progress=1 完全遮蔽；reduced_motion=1 时改为平滑淡入淡出。
uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform float dot_cell_px : hint_range(16.0, 72.0) = 36.0;
uniform vec4 fill_color : source_color = vec4(0.102, 0.153, 0.137, 1.0);
uniform vec4 rim_color : source_color = vec4(0.271, 0.847, 0.91, 1.0);
uniform float invert : hint_range(0.0, 1.0) = 0.0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	if (progress <= 0.001) {
		COLOR = vec4(0.0);
	} else if (reduced_motion >= 0.5) {
		COLOR = vec4(fill_color.rgb, clamp(progress, 0.0, 1.0));
	} else {
		vec2 screen_px = SCREEN_UV * vec2(1920.0, 1080.0);
		vec2 cell_id = floor(screen_px / dot_cell_px);
		vec2 cell_uv = fract(screen_px / dot_cell_px) - 0.5;
		float d = length(cell_uv);

		float x_wave = (invert < 0.5) ? SCREEN_UV.x : (1.0 - SCREEN_UV.x);
		float diag = x_wave * 0.78 + SCREEN_UV.y * 0.22;
		float local_t = clamp(progress * 1.65 - diag * 0.65, 0.0, 1.0);
		float radius = local_t * 0.82;

		float fill_mask = 1.0 - smoothstep(radius - 0.03, radius + 0.02, d);
		float rim_mask = smoothstep(radius - 0.09, radius - 0.03, d) * (1.0 - smoothstep(radius - 0.03, radius + 0.02, d)) * step(0.04, local_t) * step(local_t, 0.94);

		vec3 col = mix(fill_color.rgb, rim_color.rgb, rim_mask * 0.65);
		COLOR = vec4(col, fill_mask);
	}
}
