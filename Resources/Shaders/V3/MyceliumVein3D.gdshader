shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, unshaded, shadows_disabled;

// ============================================================================
// MyceliumVein3D.gdshader — 机关 A1 立体半管荧光菌丝脉络着色器
// ----------------------------------------------------------------------------
// · UV.x = 沿脉络从踏板(0)流向目标菌苞(1)的归一化弧长；
// · UV.y = 半管截面拱高（0=贴地边缘, 1=顶部脊线）；
// · COLOR.rgb = 分组荧光色；COLOR.a > 0.5 表示未触发（定向流光），<= 0.5 表示已触发（暗淡休眠）。
// ============================================================================

uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;
uniform float pulse_speed = 1.25;
uniform float pulse_density = 4.2;

void fragment() {
	vec3 base_col = COLOR.rgb;
	float active_flag = step(0.45, COLOR.a);
	float t = (reduced_motion > 0.5) ? 0.0 : TIME * pulse_speed;

	// 从踏板(UV.x=0)流向目标花苞(UV.x=1)的定向高亮孢子脉冲点
	float wave_pos = fract(UV.x * pulse_density - t);
	float pulse = smoothstep(0.55, 0.92, wave_pos) * smoothstep(1.0, 0.94, wave_pos);
	float ridge = smoothstep(0.0, 0.85, UV.y);

	vec3 lit_col = mix(base_col * 0.72, base_col * 1.25 + vec3(0.18), ridge * 0.65);
	lit_col += (base_col * 0.55 + vec3(0.32)) * pulse * active_flag;

	float out_alpha = mix(0.24, clamp(0.68 + ridge * 0.24 + pulse * 0.22, 0.0, 0.96), active_flag);
	ALBEDO = lit_col;
	ALPHA = out_alpha;
}
