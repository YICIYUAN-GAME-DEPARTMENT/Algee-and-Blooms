shader_type spatial;
render_mode cull_back, diffuse_toon, specular_disabled;

// V3 绘本化地形着色器：2-3 阶偏色 MToon 阴影（禁纯黑）+ 世界空间水彩晕染 + 微纸纹 + 低对比格缝线。
// 同时兼容 Forward+ / Mobile / Compatibility。

uniform vec4 base_color : source_color = vec4(0.68, 0.72, 0.62, 1.0);
uniform vec4 shadow_tint : source_color = vec4(0.165, 0.200, 0.157, 1.0);
uniform vec4 sun_tint : source_color = vec4(1.0, 0.96, 0.88, 1.0);
uniform vec4 wash_warm : source_color = vec4(1.04, 1.01, 0.94, 1.0);
uniform vec4 wash_cool : source_color = vec4(0.92, 0.97, 1.02, 1.0);
uniform float wash_strength : hint_range(0.0, 0.4) = 0.08;
uniform float wash_scale = 0.12;
uniform float paper_strength : hint_range(0.0, 0.2) = 0.045;
uniform float grid_line_strength : hint_range(0.0, 0.4) = 0.08;
uniform vec4 grid_line_color : source_color = vec4(0.24, 0.27, 0.23, 1.0);
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D albedo_tex : source_color, repeat_enable, filter_linear_mipmap;
uniform bool use_albedo_tex = false;
uniform float uv_scale = 0.5;

varying vec3 v_world_pos;
varying vec3 v_world_normal;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 col = base_color.rgb;
	if (use_albedo_tex) {
		vec2 tex_uv = v_world_pos.xz * uv_scale;
		if (abs(v_world_normal.y) < 0.5) {
			tex_uv = vec2(v_world_pos.x + v_world_pos.z, v_world_pos.y) * uv_scale;
		}
		col *= texture(albedo_tex, tex_uv).rgb;
	}

	vec3 n = texture(noise_tex, v_world_pos.xz * wash_scale).rgb;
	vec3 n_paper = texture(noise_tex, v_world_pos.xz * 0.55).rgb;
	vec3 wash = mix(wash_cool.rgb, wash_warm.rgb, smoothstep(0.25, 0.78, n.r));
	col *= mix(vec3(1.0), wash, wash_strength);
	col *= 1.0 + (n_paper.b - 0.5) * paper_strength * 2.0;

	// 仅在顶面（逻辑地板）绘制极细低对比格缝线，强化解谜判格可读性
	if (v_world_normal.y > 0.7 && grid_line_strength > 0.001) {
		vec2 cell_uv = abs(fract(v_world_pos.xz + 0.5) - 0.5);
		float edge_d = max(cell_uv.x, cell_uv.y);
		float line_mask = smoothstep(0.478, 0.495, edge_d);
		col = mix(col, grid_line_color.rgb, line_mask * grid_line_strength);
	} else if (v_world_normal.y < 0.5) {
		// 立面（坑壁/桥侧）略压暗以拉开顶面与边界纵深
		float depth_shade = clamp(0.84 + 0.14 * smoothstep(-1.0, 1.0, v_world_pos.y), 0.70, 0.98);
		col *= depth_shade;
	}

	ALBEDO = col;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
}

void light() {
	float ndl = max(dot(NORMAL, LIGHT), 0.0) * ATTENUATION;
	float band = smoothstep(0.08, 0.18, ndl) * 0.55 + smoothstep(0.46, 0.58, ndl) * 0.45;
	vec3 lit = LIGHT_COLOR * sun_tint.rgb;
	vec3 shade = mix(shadow_tint.rgb * 1.45, vec3(1.0), band);
	DIFFUSE_LIGHT += mix(shade, shade * (0.88 + 0.18 * lit), 0.7);
}
