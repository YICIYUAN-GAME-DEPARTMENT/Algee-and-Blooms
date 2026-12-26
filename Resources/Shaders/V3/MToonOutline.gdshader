shader_type spatial;
render_mode cull_front, unshaded;

// V3 共享炭墨描边 pass（#28302E）：可挂载为 MToonProp / MToonFlora 的 next_pass。
// 支持 UV2 平滑平均法线解码（八面体编码）以消除硬棱角描边断线裂口。

uniform vec4 outline_color : source_color = vec4(0.157, 0.188, 0.180, 1.0);
uniform float outline_width : hint_range(0.0, 0.08) = 0.018;
uniform bool use_uv2_normal = false;

vec3 decode_oct_normal(vec2 e) {
	vec2 f = e * 2.0 - 1.0;
	vec3 n = vec3(f.x, f.y, 1.0 - abs(f.x) - abs(f.y));
	float t = clamp(-n.z, 0.0, 1.0);
	n.x += (n.x >= 0.0) ? -t : t;
	n.y += (n.y >= 0.0) ? -t : t;
	return normalize(n);
}

void vertex() {
	vec3 n = use_uv2_normal ? decode_oct_normal(UV2) : NORMAL;
	VERTEX += n * outline_width;
}

void fragment() {
	ALBEDO = outline_color.rgb;
}
