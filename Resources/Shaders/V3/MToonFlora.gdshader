shader_type spatial;
render_mode cull_back, diffuse_toon, specular_disabled, ambient_light_disabled;

// V3 3D 活体植物机关着色器（对齐 addons/Godot-MToon-Shader 硬阴影公式）：柔和色阶 + 伪次表面透光 + 可染色生物荧光遮罩 + 轻风呼吸。

uniform vec4 base_color : source_color = vec4(0.941, 0.573, 0.557, 1.0);
uniform vec4 shadow_tint : source_color = vec4(0.24, 0.19, 0.24, 1.0);
uniform vec4 sun_tint : source_color = vec4(1.0, 0.96, 0.90, 1.0);
uniform float shading_toony : hint_range(0.0, 0.995) = 0.97;
uniform float shading_shift : hint_range(-1.0, 1.0) = 0.02;
uniform vec4 sss_color : source_color = vec4(1.0, 0.72, 0.68, 1.0);
uniform float sss_strength : hint_range(0.0, 0.8) = 0.28;
uniform vec4 bio_tint : source_color = vec4(0.98, 0.78, 0.36, 1.0);
uniform float bio_strength : hint_range(0.0, 1.5) = 0.0;
uniform float sway_amp : hint_range(0.0, 0.12) = 0.025;
uniform float sway_speed : hint_range(0.0, 6.0) = 1.6;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;
uniform bool use_vertex_color = true;
uniform sampler2D tint_mask_tex : filter_linear_mipmap;
uniform bool use_tint_mask = false;

varying float v_height_factor;

void vertex() {
	v_height_factor = clamp(VERTEX.y, 0.0, 1.0);
	float active = 1.0 - reduced_motion;
	float phase = MODEL_MATRIX[3].x * 1.3 + MODEL_MATRIX[3].z * 1.9;
	float wave = sin(TIME * sway_speed + phase) * sway_amp * active * v_height_factor;
	VERTEX.x += wave;
	VERTEX.z += wave * 0.6;
}

void fragment() {
	vec3 col = base_color.rgb;
	if (use_vertex_color) {
		col *= COLOR.rgb;
	}
	float glow_mask = use_tint_mask ? texture(tint_mask_tex, UV).r : 0.0;
	col = mix(col, bio_tint.rgb, glow_mask * clamp(bio_strength, 0.0, 0.6));
	ALBEDO = col;
	EMISSION = bio_tint.rgb * glow_mask * bio_strength;
	ROUGHNESS = 1.0;
	METALLIC = 0.0;
}

void light() {
	float raw_ndl = dot(NORMAL, LIGHT);
	float feather = max(0.012, 1.0 - clamp(shading_toony, 0.0, 0.988));
	float lit_nd = smoothstep(shading_shift - feather, shading_shift + feather, raw_ndl);
	float lit_sh = smoothstep(0.485, 0.515, ATTENUATION);
	float lit = min(lit_nd, lit_sh);
	vec3 shade_col = mix(vec3(0.38, 0.32, 0.38), shadow_tint.rgb * 1.65 + vec3(0.18), 0.78);
	float back_rim = pow(clamp(1.0 - max(dot(NORMAL, VIEW), 0.0), 0.0, 1.0), 2.5);
	float sss = back_rim * smoothstep(-0.35, 0.6, -raw_ndl) * sss_strength;
	DIFFUSE_LIGHT += mix(shade_col, sun_tint.rgb, lit);
	SPECULAR_LIGHT += sss_color.rgb * sss * LIGHT_COLOR;
}
