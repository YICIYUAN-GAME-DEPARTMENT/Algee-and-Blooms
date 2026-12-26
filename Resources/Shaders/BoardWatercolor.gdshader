shader_type canvas_item;

// 世界空间宏观水彩晕染 + 统一细腻水彩纸纹 + 可选 Splatmap 双材质草土水彩混合。
uniform vec4 wash_tint_warm : source_color = vec4(1.04, 1.01, 0.94, 1.0);
uniform vec4 wash_tint_cool : source_color = vec4(0.94, 0.98, 1.03, 1.0);
uniform float wash_strength : hint_range(0.0, 0.25) = 0.065;
uniform float wash_scale : hint_range(0.0005, 0.01) = 0.0022;
uniform float paper_strength : hint_range(0.0, 0.2) = 0.045;
uniform float paper_scale : hint_range(0.01, 0.5) = 0.085;

// 第 1 幕等土坪 × 草径 Splatmap 混合参数（grass_blend_enabled=0 时完全退回纯水彩晕染）
uniform float grass_blend_enabled : hint_range(0.0, 1.0) = 0.0;
uniform sampler2D grass_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D splat_tex : repeat_disable, filter_linear;
uniform vec2 splat_origin_world = vec2(0.0, 0.0);
uniform vec2 splat_size_world = vec2(960.0, 960.0);
uniform float grass_tex_scale : hint_range(0.0005, 0.02) = 0.0036;
uniform float grass_edge_softness : hint_range(0.02, 0.4) = 0.075;

// 不可走障碍格底板圆润水彩压暗（复用 splat_tex.g 模糊距离场，零额外节点与 DrawCall）
uniform float obs_shade_enabled : hint_range(0.0, 1.0) = 0.0;
uniform vec4 obs_shade_color : source_color = vec4(0.14, 0.19, 0.14, 1.0);
uniform float obs_shade_strength : hint_range(0.0, 0.8) = 0.34;

// 第 2 幕高架中心线引导宽马路 + 专用硬边路沿石条带（road_enabled=0 时完全退回原有管线）
uniform float road_enabled : hint_range(0.0, 1.0) = 0.0;
uniform int road_pt_count : hint_range(0, 24) = 0;
uniform vec2 road_pts[24];
uniform float road_s[24];
uniform float road_half_width = 144.0;
uniform float road_curb_width = 20.0;
uniform int road_lane_count : hint_range(2, 4) = 2;
uniform float road_lane_width = 144.0;
uniform sampler2D road_asphalt_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D road_curb_tex : repeat_enable, filter_linear_mipmap;
uniform float road_asphalt_scale = 0.0035;
uniform float road_curb_len = 96.0;
uniform sampler2D road_deck_mask_tex : repeat_disable, filter_linear;
uniform vec2 road_mask_origin_world = vec2(0.0, 0.0);
uniform vec2 road_mask_size_world = vec2(960.0, 960.0);

varying vec2 v_world_pos;

float hash21(vec2 p) {
	vec2 q = fract(p * vec2(123.34, 456.21));
	q += dot(q, q + 45.32);
	return fract(q.x * q.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm2(vec2 p) {
	float v = 0.0;
	v += 0.65 * value_noise(p);
	v += 0.35 * value_noise(p * 2.07 + vec2(17.3, 9.2));
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	vec4 tex = texture(TEXTURE, UV);
	vec3 base_rgb = COLOR.rgb;

	if (grass_blend_enabled > 0.5 || obs_shade_enabled > 0.5) {
		vec2 splat_uv = clamp((v_world_pos - splat_origin_world) / max(splat_size_world, vec2(1.0)), vec2(0.001), vec2(0.999));
		vec2 rot_p = vec2(v_world_pos.x * 0.7071 - v_world_pos.y * 0.7071,
		                  v_world_pos.x * 0.7071 + v_world_pos.y * 0.7071);

		if (grass_blend_enabled > 0.5) {
			float base_lum = dot(tex.rgb, vec3(0.2126, 0.7152, 0.0722));
			// 保护外缘深褐土石悬崖断面与炭墨描边，仅在浅亮土坪顶面混入草坪
			float soil_mask = smoothstep(0.54, 0.65, base_lum);
			float raw_w = texture(splat_tex, splat_uv).r;

			float macro_wobble = (fbm2(v_world_pos * 0.011) - 0.5) * 0.24
			                   + (fbm2(rot_p * 0.019 + vec2(7.3, 13.1)) - 0.5) * 0.14;
			float blade_fuzz = (value_noise(rot_p * 0.045 + vec2(3.7, 9.2)) - 0.5) * 0.08;
			float w = raw_w + macro_wobble + blade_fuzz;

			float blend = smoothstep(0.50 - grass_edge_softness, 0.50 + grass_edge_softness, w) * soil_mask * grass_blend_enabled;
			vec3 grass_rgb = texture(grass_tex, v_world_pos * grass_tex_scale).rgb;
			// 水彩湿边轻微沉淀（柔和暗化交界 ~7%）
			float edge_pool = sin(blend * 3.14159) * 0.070;
			base_rgb = mix(base_rgb, grass_rgb, blend) * (1.0 - edge_pool);
		}
	}

	if (road_enabled > 0.5 && road_pt_count >= 2) {
		vec2 mask_uv = clamp((v_world_pos - road_mask_origin_world) / max(road_mask_size_world, vec2(1.0)), vec2(0.001), vec2(0.999));
		float deck_raw = texture(road_deck_mask_tex, mask_uv).r;
		float crack_wob = (value_noise(v_world_pos * 0.045) - 0.5) * 0.18;
		float deck_mask = smoothstep(0.32, 0.58, deck_raw + crack_wob) * step(0.10, tex.a);
		// 仅在浅亮水泥顶面铺道路，保护南缘深色断桥截面与粗炭墨外描边
		float top_lum = dot(tex.rgb, vec3(0.2126, 0.7152, 0.0722));
		deck_mask *= smoothstep(0.46, 0.56, top_lum);

		if (deck_mask > 0.005) {
			float best_d2 = 1e20;
			float best_s = 0.0;
			for (int i = 0; i < 23; i++) {
				if (i >= road_pt_count - 1) {
					break;
				}
				vec2 a = road_pts[i];
				vec2 b = road_pts[i + 1];
				vec2 ab = b - a;
				float ab2 = max(dot(ab, ab), 0.0001);
				float t = clamp(dot(v_world_pos - a, ab) / ab2, 0.0, 1.0);
				vec2 closest = a + ab * t;
				vec2 diff = v_world_pos - closest;
				float d2 = dot(diff, diff);
				if (d2 < best_d2) {
					best_d2 = d2;
					best_s = road_s[i] + t * (road_s[i + 1] - road_s[i]);
				}
			}
			float dist = sqrt(best_d2);
			float wob = (fbm2(v_world_pos * 0.028) - 0.5) * 2.8;
			float d_wob = dist + wob;
			float curb_outer = road_half_width + road_curb_width;

			vec3 ink_col = vec3(0.157, 0.188, 0.180); // #28302E
			vec3 road_rgb = base_rgb;

			// 1. 柏油车行道 + 极淡 96px 格感伸缩缝 + 剥落双黄线 / 白色车道虚线
			if (d_wob <= road_half_width + 1.5) {
				vec3 asphalt = texture(road_asphalt_tex, v_world_pos * road_asphalt_scale).rgb;
				vec2 gcell = abs(fract(v_world_pos / 96.0 + 0.5) - 0.5) * 96.0;
				float gline = (1.0 - smoothstep(0.0, 1.8, min(gcell.x, gcell.y)));
				asphalt *= (1.0 - gline * 0.045);

				// 剥落感噪声（保持废墟风化质感）
				float wear = smoothstep(0.28, 0.62, fbm2(v_world_pos * 0.036 + vec2(5.1, 12.7)));
				float paint_alpha = mix(0.22, 0.72, wear);

				// 中央双黄线（#C9A958）
				float dy_center = min(abs(d_wob - 5.2), abs(d_wob + 5.2));
				float yellow_line = 1.0 - smoothstep(1.8, 3.0, dy_center);
				vec3 yellow_col = vec3(0.788, 0.663, 0.345);
				asphalt = mix(asphalt, yellow_col, yellow_line * paint_alpha * 0.85);

				// 四车道时在 |d| = road_lane_width 绘制剥落白色虚线
				if (road_lane_count >= 4) {
					float lane_div = abs(d_wob - road_lane_width);
					float dash = step(0.0, sin(best_s * 0.042));
					float white_dash = (1.0 - smoothstep(1.6, 2.8, lane_div)) * dash;
					vec3 white_col = vec3(0.86, 0.85, 0.80);
					asphalt = mix(asphalt, white_col, white_dash * paint_alpha * 0.72);
				}

				// 靠路肩极淡白边线
				float edge_line = 1.0 - smoothstep(1.4, 2.6, abs(d_wob - (road_half_width - 10.0)));
				asphalt = mix(asphalt, vec3(0.83, 0.82, 0.78), edge_line * paint_alpha * 0.42);

				// 路沿石内侧排水沟微影（0..10px）
				float gutter = 1.0 - smoothstep(0.0, 10.0, road_half_width - d_wob);
				asphalt *= (1.0 - gutter * 0.16);
				road_rgb = asphalt;
			}

			// 2. 专用硬边路沿石 / 路肩条带
			float in_curb = smoothstep(road_half_width - 1.2, road_half_width + 0.8, d_wob)
			              * (1.0 - smoothstep(curb_outer - 0.8, curb_outer + 1.2, d_wob));
			if (in_curb > 0.005) {
				float u_curb = best_s / max(road_curb_len, 16.0);
				float v_curb = clamp((d_wob - road_half_width) / max(road_curb_width, 1.0), 0.02, 0.98);
				vec3 curb_rgb = texture(road_curb_tex, vec2(u_curb, v_curb)).rgb;
				road_rgb = mix(road_rgb, curb_rgb, in_curb);
			}

			// 3. 路沿石外侧接触暗影（方砖上 0..8px）
			float outer_sh = step(curb_outer, d_wob) * (1.0 - smoothstep(curb_outer, curb_outer + 8.5, d_wob));
			road_rgb *= (1.0 - outer_sh * 0.16);

			// 4. 炭墨硬边内外描线（修长路沿石轻描边）
			float inner_ink = 1.0 - smoothstep(0.7, 1.7, abs(d_wob - road_half_width));
			float outer_ink = 1.0 - smoothstep(0.7, 1.6, abs(d_wob - curb_outer));
			road_rgb = mix(road_rgb, ink_col, clamp(max(inner_ink * 0.64, outer_ink * 0.52), 0.0, 0.72));

			base_rgb = mix(base_rgb, road_rgb, deck_mask);
		}
	}

	if (obs_shade_enabled > 0.5) {
		vec2 splat_uv = clamp((v_world_pos - splat_origin_world) / max(splat_size_world, vec2(1.0)), vec2(0.001), vec2(0.999));
		vec2 rot_p = vec2(v_world_pos.x * 0.7071 - v_world_pos.y * 0.7071,
		                  v_world_pos.x * 0.7071 + v_world_pos.y * 0.7071);
		float obs_raw = texture(splat_tex, splat_uv).g;
		float obs_noise = (fbm2(rot_p * 0.024 + vec2(11.3, 5.7)) - 0.5) * 0.14;
		float obs_mask = smoothstep(0.38, 0.74, obs_raw + obs_noise) * obs_shade_enabled;
		vec3 shaded_rgb = mix(base_rgb * 0.52, obs_shade_color.rgb, 0.32);
		base_rgb = mix(base_rgb, shaded_rgb, obs_mask * obs_shade_strength);
	}

	float wash_n = fbm2(v_world_pos * wash_scale);
	float wash_mix = smoothstep(0.22, 0.78, wash_n);
	vec3 wash_tint = mix(wash_tint_cool.rgb, wash_tint_warm.rgb, wash_mix);

	// 在默认 wash_strength=0.065 时产生约 ±5%–8% 的冷暖色移与柔和水渍明暗变化
	float strength_norm = clamp(wash_strength / 0.065, 0.0, 3.85);
	vec3 tint_factor = mix(vec3(1.0), wash_tint, clamp(strength_norm * 0.85, 0.0, 1.5));
	float value_pooling = 1.0 + (wash_n - 0.5) * 1.4 * wash_strength;

	// 世界空间细颗粒水彩纸纹（双八度值噪声）
	float grain_a = value_noise(v_world_pos * paper_scale);
	float grain_b = value_noise(v_world_pos * paper_scale * 2.31 + vec2(31.7, 14.9));
	float paper = ((grain_a * 0.6 + grain_b * 0.4) - 0.5) * 2.0;
	float paper_mod = 1.0 + paper * paper_strength;

	COLOR.rgb = clamp(base_rgb * tint_factor * value_pooling * paper_mod, vec3(0.0), vec3(1.0));
}
