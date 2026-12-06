// The x-ray look of a house's inside (F-043 Phase 4): within `xray_radius` of
// `xray_centre` walls and ceilings turn to a faint glassy ghost with a bright
// rim, floors stay half there; beyond the radius the surface is drawn as built
// (alpha 1, so it takes the opaque depth pre-pass and hides what is behind it).
shader_type spatial;
// Unshaded: a lit see-through pass over the whole screen cost about 3 ms; the
// ghost is mostly its own glow anyway, and walls past the radius get a flat fill.
render_mode blend_mix, depth_prepass_alpha, cull_back, unshaded, shadows_disabled;

#include "res://core/house/house_surface.gdshaderinc"

uniform vec3 xray_centre = vec3(0.0);
uniform float xray_radius = 6.0;
uniform float xray_feather = 1.2;
uniform float ghost_alpha = 0.12;
uniform float ghost_floor_alpha = 0.82;
uniform vec3 ghost_color : source_color = vec3(0.45, 0.78, 1.0);

varying vec3 v_world;

void vertex() {
	v_c0 = CUSTOM0;
	v_nlocal = NORMAL;
	v_c1 = CUSTOM1;
	VERTEX = house_cut_vertex(VERTEX, CUSTOM0, CUSTOM1);
	v_local = VERTEX;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 base = pow(COLOR.rgb, vec3(2.2)) * tint;
	vec3 n_local = normalize(v_nlocal);
	vec2 fw = vec2(length(vec2(dFdx(v_local.x), dFdy(v_local.x))), length(vec2(dFdx(v_local.z), dFdy(v_local.z))));
	vec3 col = house_albedo(base, v_local, n_local, v_c0, v_c1, fw);
	float near = 1.0 - smoothstep(xray_radius - xray_feather, xray_radius, distance(v_world, xray_centre));
	bool is_floor = n_local.y > 0.7;
	float rim = pow(1.0 - clamp(abs(dot(normalize(NORMAL), normalize(VIEW))), 0.0, 1.0), 2.5);
	float a_ghost = is_floor ? ghost_floor_alpha : clamp(ghost_alpha + rim * 0.35, 0.0, 0.6);
	vec3 g_col = is_floor ? mix(col, ghost_color, 0.12) : mix(col, ghost_color, 0.6);
	float shade = 0.62 + 0.3 * clamp(n_local.y * 0.5 + 0.5 + abs(n_local.x) * 0.25, 0.0, 1.0);
	ALBEDO = mix(col * shade, g_col * (is_floor ? shade : 0.75), near);
	ALPHA = mix(1.0, a_ghost, near);
}
