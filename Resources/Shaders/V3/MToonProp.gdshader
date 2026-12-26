shader_type spatial;
render_mode cull_back, diffuse_toon, specular_disabled, ambient_light_disabled;

// V3 静态无机障碍与建筑着色器（对齐 addons/Godot-MToon-Shader 硬阴影公式，支持 MultiMesh 实例色与 Dither 淡出）。
// 权威色板顶点色 × 256px 三通道结构图（R=AO / G=棱边磨白 / B=顶底接地渐变）+ 共享笔触叠纹 + Dither 遮挡淡出。

uniform vec4 base_color : source_color = vec4(0.46, 0.49, 0.48, 1.0);
uniform vec4 shadow_tint : source_color = vec4(0.165, 0.200, 0.157, 1.0);
uniform vec4 edge_wear_color : source_color = vec4(0.86, 0.85, 0.80, 1.0);
uniform vec4 sun_tint : source_color = vec4(1.0, 0.95, 0.86, 1.0);
uniform float shading_toony : hint_range(0.0, 0.995) = 0.97;
uniform float shading_shift : hint_range(-1.0, 1.0) = 0.02;
uniform sampler2D struct_tex : filter_linear_mipmap;
uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform float brush_strength : hint_range(0.0, 0.2) = 0.06;
uniform float fade_alpha : hint_range(0.0, 1.0) = 1.0;
uniform bool use_vertex_color = true;

varying vec3 v_world_pos;

float bayer4x4(vec2 frag_xy) {
	int x = int(mod(frag_xy.x, 4.0));
	int y = int(mod(frag_xy.y, 4.0));
	int idx = x + y * 4;
	float m[16] = float[16](
		0.0, 8.0, 2.0, 10.0,
		12.0, 4.0, 14.0, 6.0,
		3.0, 11.0, 1.0, 9.0,
		15.0, 7.0, 13.0, 5.0
	);
	return (m[idx] + 0.5) / 16.0;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// 屏幕空间点阵 Dither 淡出（支持实例 COLOR.a 覆盖，零透明排序开销）
	float eff_alpha = fade_alpha * (use_vertex_color ? COLOR.a : 1.0);
	if (eff_alpha < 0.995 && eff_alpha < bayer4x4(FRAGCOORD.xy)) {
		discard;
	}

	vec3 col = base_color.rgb;
	if (use_vertex_color) {
		col *= COLOR.rgb;
	}
	vec3 st = texture(struct_tex, UV).rgb;
	vec3 brush = texture(noise_tex, v_world_pos.xz * 0.45 + vec2(v_world_pos.y * 0.35)).rgb;

	// 三明治结构通道：R=缝隙 AO，G=棱边曲率磨白，B=顶底接地渐变
	col = mix(col * shadow_tint.rgb * 1.4, col, st.r);
	col = mix(col, edge_wear_color.rgb, clamp(st.g * 0.35, 0.0, 0.35));
	col *= mix(0.76, 1.04, st.b);
	col *= 1.0 + (brush.b - 0.5) * brush_strength * 2.0;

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
	vec3 shade_col = mix(vec3(0.30, 0.34, 0.32), shadow_tint.rgb * 1.60 + vec3(0.12), 0.78);
	DIFFUSE_LIGHT += mix(shade_col, sun_tint.rgb, lit);
}
