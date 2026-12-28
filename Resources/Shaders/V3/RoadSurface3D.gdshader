shader_type spatial;
render_mode cull_back, diffuse_toon, specular_disabled, ambient_light_disabled;

// V3 第 2 幕高架连续 SDF 光顺柏油路面着色器（1 DrawCall，彻底消除 1/4 子格弯道锯齿）：
// road_sdf_tex: R=归一化距中心线距离 d / max_d | G=归一化弧长 s / 24.0 | B=距洞口/断崖破损退化强度

uniform sampler2D road_sdf_tex : filter_linear;
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D albedo_tex : source_color, repeat_enable, filter_linear_mipmap;
uniform bool use_albedo_tex = false;
uniform float albedo_tex_strength : hint_range(0.0, 1.0) = 0.78;
uniform bool enable_crosswalks = false;
uniform float uv_scale = 0.5;
uniform vec2 sdf_origin_world = vec2(-1.5, -1.5);
uniform vec2 sdf_size_world = vec2(12.0, 12.0);
uniform float road_max_dist = 4.0;
uniform float road_half_width = 1.45;
uniform int lane_count = 2;
uniform vec4 asphalt_color : source_color = vec4(0.33, 0.36, 0.39, 1.0);
uniform vec4 concrete_sub_color : source_color = vec4(0.58, 0.59, 0.56, 1.0);
uniform vec4 dash_color : source_color = vec4(0.82, 0.76, 0.54, 1.0);
uniform vec4 edge_line_color : source_color = vec4(0.72, 0.74, 0.72, 1.0);
uniform vec4 shadow_tint : source_color = vec4(0.122, 0.176, 0.227, 1.0);
uniform vec4 sun_tint : source_color = vec4(1.0, 0.95, 0.84, 1.0);

varying vec3 v_world_pos;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 suv = (v_world_pos.xz - sdf_origin_world) / max(sdf_size_world, vec2(0.001));
	if (suv.x < 0.0 || suv.x > 1.0 || suv.y < 0.0 || suv.y > 1.0) {
		discard;
	}
	vec3 data = texture(road_sdf_tex, suv).rgb;
	float d = data.r * road_max_dist;
	float s = data.g * 24.0;
	float hole_near = data.b;

	vec3 n = texture(noise_tex, v_world_pos.xz * 0.58).rgb;
	vec3 n_fine = texture(noise_tex, v_world_pos.xz * 1.45).rgb;

	// 距洞口破损剥落：柏油边沿出现锯齿碎裂退让，露出底层灰白水泥碎石
	float peel = smoothstep(0.32, 0.78, hole_near + (n.r - 0.5) * 0.34);
	float eff_half_w = road_half_width - peel * 0.16;
	if (d > eff_half_w) {
		discard;
	}

	vec3 col = asphalt_color.rgb * (0.94 + (n_fine.b - 0.5) * 0.12);
	if (use_albedo_tex) {
		vec3 tex_col = texture(albedo_tex, v_world_pos.xz * uv_scale).rgb;
		vec3 balanced = tex_col * mix(vec3(1.0), asphalt_color.rgb * 1.55, 0.32);
		col = mix(col, balanced, albedo_tex_strength);
	}
	// 细微车辙暗带
	float track = exp(-pow((d - road_half_width * 0.48) * 3.8, 2.0));
	col *= (1.0 - track * 0.09);

	// 光顺弯道标线（中心褪色黄虚线 + 四车道白分道线 + 路边白实线 + 2B 斑马线）
	float wear = smoothstep(0.24, 0.62, n.g);
	float in_crosswalk = 0.0;
	if (enable_crosswalks) {
		float cw_cycle = fract((s + 1.8) / 6.8) * 6.8;
		float cw_band = smoothstep(0.06, 0.12, cw_cycle) * (1.0 - smoothstep(1.18, 1.24, cw_cycle));
		float stripe = fract(d / 0.42);
		float stripe_m = smoothstep(0.14, 0.22, stripe) * (1.0 - smoothstep(0.68, 0.76, stripe));
		float cw_width = 1.0 - smoothstep(road_half_width - 0.28, road_half_width - 0.16, d);
		in_crosswalk = cw_band;
		float cw_mask = cw_band * stripe_m * cw_width * (0.76 + wear * 0.24) * (1.0 - peel * 0.85);
		col = mix(col, vec3(0.84, 0.84, 0.80), cw_mask * 0.82);
	}

	float dash_cycle = fract(s / 1.35);
	float in_dash = smoothstep(0.04, 0.09, dash_cycle) * (1.0 - smoothstep(0.50, 0.55, dash_cycle)) * (1.0 - in_crosswalk);
	float center_line = (1.0 - smoothstep(0.055, 0.090, d)) * in_dash * (0.72 + wear * 0.28);
	col = mix(col, dash_color.rgb, center_line * (1.0 - peel * 0.7));

	if (lane_count >= 4) {
		float mid_lane = (1.0 - smoothstep(0.040, 0.072, abs(d - road_half_width * 0.5))) * in_dash;
		col = mix(col, edge_line_color.rgb, mid_lane * 0.78 * (1.0 - peel * 0.7));
	}
	float side_line = smoothstep(road_half_width - 0.12, road_half_width - 0.08, d) * (1.0 - smoothstep(road_half_width - 0.04, road_half_width, d));
	col = mix(col, edge_line_color.rgb, side_line * 0.72 * (1.0 - peel * 0.8));

	// 洞口周边柏油剥落 + 放射裂缝
	float crack = 1.0 - smoothstep(0.0, 0.065, abs(n_fine.r - 0.50));
	col = mix(col, concrete_sub_color.rgb, peel * 0.75);
	col = mix(col, vec3(0.16, 0.19, 0.20), clamp(peel * crack * 0.85 + smoothstep(0.65, 0.90, hole_near) * 0.25, 0.0, 0.85));

	// 保留极淡判格辅助线
	vec2 cell_uv = abs(fract(v_world_pos.xz + 0.5) - 0.5);
	float grid_m = smoothstep(0.478, 0.496, max(cell_uv.x, cell_uv.y));
	col = mix(col, vec3(0.20, 0.23, 0.25), grid_m * 0.06);

	ALBEDO = col;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float lit_nd = smoothstep(-0.02, 0.06, ndl);
	float lit_sh = smoothstep(0.485, 0.515, ATTENUATION);
	float lit = min(lit_nd, lit_sh);
	vec3 shade_col = vec3(
		clamp(shadow_tint.r * 1.45 + 0.34, 0.38, 0.76),
		clamp(shadow_tint.g * 1.45 + 0.34, 0.38, 0.76),
		clamp(shadow_tint.b * 1.45 + 0.36, 0.40, 0.78)
	);
	DIFFUSE_LIGHT += mix(shade_col, sun_tint.rgb, lit);
}
