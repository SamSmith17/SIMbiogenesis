shader_type spatial;
// The look studio's ground (tools/diag/wildfire_look_diag.gd): a plain lit forest green-brown, with
// the fire's mark from fire_ground.gdshaderinc, as the terrain takes it.
#include "res://core/wildfire/fire_ground.gdshaderinc"

varying vec3 v_wp;

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float n = fg_noise(v_wp.xz * 0.02) * 0.6 + fg_noise(v_wp.xz * 0.15) * 0.4;
	vec3 forest = mix(vec3(0.045, 0.07, 0.035), vec3(0.09, 0.11, 0.06), n);
	vec3 grass = mix(vec3(0.25, 0.22, 0.12), vec3(0.32, 0.28, 0.16), n);
	vec3 col = mix(grass, forest, smoothstep(55.0, 85.0, v_wp.y));
	ALBEDO = fire_char_albedo(col, v_wp, 0.0, 1.0);
	ROUGHNESS = 1.0;
	EMISSION = fire_ground_emission(v_wp, 1.0);
}
