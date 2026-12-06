// A house's service run seen in x-ray (F-043 Phase 4): the run redrawn over
// everything in its service colour, fattened so a 10 mm cable still reads a few
// pixels wide, fading out past `xray_radius` of `xray_centre`. `halo` 1 draws a
// wider, fainter copy (not used by the game now: one pass reads clearly and costs less).
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

uniform vec3 run_color : source_color = vec3(1.0, 0.8, 0.2);
uniform vec3 xray_centre = vec3(0.0);
uniform float xray_radius = 6.0;
uniform float xray_feather = 1.5;
// Metres the tube grows by, and the least it grows by on screen (pixels).
uniform float grow_m = 0.005;
uniform float halo = 0.0;
uniform float strength = 1.0;

varying vec3 v_world;

void vertex() {
	vec4 vp = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	// Fixed growth plus a little with distance (about a pixel at 1080p),
	// so a run reads as a clear line and never as a fat tube.
	float g = (grow_m + 0.0011 * abs(vp.z)) * mix(1.0, 2.2, halo);
	float nl = length(NORMAL);
	if (nl > 0.0001) {
		VERTEX += (NORMAL / nl) * min(g, 0.035);
	}
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float near = 1.0 - smoothstep(xray_radius - xray_feather, xray_radius, distance(v_world, xray_centre));
	float facing = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	vec3 core = mix(run_color, vec3(1.0), 0.18 * pow(facing, 4.0));
	ALBEDO = mix(core * 1.15, run_color, halo);
	ALPHA = near * strength * mix(0.95, 0.14 * facing, halo);
}
