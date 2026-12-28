shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, blend_mix;

// V3 第 3 幕连通域 SDF 拓扑水泊着色器（零 SSR / 零平面反射）：
// 采样整盘平滑 SDF 贴图（R=水泊平滑场 / G=北侧高物假倒影 / B=地板硬裁切），
// 分层渲染：湿润暗边晕圈 → 手绘泡沫岸线 → 浅水透砖缝 → 深水青灰天光反光 + 阿吉踩水扩散涟漪。

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform sampler2D sdf_tex : filter_linear;
uniform vec2 sdf_origin_world = vec2(-1.5, -1.5);
uniform vec2 sdf_size_world = vec2(12.0, 12.0);
uniform vec4 wet_rim_color : source_color = vec4(0.14, 0.21, 0.25, 0.44);
uniform vec4 water_shallow : source_color = vec4(0.28, 0.45, 0.52, 0.62);
uniform vec4 water_deep : source_color = vec4(0.16, 0.30, 0.38, 0.80);
uniform vec4 sky_sheen : source_color = vec4(0.72, 0.88, 0.94, 0.94);
uniform vec4 foam_color : source_color = vec4(0.78, 0.91, 0.95, 0.88);
uniform float water_time = 0.0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;
uniform vec4 ripple_0 = vec4(0.0, 0.0, -100.0, 0.0);
uniform vec4 ripple_1 = vec4(0.0, 0.0, -100.0, 0.0);

varying vec3 v_world_pos;

float eval_ripple(vec2 p_xz, vec4 rip, float now_t) {
	if (rip.w < 0.5) {
		return 0.0;
	}
	float age = now_t - rip.z;
	if (age < 0.0 || age > 1.25) {
		return 0.0;
	}
	float dist = length(p_xz - rip.xy);
	float r1 = age * 0.95;
	float r2 = max(0.0, (age - 0.16) * 0.90);
	float ring1 = 1.0 - smoothstep(0.015, 0.055, abs(dist - r1));
	float ring2 = (age > 0.16) ? (1.0 - smoothstep(0.012, 0.048, abs(dist - r2))) * 0.65 : 0.0;
	float fade = 1.0 - smoothstep(0.55, 1.25, age);
	return max(ring1, ring2) * fade;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 sdf_uv = (v_world_pos.xz - sdf_origin_world) / max(sdf_size_world, vec2(0.001));
	if (sdf_uv.x < 0.0 || sdf_uv.x > 1.0 || sdf_uv.y < 0.0 || sdf_uv.y > 1.0) {
		discard;
	}
	vec3 field = texture(sdf_tex, sdf_uv).rgb;
	float floor_clip = smoothstep(0.35, 0.72, field.b);
	if (floor_clip < 0.02) {
		discard;
	}

	float t = water_time * (1.0 - reduced_motion);
	float edge_n = texture(noise_tex, v_world_pos.xz * 0.44).r - 0.5;
	float sdf = field.r + edge_n * 0.11;

	// 1. 干地直接跳过
	if (sdf < 0.24) {
		discard;
	}

	// 2. 柔和湿润边过渡（杜绝厚实白边造成的「不可通行水域」错觉）
	float wet_mask = smoothstep(0.20, 0.46, sdf);
	float body_mask = smoothstep(0.40, 0.62, sdf);
	float depth_t = smoothstep(0.48, 0.88, sdf);

	// 3. 低频缓动水波与轻柔天光反光带
	float wave_a = texture(noise_tex, v_world_pos.xz * 0.52 + vec2(t * 0.042, -t * 0.030)).r;
	float wave_b = texture(noise_tex, v_world_pos.xz * 0.88 + vec2(-t * 0.026, t * 0.036)).r;
	float wave = (wave_a + wave_b) * 0.5;

	float sky_coord = v_world_pos.x * 0.62 + v_world_pos.z * 0.46 + (wave - 0.5) * 0.90;
	float sheen = smoothstep(0.68, 0.88, sin(sky_coord * 2.8) * 0.5 + 0.5);
	float sparkle = smoothstep(0.80, 0.93, wave) * 0.22;

	// 4. 北侧障碍/墙体清透假倒影（G 通道驱动，让地板纹理与格线依然清晰可读）
	float refl_mask = field.g * smoothstep(0.52, 0.76, sdf);
	vec3 water_col = mix(water_shallow.rgb, water_deep.rgb, depth_t);
	water_col = mix(water_col, vec3(0.14, 0.20, 0.24), refl_mask * 0.28);
	water_col = mix(water_col, sky_sheen.rgb, clamp(sheen * 0.26 + sparkle, 0.0, 0.42) * (1.0 - refl_mask * 0.45));

	// 5. 极淡湿润反光细边 + 清透踩水扩散涟漪（提醒玩家这是可踏过的浅雨水膜）
	float shoreline = smoothstep(0.42, 0.50, sdf) * (1.0 - smoothstep(0.50, 0.60, sdf));
	float rip = max(eval_ripple(v_world_pos.xz, ripple_0, water_time), eval_ripple(v_world_pos.xz, ripple_1, water_time));
	water_col = mix(water_col, foam_color.rgb, clamp(shoreline * 0.16 + rip * 0.68 * body_mask, 0.0, 0.72));

	vec3 final_col = mix(wet_rim_color.rgb, water_col, body_mask);
	float water_alpha = mix(water_shallow.a, water_deep.a, depth_t);
	water_alpha = clamp(water_alpha + shoreline * 0.05, 0.0, 0.42);
	float final_alpha = clamp(mix(wet_rim_color.a * wet_mask, water_alpha, body_mask) + rip * 0.30 * body_mask, 0.0, 0.72) * floor_clip;

	ALBEDO = final_col;
	ALPHA = final_alpha;
}
