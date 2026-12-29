shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never, blend_mix;

// 动态光绘彗尾着色器：UV.x = 沿路线的世界弧长，UV.y = 横向 [-1, 1]。
// 每个片元按经过时刻 t_pass = UV.x / play_speed 计算残影年龄，光点抵达终点后彗尾自动继续收口消散。
uniform float play_time = 0.0;
uniform float play_speed = 5.0;
uniform float trail_life = 1.05;
uniform float global_alpha = 1.0;
uniform vec4 comet_color : source_color = vec4(0.392, 0.957, 1.0, 1.0);

void fragment() {
	float t_pass = UV.x / max(play_speed, 0.001);
	float age = play_time - t_pass;
	if (age < 0.0 || age > trail_life) {
		discard;
	}
	float life = clamp(1.0 - age / max(trail_life, 0.001), 0.0, 1.0);
	float half_w = mix(0.12, 1.0, pow(life, 0.75));
	float cross_dist = abs(UV.y);
	float edge_mask = 1.0 - smoothstep(half_w * 0.45, half_w, cross_dist);
	vec3 col = mix(comet_color.rgb, vec3(0.95, 1.0, 1.0), pow(life, 2.2) * (1.0 - cross_dist) * 0.55);
	ALBEDO = col;
	ALPHA = pow(life, 1.45) * edge_mask * 0.95 * global_alpha;
}
