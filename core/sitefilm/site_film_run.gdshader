shader_type spatial;
// A house's wires and pipes in the site report film: drawn over the ghosted house, growing out
// from where each run starts (UV.x = share of the way along, UV.y = metres), with a pulse of
// light travelling the way the current or the water goes.
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_back, shadows_disabled, fog_disabled, blend_mix;

uniform vec3 run_color : source_color = vec3(1.0, 0.8, 0.2);
uniform float reveal = 0.0;
uniform float strength = 1.0;
uniform float film_t = 0.0;
uniform float pulse_dir = 1.0;
// electricity: beads of light running down the wire. `flow` is how much runs in the circuits a
// backup feeds, `flow_other` in the rest; a dead wire goes grey.
uniform float current = 0.0;
uniform float flow = 1.0;
uniform float flow_other = 1.0;
uniform float spacing = 1.7;

void vertex() {
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	VERTEX += normalize(NORMAL) * min(0.004 + 0.0012 * abs(vp.z), 0.045);
}

void fragment() {
	if (UV.x > reveal) {
		discard;
	}
	float head = reveal < 0.999 ? smoothstep(0.10, 0.0, reveal - UV.x) : 0.0;
	float w = fract(UV.y / 4.0 - film_t * 0.55 * pulse_dir);
	float pulse = smoothstep(0.80, 0.97, w) * (1.0 - smoothstep(0.97, 1.0, w));
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	vec3 c = run_color * (0.55 + 0.45 * facing);
	float gain = 0.35;
	if (current > 0.5) {
		float live = mix(flow_other, flow, step(0.5, UV2.x));
		float along = fract(UV.y / spacing - film_t * 2.6 / spacing);
		pulse = smoothstep(0.45, 0.90, along) * (1.0 - smoothstep(0.90, 1.0, along)) * live;
		c = mix(vec3(0.012, 0.014, 0.02), c * 0.75, live);
		gain = 1.7;
		ALPHA = strength * mix(0.55, 1.0, live);
	} else {
		ALPHA = strength;
	}
	ALBEDO = c * 1.1 + (vec3(1.0) * 0.55 + run_color * 0.9) * max(pulse * gain, head);
}
