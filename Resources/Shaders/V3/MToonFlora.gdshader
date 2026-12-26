shader_type spatial;
render_mode cull_back, diffuse_toon, specular_disabled;

// V3 3D 活体植物机关着色器：柔和色阶 + 伪次表面透光（Fake SSS）+ 可染色生物荧光遮罩 + 轻风呼吸。

uniform vec4 base_color : source_color = vec4(0.941, 0.573, 0.557, 1.0);
uniform vec4 shadow_tint : source_color = vec4(0.24, 0.19, 0.24, 1.0);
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
	float ndl = max(raw_ndl, 0.0) * ATTENUATION;
	float band = smoothstep(0.05, 0.22, ndl);
	vec3 shade = mix(shadow_tint.rgb * 1.6, vec3(1.04, 1.0, 0.96), band);
	float back_rim = pow(clamp(1.0 - max(dot(NORMAL, VIEW), 0.0), 0.0, 1.0), 2.5);
	float sss = back_rim * smoothstep(-0.35, 0.6, -raw_ndl) * sss_strength;
	DIFFUSE_LIGHT += shade;
	SPECULAR_LIGHT += sss_color.rgb * sss * LIGHT_COLOR;
}
