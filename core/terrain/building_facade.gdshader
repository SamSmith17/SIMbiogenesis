shader_type spatial;
render_mode cull_disabled, specular_disabled;

// The boards of a house's doors and windows (BuildingBuilder.make_facade_material): painted wood in the
// vertex colour. The sky fill is the wall shader's own, so a white frame in shade stays as light as the
// trim beside it instead of going dark while the wall round it does not.

global uniform float veg_sky_fill;
global uniform vec4 water_sky_zenith;
uniform float sky_fill_gain : hint_range(0.0, 3.0) = 1.0;

varying vec3 v_wn;

void vertex() {
	v_wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.55;
	if (veg_sky_fill > 0.0005) {
		vec3 c = water_sky_zenith.rgb;
		float l = max(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.02);
		vec3 tint = mix(vec3(1.0), clamp(c / l, vec3(0.0), vec3(2.0)), 0.22);
		float up = mix(0.55, 1.0, clamp(v_wn.y * 0.5 + 0.5, 0.0, 1.0));
		EMISSION += ALBEDO * tint * (veg_sky_fill * sky_fill_gain * 1.6 * up);
	}
}
