shader_type canvas_item;

uniform bool dashed = true;
uniform float dash_period : hint_range(0.2, 4.0) = 0.72;
uniform float dash_ratio : hint_range(0.1, 0.95) = 0.52;
uniform float edge_softness : hint_range(0.05, 0.5) = 0.28;
uniform float grain_strength : hint_range(0.0, 0.6) = 0.30;
uniform float flow_speed : hint_range(0.0, 2.0) = 0.0;
uniform float reduced_motion : hint_range(0.0, 1.0) = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void fragment() {
	vec4 base = COLOR;

	// Subtle hand-drawn charcoal edge wobble along stroke width
	float wobble = (value_noise(vec2(UV.x * 6.5, 2.3)) - 0.5) * 0.14;
	float dist_y = abs(UV.y - 0.5 + wobble * 0.4) * 2.0;

	// Paper tooth / dry charcoal grain texture
	float grain = value_noise(vec2(UV.x * 18.0, UV.y * 8.0));
	float grain_hi = value_noise(vec2(UV.x * 42.0, UV.y * 19.0));
	float tooth = mix(grain, grain_hi, 0.45);
	float grain_mask = 1.0 - grain_strength * (1.0 - tooth);

	float alpha = 0.0;
	vec3 rgb = base.rgb;

	if (dashed) {
		float phase = fract(UV.x / dash_period);
		float cap = 0.09;
		float start_m = smoothstep(0.0, cap, phase);
		float end_m = 1.0 - smoothstep(dash_ratio - cap, dash_ratio, phase);
		float dash_m = start_m * end_m;
		float stroke_jitter = 0.88 + 0.12 * hash21(vec2(floor(UV.x / dash_period), 7.1));

		// Soft warm-cream paper halo behind dark charcoal dashes for dark-canopy legibility
		float halo_across = 1.0 - smoothstep(0.55, 1.0, dist_y);
		float halo_a = halo_across * dash_m * 0.28;
		vec3 cream = vec3(0.961, 0.902, 0.816);

		// Crisp inner charcoal pencil stroke
		float core_across = 1.0 - smoothstep(0.36, 0.68, dist_y);
		float core_a = base.a * core_across * grain_mask * dash_m * stroke_jitter;

		alpha = core_a + halo_a * (1.0 - core_a);
		if (alpha > 0.001) {
			rgb = (base.rgb * core_a + cream * halo_a * (1.0 - core_a)) / alpha;
		}
	} else {
		float across = 1.0 - smoothstep(1.0 - edge_softness, 1.0, dist_y);
		alpha = base.a * across * grain_mask;
		float core = 1.0 - smoothstep(0.0, 0.65, dist_y);
		rgb = mix(rgb, min(rgb * 1.24 + vec3(0.08), vec3(1.0)), core * 0.45);
		if (flow_speed > 0.0 && reduced_motion < 0.5) {
			float pulse = 0.88 + 0.12 * sin(UV.x * 2.2 - TIME * flow_speed * 3.0);
			alpha *= pulse;
		}
	}

	COLOR = vec4(rgb, clamp(alpha, 0.0, 1.0));
}
