// Walls, ceilings and floors inside a house with a plan (F-043). Opaque; the
// cutaway modes move vertices (see house_surface.gdshaderinc). With cut_mode 0
// the vertex stage is the identity.
shader_type spatial;
render_mode specular_disabled;

#include "res://core/house/house_surface.gdshaderinc"

global uniform float npc_night;

void vertex() {
	v_c0 = CUSTOM0;
	v_nlocal = NORMAL;
	v_c1 = CUSTOM1;
	VERTEX = house_cut_vertex(VERTEX, CUSTOM0, CUSTOM1);
	v_local = VERTEX;
}

void fragment() {
	vec3 base = pow(COLOR.rgb, vec3(2.2)) * tint;
	vec3 n_local = normalize(v_nlocal);
	vec2 fw = vec2(length(vec2(dFdx(v_local.x), dFdy(v_local.x))), length(vec2(dFdx(v_local.z), dFdy(v_local.z))));
	vec3 col = house_albedo(base, v_local, n_local, v_c0, v_c1, fw);
	ALBEDO = col;
	ROUGHNESS = 0.88;
	// The self-light stands for daylight through the windows: most of it goes with the day.
	EMISSION = col * fill * mix(1.0, 0.3, clamp(npc_night, 0.0, 1.0));
}
