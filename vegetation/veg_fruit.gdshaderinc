// Fruit on a food tree (F-054 slices 5a + 5b): per-MATERIAL uniforms, no
// per-fruit geometry. One value per species material, written by
// VegetationEnvironmentSync.
//
// 5a, from OrchardYear.fruit_uniforms: `show` = the harvest window is open,
// `swell` = how ripe the crop is through the window, `drop` = how much of it
// has been picked or has fallen (1 - held / yearly crop).
// 5b, from OrchardYear.fruit_look: `fruit_color` (LINEAR albedo, no hint),
// `fruit_form` (the VEG_FRUIT_FORM_* below; the CPU twin is
// OrchardYear.FRUIT_FORM_*, and veg_food_selftest parses these constants as
// text), `fruit_hang` (0 = in the crown, 1 = hanging under it) and
// `fruit_size` (1 = an apple).
// A species with no food block stays at form 0 and draws nothing.
//
// Included by foliage.gdshader (the default close crown: sprays, palms, cactus),
// leaf_canopy.gdshader (the optional shells crown) and veg_impostor.gdshader
// (the species-coloured wash, far off). It is not a mirror of anything in
// veg_growth.gdshaderinc.
//
// It sits ABOVE the including shader's own helpers, so it carries its own hash
// and every local is prefixed `fr_` (a local may not share a name with a
// uniform or a function of the including shader).

uniform float fruit_show : hint_range(0.0, 1.0) = 0.0;
uniform float fruit_swell : hint_range(0.0, 1.0) = 0.0;
uniform float fruit_drop : hint_range(0.0, 1.0) = 0.0;
uniform vec3 fruit_color = vec3(0.0);
uniform float fruit_form : hint_range(0.0, 4.0) = 0.0;
uniform float fruit_hang : hint_range(0.0, 1.0) = 0.0;
uniform float fruit_size : hint_range(0.0, 2.0) = 1.0;

const float VEG_FRUIT_FORM_NONE = 0.0;
const float VEG_FRUIT_FORM_POMME = 1.0;
const float VEG_FRUIT_FORM_HUSK = 2.0;
const float VEG_FRUIT_FORM_BUNCH = 3.0;
const float VEG_FRUIT_FORM_PAD = 4.0;

// The most a far crown shifts toward the fruit colour at full ripeness.
const float VEG_FRUIT_MAX_MIX = 0.35;
// The clusters are drawn out to NEAR and fade out by FAR (metres from the
// eye); the flat wash comes in between WASH_FROM and WASH_FULL, so the canopy
// hands over to the impostor (wash only) without a step.
const float VEG_FRUIT_NEAR_M = 50.0;
const float VEG_FRUIT_FAR_M = 110.0;
const float VEG_FRUIT_WASH_FROM_M = 20.0;
const float VEG_FRUIT_WASH_FULL_M = 40.0;
// One fruit at most per cell of the mature tree (metres), drawn larger than
// life so it still reads from a few metres off.
const float VEG_FRUIT_CELL_M = 0.45;
const float VEG_FRUIT_RADIUS_M = 0.10;
// The share of cells that carry a fruit on an unpicked tree.
const float VEG_FRUIT_DENSITY_POMME = 0.24;
const float VEG_FRUIT_DENSITY_HUSK = 0.16;
const float VEG_FRUIT_DENSITY_BUNCH = 0.30;
const float VEG_FRUIT_DENSITY_PAD = 0.26;

// show * swell * (1 - drop), and 0 for a species with no fruit form.
float veg_fruit_amount() {
	return fruit_show * fruit_swell * (1.0 - fruit_drop) * step(0.5, fruit_form);
}

// How ripe what is still on the tree is (swell without the picked share).
float veg_fruit_ripe() {
	return clamp(fruit_swell / max(1.0 - fruit_drop, 0.001), 0.0, 1.0);
}

float veg_fruit_hash3(vec3 fr_p) {
	vec3 fr_q = fract(fr_p * 0.1031);
	fr_q += dot(fr_q, fr_q.zyx + 31.32);
	return fract((fr_q.x + fr_q.y) * fr_q.z);
}

// Coverage (0..1) of this species' fruit at one point of the crown, and the
// fruit's own shading in `fr_shade`. 0 whenever veg_fruit_amount() is 0, so a
// tree out of season costs one multiply and one branch.
//   fr_pos     the point on the MATURE tree in model space, metres (before
//              growth and wind, so fruit rides the leaves it sits on)
//   fr_dir     the crown-radial unit direction of the leaf clump
//   fr_shell   0 inner shell .. 1 outer shell
//   fr_height  0 foot .. 1 top of the tree
//   fr_seed    one stable 0..1 number per tree
// At most ONE fruit is tested per fragment (its own cell): no loop.
// The same, seen along `fr_view` (the eye's ray in the same model space, any
// length; zero = cut, as above): a leaf card anywhere in the fruit's cell draws
// the fruit's OUTLINE as the eye sees it, not the thin slice the card's plane
// cuts through it. The spray crown is cards with gaps between them; a slice
// came out as a few flecks.
float veg_fruit_cluster_seen(vec3 fr_pos, vec3 fr_dir, float fr_shell, float fr_height,
		float fr_seed, vec3 fr_view, out float fr_shade) {
	fr_shade = 1.0;
	if (veg_fruit_amount() <= 0.001) {
		return 0.0;
	}
	float fr_kept = 1.0 - fruit_drop;
	// A fruit grows from half size as it ripens.
	float fr_scale = clamp(fruit_size, 0.25, 2.0) * mix(0.5, 1.0, veg_fruit_ripe());
	bool fr_husk = fruit_form > 1.5 && fruit_form < 2.5;
	bool fr_bunch = fruit_form > 2.5 && fruit_form < 3.5;
	bool fr_pad = fruit_form > 3.5;

	vec3 fr_cell_m = vec3(VEG_FRUIT_CELL_M);
	vec3 fr_rad_m = vec3(VEG_FRUIT_RADIUS_M * fr_scale);
	float fr_density = VEG_FRUIT_DENSITY_POMME;
	float fr_reach = 1.1;
	// Pomme + husk: the outer shell carries them, the next one in a few.
	float fr_shell_w = smoothstep(0.55, 0.95, fr_shell);
	float fr_zone = 1.0;
	if (fr_husk) {
		fr_density = VEG_FRUIT_DENSITY_HUSK;
		fr_rad_m *= 1.15;
		fr_reach = 1.7;
	} else if (fr_bunch) {
		// Tall cells and a long fruit; with `hang` it sits on the underside of
		// the low clumps, without it it stays an outer-crown cluster.
		fr_cell_m = vec3(0.8, 1.5, 0.8);
		fr_rad_m = vec3(0.17, 0.46, 0.17) * fr_scale;
		fr_density = VEG_FRUIT_DENSITY_BUNCH;
		fr_reach = 1.3;
		float fr_under = 1.0 - smoothstep(-0.25, 0.45, fr_dir.y);
		float fr_low = 1.0 - smoothstep(0.55, 0.9, fr_height);
		fr_shell_w = mix(fr_shell_w, smoothstep(0.2, 0.7, fr_shell), fruit_hang);
		fr_zone = mix(1.0, fr_under * fr_low, fruit_hang);
	} else if (fr_pad) {
		// On the body itself: every shell, the upper side of each pad.
		fr_rad_m = vec3(0.09, 0.13, 0.09) * fr_scale;
		fr_density = VEG_FRUIT_DENSITY_PAD;
		fr_reach = 1.2;
		fr_shell_w = 1.0;
		fr_zone = smoothstep(-0.3, 0.3, fr_dir.y);
	}
	if (fr_zone <= 0.01) {
		return 0.0;
	}

	vec3 fr_g = fr_pos / fr_cell_m + vec3(fr_seed * 37.0, fr_seed * 11.0, fr_seed * 53.0);
	vec3 fr_cell = floor(fr_g);
	float fr_pick = veg_fruit_hash3(fr_cell + 3.7);
	// Picking or dropping removes WHOLE fruit (the same hash, a lower bar).
	if (fr_pick >= fr_density * fr_kept * fr_shell_w) {
		return 0.0;
	}
	// The centre is kept far enough from the cell walls that the fruit is whole.
	vec3 fr_margin = min(fr_rad_m / fr_cell_m * fr_reach, vec3(0.45));
	vec3 fr_jit = vec3(veg_fruit_hash3(fr_cell + 11.3), veg_fruit_hash3(fr_cell + 23.9),
			veg_fruit_hash3(fr_cell + 41.1));
	vec3 fr_centre = fr_margin + fr_jit * (1.0 - 2.0 * fr_margin);
	// Offset from the centre in fruit radii (1 = the skin).
	vec3 fr_q = (fract(fr_g) - fr_centre) * fr_cell_m / fr_rad_m;
	if (dot(fr_view, fr_view) > 1e-8) {
		// The offset across the eye's ray, in fruit radii.
		vec3 fr_vn = normalize(fr_view / fr_rad_m);
		fr_q -= dot(fr_q, fr_vn) * fr_vn;
	}
	float fr_d = length(fr_q);
	float fr_cov = 0.0;

	if (fr_husk) {
		// A lumpy, spiky outline and a smaller second husk beside the first.
		float fr_bump = sin(fr_q.x * 7.0 + fr_pick * 40.0) * sin(fr_q.y * 7.0 + 1.3)
				* sin(fr_q.z * 7.0 + 2.1);
		float fr_rr = 1.0 + 0.28 * fr_bump;
		vec3 fr_off = (vec3(fr_jit.y, fr_jit.z, fr_jit.x) - 0.5) * 0.9;
		float fr_d2 = length(fr_q - fr_off) / (0.7 * fr_rr);
		fr_d = min(fr_d / fr_rr, fr_d2);
		fr_cov = 1.0 - smoothstep(0.78, 1.0, fr_d);
		fr_shade = (1.0 - 0.35 * fr_d * fr_d) * (0.82 + 0.18 * fr_bump);
	} else if (fr_bunch) {
		// Narrower toward the bottom, with rows of fruit down its length.
		float fr_rows = sin(fr_q.y * 10.0 + fr_pick * 20.0);
		vec3 fr_t = vec3(fr_q.x * (1.0 - 0.3 * fr_q.y), fr_q.y, fr_q.z * (1.0 - 0.3 * fr_q.y));
		fr_d = length(fr_t) / (1.0 + 0.16 * fr_rows);
		fr_cov = 1.0 - smoothstep(0.80, 1.0, fr_d);
		fr_shade = (1.0 - 0.35 * fr_d * fr_d) * (0.78 + 0.22 * fr_rows);
	} else {
		// Pomme and pad: a plain round (or upright oval) fruit, darker at the rim.
		fr_cov = 1.0 - smoothstep(0.82, 1.0, fr_d);
		fr_shade = 1.0 - 0.40 * fr_d * fr_d;
	}
	return fr_cov * smoothstep(0.1, 0.45, fr_zone);
}

// The shell crown cuts the fruit with its leaf shells (a shell is a surface
// round the crown, so the cut is a whole fruit).
float veg_fruit_cluster(vec3 fr_pos, vec3 fr_dir, float fr_shell, float fr_height,
		float fr_seed, out float fr_shade) {
	return veg_fruit_cluster_seen(fr_pos, fr_dir, fr_shell, fr_height, fr_seed,
			vec3(0.0), fr_shade);
}

// The leaf colour with this species' fruit on it.
//   fr_cluster  veg_fruit_cluster's coverage (0 where there is no fruit)
//   fr_shade    its shading
//   fr_wash     0..1: how much of the flat, far-off tint to apply (the impostor
//               passes 1 and no cluster)
// With veg_fruit_amount() at 0 the leaf comes back unchanged.
vec3 veg_fruit_tint(vec3 fr_leaf, float fr_cluster, float fr_shade, float fr_wash) {
	float fr_amount = veg_fruit_amount();
	if (fr_amount <= 0.0) {
		return fr_leaf;
	}
	// Small, dark or hidden fruit colours the far crown less than apples do.
	float fr_weight = 1.0;
	if (fruit_form > 3.5) {
		fr_weight = 0.7;
	} else if (fruit_form > 2.5) {
		fr_weight = 0.4;
	} else if (fruit_form > 1.5) {
		fr_weight = 0.7;
	}
	vec3 fr_far = mix(fr_leaf, fruit_color,
			fr_amount * VEG_FRUIT_MAX_MIX * fr_weight * clamp(fr_wash, 0.0, 1.0));
	// Unripe fruit is still half leaf-coloured; it colours up as it swells.
	vec3 fr_skin = mix(mix(fr_leaf, fruit_color, 0.45), fruit_color, veg_fruit_ripe())
			* fr_shade;
	return mix(fr_far, fr_skin, clamp(fr_cluster, 0.0, 1.0));
}
