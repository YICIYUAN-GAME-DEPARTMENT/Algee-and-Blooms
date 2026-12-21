shader_type canvas_item;

// 方案 A · 孔版纸纹 + 屏幕空间锐利方格纸 + 角落斜向网点（Halftone）+ 轻微手绘沸腾线（Line Boil）
// 全部按真实像素/UV 计算，任意尺寸缩放绝不拉糊方格、无摩尔纹，响应 reduced_motion。
uniform float dot_opacity : hint_range(0.0, 0.35) = 0.11;
uniform float dot_cell_px : hint_range(4.0, 20.0) = 9.0;
uniform vec4 dot_color : source_color = vec4(0.157, 0.188, 0.18, 1.0);
uniform vec4 accent_dot_color : source_color = vec4(0.271, 0.847, 0.91, 1.0);
uniform float grain_strength : hint_range(0.0, 0.08) = 0.020;
uniform float corner_spread : hint_range(0.15, 0.9) = 0.46;
uniform float grid_opacity : hint_range(0.0, 0.20) = 0.0;
uniform float grid_cell_px : hint_range(16.0, 72.0) = 36.0;
uniform vec4 grid_color : source_color = vec4(0.32, 0.36, 0.32, 1.0);
uniform float boil_amp_px : hint_range(0.0, 1.5) = 0.0;
uniform float boil_fps : hint_range(1.0, 8.0) = 4.5;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

float hash21(vec2 p) {
	vec2 q = fract(p * vec2(127.1, 311.7));
	q += dot(q, q + 34.23);
	return fract(q.x * q.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

void fragment() {
	vec2 uv = UV;
	if (reduced_motion < 0.5 && boil_amp_px > 0.01) {
		float step_t = floor(TIME * boil_fps);
		vec2 px = max(TEXTURE_PIXEL_SIZE, vec2(0.0001));
		float nx = value_noise(uv / px * 0.09 + vec2(step_t * 3.1, step_t * 1.7)) - 0.5;
		float ny = value_noise(uv / px * 0.09 + vec2(step_t * 2.3 + 11.7, step_t * 4.3)) - 0.5;
		uv = clamp(uv + vec2(nx, ny) * boil_amp_px * px, px * 0.5, vec2(1.0) - px * 0.5);
	}

	vec4 src = texture(TEXTURE, uv) * COLOR;
	if (src.a < 0.01) {
		COLOR = src;
	} else {
		// 细腻水彩纸纹（屏幕空间坐标，不随拉伸变形）
		vec2 sp = SCREEN_UV * vec2(1920.0, 1080.0);
		float grain = (value_noise(sp * 0.24) - 0.5) * 0.65 + (hash21(floor(sp * 0.6)) - 0.5) * 0.35;
		vec3 col = src.rgb + vec3(grain * grain_strength);

		// 只在较亮纸面内叠方格与网点，避免盖脏深炭墨描边
		float lum = dot(src.rgb, vec3(0.299, 0.587, 0.114));
		float paper_mask = smoothstep(0.32, 0.62, lum);

		// 锐利程序化科考方格纸线（固定 36x36px，永不随面板尺寸拉糊）
		if (grid_opacity > 0.001) {
			vec2 gcell = mod(sp, grid_cell_px);
			float gx = step(gcell.x, 1.0);
			float gy = step(gcell.y, 1.0);
			float gline = max(gx, gy);
			col = mix(col, grid_color.rgb, gline * grid_opacity * paper_mask);
		}

		// 45° 旋转斜向孔版网点（仅集中在对角角落，中心区域保持文字极致清晰）
		float ca = 0.70710678;
		float sa = 0.70710678;
		vec2 rsp = vec2(sp.x * ca - sp.y * sa, sp.x * sa + sp.y * ca);
		vec2 cell = fract(rsp / dot_cell_px) - 0.5;
		float d_dot = length(cell);

		float corner_tl = 1.0 - smoothstep(0.0, corner_spread, length(UV - vec2(0.0, 0.0)));
		float corner_br = 1.0 - smoothstep(0.0, corner_spread, length(UV - vec2(1.0, 1.0)));
		float corner_tr = 1.0 - smoothstep(0.0, corner_spread * 0.85, length(UV - vec2(1.0, 0.0)));
		float density = clamp(max(corner_tl * 0.85, corner_br * 0.95) + corner_tr * 0.35, 0.0, 1.0);
		float dot_r = density * 0.34;
		float dot_hit = (1.0 - smoothstep(dot_r - 0.06, dot_r + 0.05, d_dot)) * step(0.08, density);

		vec3 chosen_dot = (corner_tr > corner_br * 0.9 && corner_tr > corner_tl) ? accent_dot_color.rgb : dot_color.rgb;
		col = mix(col, chosen_dot, dot_hit * dot_opacity * paper_mask * (0.4 + 0.6 * density));
		COLOR = vec4(col, src.a);
	}
}
