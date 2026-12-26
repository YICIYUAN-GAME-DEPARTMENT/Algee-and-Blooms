shader_type spatial;
render_mode blend_mix, depth_draw_never, unshaded, cull_disabled;

// V3 轻量化氛围光雾着色器：采样 1 张预生成 256×256 无缝噪声贴图做双层 UV 滚动混合，
// 替代 V2 高耗多八度实时 FBM，降低轻薄本核显填充率压力 80%+。

uniform sampler2D noise_tex : repeat_enable, filter_linear_mipmap;
uniform vec4 tint_color : source_color = vec4(0.95, 0.97, 0.88, 1.0);
uniform float mist_opacity : hint_range(0.0, 0.5) = 0.14;
uniform float scroll_speed : hint_range(0.0, 0.2) = 0.022;
uniform float uv_scale = 0.08;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	float t = TIME * scroll_speed * (1.0 - reduced_motion);
	float n1 = texture(noise_tex, UV * uv_scale * 10.0 + vec2(t, t * 0.45)).g;
	float n2 = texture(noise_tex, UV * uv_scale * 14.0 + vec2(-t * 0.6, t * 0.8)).r;
	float cloud = smoothstep(0.38, 0.80, n1 * 0.55 + n2 * 0.45);
	float edge_fade = smoothstep(0.0, 0.18, UV.x) * smoothstep(0.0, 0.18, 1.0 - UV.x)
			* smoothstep(0.0, 0.18, UV.y) * smoothstep(0.0, 0.18, 1.0 - UV.y);
	ALBEDO = tint_color.rgb;
	ALPHA = cloud * edge_fade * mist_opacity;
}
