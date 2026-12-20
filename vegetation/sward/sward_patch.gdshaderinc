// Patchiness of real grass: a lawn has drier, yellower spots and lusher,
// darker ones (clover, shade, a wet hollow); a meadow cures in patches, some
// gold with seed heads while the rest is still green. ONE set of functions for
// the blades (sward_blade.gdshader, per vertex) and for the ground colour
// (sward_ground.gdshaderinc), so blades and ground agree spot by spot.
//
// Every name here starts swp_ (parameters and locals too): a name shared with
// a uniform of the including shader does not compile.

float swp_hash(vec2 swp_q) {
	vec3 swp_q3 = fract(vec3(swp_q.xyx) * vec3(0.1031, 0.1030, 0.0973));
	swp_q3 += dot(swp_q3, swp_q3.yzx + 33.33);
	return fract((swp_q3.x + swp_q3.y) * swp_q3.z);
}

float swp_noise(vec2 swp_q) {
	vec2 swp_i = floor(swp_q);
	vec2 swp_f = fract(swp_q);
	swp_f = swp_f * swp_f * (3.0 - 2.0 * swp_f);
	return mix(mix(swp_hash(swp_i), swp_hash(swp_i + vec2(1.0, 0.0)), swp_f.x),
			mix(swp_hash(swp_i + vec2(0.0, 1.0)), swp_hash(swp_i + vec2(1.0, 1.0)), swp_f.x), swp_f.y);
}

// A lawn at a spot: (dry 0..1, lush 0..1, broad 0..1).
vec3 swp_lawn_patch(vec2 swp_wp) {
	float swp_a = swp_noise(swp_wp * 0.17 + 3.0) * 0.6 + swp_noise(swp_wp * 0.53 + 31.0) * 0.4;
	float swp_b = swp_noise(swp_wp * 0.27 + 77.0) * 0.65 + swp_noise(swp_wp * 0.9 + 5.0) * 0.35;
	float swp_c = swp_noise(swp_wp * 0.045 + 11.0);
	return vec3(smoothstep(0.44, 0.7, swp_a), smoothstep(0.5, 0.74, swp_b), swp_c);
}

vec3 swp_lawn_tint(vec3 swp_col, vec3 swp_p, float swp_amount) {
	vec3 swp_out = swp_col * (1.0 + (swp_p.z - 0.5) * 0.5 * swp_amount);
	// Dry spots go yellow-olive and lighter; lush ones dark and a little blue.
	swp_out = mix(swp_out, swp_out * vec3(1.5, 1.22, 0.66), swp_p.x * min(swp_amount * 1.3, 1.0));
	swp_out = mix(swp_out, swp_out * vec3(0.62, 0.8, 0.7), swp_p.y * (1.0 - swp_p.x) * min(swp_amount * 1.4, 1.0));
	return swp_out;
}

// How high a lawn stands at a spot against its neighbours, 0..1: tussocks a
// hand or two across. (One octave: it is read at every blade vertex.) Blades stand by it and the ground is
// shaded by it, so the far lawn is as lumpy as the near one.
float swp_lawn_clump(vec2 swp_wp) {
	return 0.12 + swp_noise(swp_wp * 2.1 + 7.0) * 0.76;
}

// A meadow's curing at a spot: some patches ahead, some behind. Nothing moves
// while it is all green or all straw.
float swp_meadow_cure(vec2 swp_wp, float swp_cure, float swp_amount) {
	float swp_n = swp_noise(swp_wp * 0.11 + 19.0) * 0.6 + swp_noise(swp_wp * 0.37 + 41.0) * 0.4;
	float swp_window = smoothstep(0.0, 0.2, swp_cure) * (1.0 - smoothstep(0.85, 1.0, swp_cure));
	return clamp(swp_cure + (swp_n - 0.5) * 1.7 * swp_amount * swp_window, 0.0, 1.0);
}
