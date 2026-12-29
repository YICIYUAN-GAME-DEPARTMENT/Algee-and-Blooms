shader_type spatial;
render_mode cull_back, diffuse_toon, specular_disabled, ambient_light_disabled;

// V3 绘本化 4 幕地形与壳体着色器（对齐真 MToon 冷暖硬阴影 + 整盘 SDF 墙根 AO & 坑洞破损退化）。
// - act_style: 1=密林石板苔藓 | 2=高架水泥碎石与坑洞剥落 | 3=地铁复古2x2瓷砖 | 4=档案库洁净水磨石与隐约导管
// - surface_sdf_tex: R=距暴露边/墙距离 | G=距障碍/墙聚苔权重 | B=距坑洞/断崖破损退化强度

uniform int act_style : hint_range(1, 4) = 1;
uniform vec4 base_color : source_color = vec4(0.68, 0.72, 0.62, 1.0);
uniform vec4 shadow_tint : source_color = vec4(0.165, 0.200, 0.157, 1.0);
uniform vec4 sun_tint : source_color = vec4(1.0, 0.96, 0.88, 1.0);
uniform float shading_toony : hint_range(0.0, 0.995) = 0.96;
uniform float shading_shift : hint_range(-1.0, 1.0) = 0.02;
uniform vec4 wash_warm : source_color = vec4(1.04, 1.01, 0.94, 1.0);
uniform vec4 wash_cool : source_color = vec4(0.92, 0.97, 1.02, 1.0);
uniform float wash_strength : hint_range(0.0, 0.4) = 0.08;
uniform float wash_scale = 0.12;
uniform float paper_strength : hint_range(0.0, 0.2) = 0.045;
uniform float grid_line_strength : hint_range(0.0, 0.4) = 0.0;
uniform float checker_strength : hint_range(0.0, 0.12) = 0.0;
uniform vec4 grid_line_color : source_color = vec4(0.24, 0.27, 0.23, 1.0);
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D albedo_tex : source_color, repeat_enable, filter_linear_mipmap;
uniform bool use_albedo_tex = false;
uniform float albedo_tex_strength : hint_range(0.0, 1.0) = 0.85;
uniform bool use_vertex_color = false;
uniform float uv_scale = 0.5;
uniform sampler2D surface_sdf_tex : filter_linear;
uniform vec2 sdf_origin_world = vec2(-1.5, -1.5);
uniform vec2 sdf_size_world = vec2(12.0, 12.0);
uniform bool use_surface_sdf = false;

varying vec3 v_world_pos;
varying vec3 v_world_normal;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

void fragment() {
	vec3 col = base_color.rgb;
	if (use_vertex_color) {
		col *= COLOR.rgb;
	}
	if (use_albedo_tex) {
		vec2 tex_uv = v_world_pos.xz * uv_scale;
		if (abs(v_world_normal.y) < 0.5) {
			tex_uv = vec2(v_world_pos.x + v_world_pos.z, v_world_pos.y) * uv_scale;
		}
		vec3 tex_col = texture(albedo_tex, tex_uv).rgb;
		if (use_vertex_color) {
			// 外围地形与巨构保留顶点色分区，叠入亮度归一化的水彩笔触肌理，绝不压暗溪水与远景
			float luma = max(dot(tex_col, vec3(0.299, 0.587, 0.114)), 0.18);
			vec3 detail = clamp(tex_col / luma, vec3(0.76), vec3(1.24));
			col *= mix(vec3(1.0), detail, albedo_tex_strength * 0.72);
		} else {
			// 棋盘可走地板直接呈现平光水彩底图，并轻微承接子场景主色温，避免二次相乘变暗
			vec3 balanced = tex_col * mix(vec3(1.0), base_color.rgb * 1.32, 0.28);
			col = mix(col, balanced, albedo_tex_strength);
		}
	}

	vec3 n = texture(noise_tex, v_world_pos.xz * wash_scale).rgb;
	vec3 n_detail = texture(noise_tex, v_world_pos.xz * 0.65).rgb;
	vec3 wash = mix(wash_cool.rgb, wash_warm.rgb, smoothstep(0.25, 0.78, n.r));
	col *= mix(vec3(1.0), wash, wash_strength);
	col *= 1.0 + (n_detail.b - 0.5) * paper_strength * 2.0;

	vec3 sdf = vec3(1.0, 0.0, 0.0);
	if (use_surface_sdf) {
		vec2 suv = (v_world_pos.xz - sdf_origin_world) / max(sdf_size_world, vec2(0.001));
		if (suv.x >= 0.0 && suv.x <= 1.0 && suv.y >= 0.0 && suv.y <= 1.0) {
			sdf = texture(surface_sdf_tex, suv).rgb;
		}
	}

	if (v_world_normal.y > 0.7) {
		// ── 分幕地板微肌理与坑洞退化 ──
		vec2 cell_uv = abs(fract(v_world_pos.xz + 0.5) - 0.5);
		float edge_d = max(cell_uv.x, cell_uv.y);
		float line_mask = smoothstep(0.468, 0.495, edge_d);
		if (checker_strength > 0.001) {
			float parity = mod(floor(v_world_pos.x + 0.5) + floor(v_world_pos.z + 0.5), 2.0);
			col *= mix(1.0 - checker_strength, 1.0 + checker_strength * 0.55, parity);
		}
		if (grid_line_strength > 0.001) {
			col = mix(col, grid_line_color.rgb, line_mask * grid_line_strength);
		}

		float hole_deg = clamp(sdf.b + (n_detail.r - 0.5) * 0.24, 0.0, 1.0);
		float crack_line = 1.0 - smoothstep(0.0, 0.08, abs(n_detail.g - 0.50));

		if (act_style == 1) {
			// 第 1 幕密林：墙根/障碍周遭苔藓自然晕染 + 洞口边缘松土暗色
			float moss_w = smoothstep(0.32, 0.78, sdf.g + (n.g - 0.5) * 0.34);
			col = mix(col, vec3(0.46, 0.58, 0.40), moss_w * 0.46);
			col = mix(col, vec3(0.40, 0.35, 0.27), smoothstep(0.32, 0.78, hole_deg) * 0.52);
		} else if (act_style == 2) {
			// 第 2 幕高架：水泥缩缝 + 坑洞周边混凝土剥落碎石与放射微裂纹
			float spall = smoothstep(0.30, 0.76, hole_deg);
			col = mix(col, vec3(0.56, 0.57, 0.55), spall * 0.55);
			col = mix(col, vec3(0.24, 0.27, 0.28), spall * crack_line * 0.58);
		} else if (act_style == 3) {
			// 第 3 幕地铁：2×2 复古错缝小瓷砖 + 洞口碎砖暗渍
			vec2 tile2 = abs(fract(v_world_pos.xz * 2.0) - 0.5);
			float sub_seam = smoothstep(0.465, 0.495, max(tile2.x, tile2.y));
			col = mix(col, vec3(0.36, 0.44, 0.47), sub_seam * 0.14);
			float chip = smoothstep(0.34, 0.78, hole_deg);
			col = mix(col, vec3(0.30, 0.36, 0.39), chip * (0.45 + crack_line * 0.35));
		} else {
			// 第 4 幕档案库：洁净室大块地砖 + 隐约嵌入地面淡青导管线 + 洞口翘板暗缘
			float conduit_x = 1.0 - smoothstep(0.015, 0.040, abs(fract(v_world_pos.x * 0.25 + 0.5) - 0.5));
			float conduit_z = 1.0 - smoothstep(0.015, 0.040, abs(fract(v_world_pos.z * 0.25 + 0.5) - 0.5));
			col = mix(col, vec3(0.55, 0.76, 0.80), max(conduit_x, conduit_z) * 0.14);
			col = mix(col, vec3(0.42, 0.48, 0.52), smoothstep(0.34, 0.78, hole_deg) * 0.48);
		}

		// 通用墙根柔和 Contact AO（R 通道近边缘压暗）
		float wall_ao = (1.0 - smoothstep(0.05, 0.42, sdf.r)) * 0.16;
		col *= (1.0 - wall_ao);
	} else if (v_world_normal.y < 0.5) {
		// ── 分幕立面（坑壁/桥侧）雕刻分层材质 ──
		float depth_shade = clamp(0.84 + 0.14 * smoothstep(-1.0, 1.0, v_world_pos.y), 0.68, 0.98);
		col *= depth_shade;
		if (act_style == 1) {
			// 密林坑壁：顶层深苔草檐 → 中层暖褐土岩 → 根部暗湿泥
			float top_moss = smoothstep(0.95, 1.25, v_world_pos.y);
			float low_mud = 1.0 - smoothstep(0.0, 0.38, v_world_pos.y);
			col = mix(col, vec3(0.33, 0.44, 0.29), top_moss * 0.65);
			col = mix(col, vec3(0.31, 0.28, 0.22), low_mud * 0.42);
		} else if (act_style == 2) {
			// 高架桥侧与桥墩：横向浇筑层缝 + 纵向渗水暗纹 + 桥墩深渊垂直雾化渐隐
			float seam_y = 1.0 - smoothstep(0.0, 0.045, abs(fract(v_world_pos.y * 2.2) - 0.5));
			float streak = smoothstep(0.56, 0.80, texture(noise_tex, vec2((v_world_pos.x + v_world_pos.z) * 0.8, v_world_pos.y * 0.15)).r);
			col *= (1.0 - seam_y * 0.16 - streak * 0.14);
			float pier_mist = smoothstep(-1.4, -7.2, v_world_pos.y);
			col = mix(col, vec3(0.16, 0.21, 0.25), pier_mist * 0.72);
		} else if (act_style == 3) {
			// 地铁壁：砖缝腰线 + 底部渗水暗线
			float dado = smoothstep(0.55, 0.62, v_world_pos.y) * (1.0 - smoothstep(0.76, 0.84, v_world_pos.y));
			col = mix(col, vec3(0.28, 0.38, 0.42), dado * 0.38);
			col *= mix(0.78, 1.0, smoothstep(0.0, 0.32, v_world_pos.y));
		} else {
			// 档案库壁：竖向金属壁板缝 + 中段淡青暗槽灯带
			float panel_v = 1.0 - smoothstep(0.0, 0.035, abs(fract((v_world_pos.x + v_world_pos.z) * 0.5) - 0.5));
			float strip_y = 1.0 - smoothstep(0.0, 0.045, abs(v_world_pos.y - 0.68));
			col *= (1.0 - panel_v * 0.16);
			col = mix(col, vec3(0.62, 0.84, 0.88), strip_y * 0.42);
		}
	}

	ALBEDO = col;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
}

void light() {
	float ndl = dot(NORMAL, LIGHT);
	float feather = max(0.012, 1.0 - clamp(shading_toony, 0.0, 0.988));
	float lit_nd = smoothstep(shading_shift - feather, shading_shift + feather, ndl);
	float lit_sh = smoothstep(0.485, 0.515, ATTENUATION);
	float lit = min(lit_nd, lit_sh);
	vec3 shade_col = vec3(
		clamp(shadow_tint.r * 1.45 + 0.34, 0.38, 0.76),
		clamp(shadow_tint.g * 1.45 + 0.34, 0.38, 0.76),
		clamp(shadow_tint.b * 1.45 + 0.36, 0.40, 0.78)
	);
	DIFFUSE_LIGHT += mix(shade_col, sun_tint.rgb, lit);
}
