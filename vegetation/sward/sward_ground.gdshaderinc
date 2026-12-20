// The colour of a lawn or a meadow seen as ground (no blades): ONE set of
// functions for the meadow's raised sheet (sward_carpet.gdshader) and for the
// terrain itself (core/terrain/ground_cover.gdshaderinc), so where the sheet
// ends the ground under it is already the same colour.
//
// Colours are linear. Nothing here reads a uniform: callers pass the look in.

#include "res://vegetation/sward/sward_patch.gdshaderinc"

const vec3 SWG_LAWN_ROOT = vec3(0.09, 0.19, 0.045);
const vec3 SWG_LAWN_TIP = vec3(0.30, 0.43, 0.12);
const vec3 SWG_MEADOW_ROOT = vec3(0.15, 0.25, 0.06);
const vec3 SWG_MEADOW_TIP = vec3(0.31, 0.43, 0.125);
const vec3 SWG_STRAW = vec3(0.64, 0.54, 0.29);
const vec3 SWG_SEED = vec3(0.56, 0.46, 0.31);
const vec2 SWG_STRIPE_DIR = vec2(1.0, 0.0);
const float SWG_STRIPE_W = 0.53;

float swg_hash(vec2 q) {
	vec3 q3 = fract(vec3(q.xyx) * vec3(0.1031, 0.1030, 0.0973));
	q3 += dot(q3, q3.yzx + 33.33);
	return fract((q3.x + q3.y) * q3.z);
}

float swg_noise(vec2 q) {
	vec2 i = floor(q);
	vec2 f = fract(q);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(swg_hash(i), swg_hash(i + vec2(1.0, 0.0)), f.x),
			mix(swg_hash(i + vec2(0.0, 1.0)), swg_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// (fine, mid, broad), each 0..1. Fine and mid settle to 0.5 as a pixel grows
// past them, so nothing shimmers far away or from the air.
vec3 swg_detail(vec2 wp, float dist) {
	float fine_keep = 1.0 - smoothstep(4.0, 14.0, dist);
	float mid_keep = 1.0 - smoothstep(30.0, 90.0, dist);
	float fine = 0.5;
	if (fine_keep > 0.001) {
		fine = 0.5 + (swg_noise(wp * vec2(210.0, 150.0)) * 0.6 + swg_noise(wp.yx * vec2(96.0, 61.0)) * 0.4 - 0.5) * fine_keep;
	}
	float mid = 0.5;
	if (mid_keep > 0.001) {
		mid = 0.5 + (swg_noise(wp * 3.1) - 0.5) * mid_keep;
	}
	float broad = swg_noise(wp * 0.23 + 17.0) * 0.65 + swg_noise(wp * 0.71 + 5.0) * 0.35;
	return vec3(fine, mid, broad);
}

// A lawn. `rise` 0 = looked at between real blades (the thatch), 1 = the lawn
// itself. `stripe_band_px` = fwidth of the stripe coordinate (0 = no stripes).
vec3 swg_lawn(vec2 wp, vec2 cam_xz, vec3 d, float rise, float cure, float color_var, float stripe_amount, float stripe_px, float shag_t) {
	float lawn_t = clamp(mix(0.3, 0.55, rise) + (d.x - 0.5) * 1.1 + (d.y - 0.5) * 0.3, 0.0, 1.0);
	vec3 lawn = mix(SWG_LAWN_ROOT, SWG_LAWN_TIP, lawn_t);
	lawn *= 1.0 + (d.z - 0.5) * 0.45 * color_var;
	lawn = mix(lawn, lawn * vec3(1.12, 1.04, 0.74), clamp((d.z - 0.55) * 2.0, 0.0, 1.0) * color_var * 0.6);
	if (stripe_amount > 0.001) {
		vec2 across_stripe = vec2(-SWG_STRIPE_DIR.y, SWG_STRIPE_DIR.x);
		float band = dot(wp, across_stripe) / SWG_STRIPE_W;
		float way = abs(fract(band * 0.5) * 2.0 - 1.0);
		way = smoothstep(0.5 - stripe_px, 0.5 + stripe_px, way) * 2.0 - 1.0;
		// Blades bent away from you look light, toward you dark.
		float toward = dot(normalize(cam_xz - wp + vec2(0.0001)), SWG_STRIPE_DIR);
		lawn *= 1.0 + way * stripe_amount * 0.16 * (0.35 + 0.65 * toward) * (1.0 - smoothstep(0.35, 0.5, stripe_px));
	}
	lawn = swp_lawn_tint(lawn, swp_lawn_patch(wp), color_var);
	if (shag_t > 0.001) {
		// Tussocks catch the light, the hollows between them do not; here and
		// there last month's clippings and dead leaves show.
		float clump_t = smoothstep(0.28, 0.74, swp_lawn_clump(wp));
		lawn *= 1.0 + (clump_t - 0.55) * 0.5 * shag_t;
		lawn = mix(lawn, SWG_STRAW * 0.62, smoothstep(0.6, 0.95, d.x) * 0.26 * shag_t);
	}
	// Between real blades the thatch is in their shade.
	lawn *= mix(0.74, 0.92, rise);
	return mix(lawn, SWG_STRAW * 0.9, cure * (0.55 + 0.45 * d.z));
}

// The stripe coordinate (take fwidth of it in the fragment stage).
float swg_stripe_band(vec2 wp) {
	return dot(wp, vec2(-SWG_STRIPE_DIR.y, SWG_STRIPE_DIR.x)) / SWG_STRIPE_W;
}

// Tall grass. `rise` 0 = the shaded base under real blades, 1 = the tops.
// `flowers` 0..1 (already times the bloom), `flower_from_m` = where single
// flowers stop being drawn as models.
vec3 swg_tall(vec2 wp, float dist, vec3 d, float rise, float cure_t, float head_t, float color_var, float flowers, float flower_from_m) {
	cure_t = swp_meadow_cure(wp, cure_t, color_var);
	float tall_t = clamp(mix(0.18, 0.62, rise) + (d.x - 0.5) * 0.9 + (d.y - 0.5) * 0.5, 0.0, 1.0);
	vec3 tall = mix(SWG_MEADOW_ROOT, SWG_MEADOW_TIP, tall_t);
	tall *= 1.0 + (d.z - 0.5) * 0.7 * color_var;
	tall = mix(tall, tall * vec3(1.2, 1.05, 0.7), clamp((d.y - 0.5) * 1.6, 0.0, 1.0) * color_var * 0.5);
	float cured = clamp(cure_t * 1.0 - (1.0 - tall_t) * 0.45 + (d.z - 0.5) * 0.4 * cure_t, 0.0, 1.0);
	tall = mix(tall, SWG_STRAW * (0.8 + 0.35 * d.y), cured);
	// A haze of seed heads over the tops.
	tall = mix(tall, SWG_SEED * (0.85 + 0.3 * d.x), head_t * rise * (0.05 + 0.12 * d.y));
	// Flowers too far away to draw one by one: specks, then a faint wash.
	if (flowers > 0.001) {
		vec2 cell = floor(wp / 0.3);
		float pick = swg_hash(cell + 91.0);
		float speck_keep = (1.0 - smoothstep(60.0, 130.0, dist)) * smoothstep(flower_from_m * 0.8, flower_from_m * 1.6, dist);
		if (speck_keep > 0.001) {
			vec2 in_cell = fract(wp / 0.3) - 0.5 - (vec2(swg_hash(cell + 3.0), swg_hash(cell + 7.0)) - 0.5) * 0.5;
			float dot_r = 1.0 - smoothstep(0.16, 0.3, length(in_cell));
			float is_flower = step(pick, flowers * 0.07 * (0.4 + 1.2 * d.z));
			float which = swg_hash(cell + 41.0);
			vec3 petal = which < 0.4 ? vec3(0.95, 0.94, 0.88) : (which < 0.7 ? vec3(0.96, 0.80, 0.12) : (which < 0.88 ? vec3(0.56, 0.32, 0.72) : vec3(0.88, 0.48, 0.62)));
			tall = mix(tall, petal, is_flower * dot_r * speck_keep * 0.85);
		}
		tall = mix(tall, tall * vec3(1.06, 1.04, 0.92), flowers * 0.5 * smoothstep(60.0, 130.0, dist));
	}
	return tall;
}
