// The aurora, shared by the globe's aurora shells and the ground sky.
// MIRROR of core/globe/aurora_model.gd (AuroraModel): the constants below
// must match it, and globe_selftest reads them out of this file. Directions
// are unit vectors in the globe frame (GlobeMath: +Y north, lon 0 on +Z,
// 90° E on +X).

const float AUR_EQ_MID0 = 66.5;
const float AUR_EQ_PER_KP = 2.0;
const float AUR_EQ_NOON = 9.0;
const float AUR_WIDTH0 = 4.0;
const float AUR_WIDTH_PER_KP = 0.6;
const float AUR_OVATION_FULL = 30.0;
// OVATION reports a few % almost everywhere near the poles; below this the
// aurora is not visible.
const float AUR_OVATION_MIN = 5.0;
// Extinction toward the horizon per air mass beyond the zenith's (AuroraModel.EXT_K).
const float AUR_EXT_K = 0.15;
// Strength a dark-sky eye starts to see (AuroraModel.VISIBLE).
const float AUR_VISIBLE = 0.2;

uniform bool aurora_on = false;
uniform float aurora_kp = 2.0;
uniform vec3 aurora_pole = vec3(0.0, 1.0, 0.0);
uniform vec3 aurora_sun = vec3(1.0, 0.0, 0.0);
// NOAA SWPC OVATION nowcast (probability %, 360 x 181, x = longitude 0..359
// east, y = 90 - latitude), used instead of the Kp oval near the present.
uniform bool aurora_use_ovation = false;
uniform sampler2D aurora_ovation : filter_linear, repeat_enable;
uniform float aurora_gain = 1.0;

float aur_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float aur_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(aur_hash(i), aur_hash(i + vec2(1.0, 0.0)), u.x),
		mix(aur_hash(i + vec2(0.0, 1.0)), aur_hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

// [angle round the dipole axis (radians), angle from magnetic midnight].
vec2 aur_mag_angles(vec3 p) {
	vec3 a = p - aurora_pole * dot(p, aurora_pole);
	vec3 s = aurora_sun - aurora_pole * dot(aurora_sun, aurora_pole);
	vec3 ref = normalize(cross(aurora_pole, vec3(0.0, 0.0, 1.0)));
	vec3 ref2 = cross(aurora_pole, ref);
	float lon = atan(dot(a, ref2), dot(a, ref));
	float c = clamp(dot(normalize(a + 1e-6), normalize(s + 1e-6)), -1.0, 1.0);
	return vec2(lon, PI - acos(c));
}

float aur_model(vec3 p, float fold) {
	float ml = abs(degrees(asin(clamp(dot(p, aurora_pole), -1.0, 1.0)))) + fold;
	float phi = aur_mag_angles(p).y;
	float w = (AUR_WIDTH0 + AUR_WIDTH_PER_KP * aurora_kp) * (0.55 + 0.45 * cos(phi));
	float c = AUR_EQ_MID0 - AUR_EQ_PER_KP * aurora_kp + AUR_EQ_NOON * 0.5 * (1.0 - cos(phi)) + 0.5 * w;
	float x = (ml - c) / (0.5 * w);
	float bright = clamp((aurora_kp + 0.5) / 5.0, 0.0, 1.6) * (0.55 + 0.45 * cos(phi));
	return bright * exp(-2.0 * x * x);
}

float aur_ovation(vec3 p) {
	float lat = degrees(asin(clamp(p.y, -1.0, 1.0)));
	float lon = degrees(atan(p.x, p.z));
	vec2 uv = vec2((mod(lon, 360.0) + 0.5) / 360.0, (90.0 - lat + 0.5) / 181.0);
	float pc = textureLod(aurora_ovation, uv, 0.0).r * 100.0;
	return max(pc - AUR_OVATION_MIN, 0.0) / (AUR_OVATION_FULL - AUR_OVATION_MIN);
}

// The aurora's brightness at a point of the sky's emission layer, with the
// curtains: folds that wander along the oval (a wavy band, slowly moving) and
// fine rays along magnetic longitude, both on real time `t` (seconds).
float aurora_at(vec3 p, float t) {
	vec2 mg = aur_mag_angles(p);
	float fold = 1.4 * sin(mg.x * 7.0 + t * 0.021) + 0.8 * sin(mg.x * 17.0 - t * 0.037);
	float s = aurora_use_ovation ? aur_ovation(normalize(p + vec3(0.0, fold * 0.0035, 0.0))) : aur_model(p, fold);
	float rays = aur_noise(vec2(mg.x * 260.0 + t * 0.05, t * 0.02));
	rays = mix(0.35, 1.0, rays * rays);
	float shimmer = 0.85 + 0.15 * aur_noise(vec2(mg.x * 60.0 - t * 0.4, t * 0.3));
	return s * rays * shimmer * aurora_gain;
}

// The band's fold at a magnetic longitude (degrees of latitude), the same
// wander aurora_at folds into the model. The curtain mesh moves its geometry
// by it (vertex stage) and then reads the smooth band at the undisplaced
// foot, so the sheet ripples without the brightness sliding off it.
float aur_fold(float mag_lon, float t, float phase) {
	return 0.8 * sin(mag_lon * 7.0 + t * 0.021 + phase) + 0.45 * sin(mag_lon * 17.0 - t * 0.037 + phase * 1.7)
		+ 0.22 * sin(mag_lon * 41.0 + t * 0.09 + phase * 2.3);
}

// The smooth band (no fold) with the fine rays: what a curtain sheet is lit
// by at its footpoint. `ray_detail` sharpens the rays (1 = the shell's).
float aurora_band(vec3 p, float t, float ray_detail) {
	vec2 mg = aur_mag_angles(p);
	float s = aurora_use_ovation ? aur_ovation(p) : aur_model(p, 0.0);
	float r1 = aur_noise(vec2(mg.x * 260.0 + t * 0.05, t * 0.02));
	float r2 = aur_noise(vec2(mg.x * 900.0 - t * 0.11, t * 0.07));
	float rays = mix(0.3, 1.0, r1 * r1) * mix(1.0 - 0.55 * ray_detail, 1.0, r2);
	float shimmer = 0.85 + 0.15 * aur_noise(vec2(mg.x * 60.0 - t * 0.4, t * 0.3));
	return s * rays * shimmer * aurora_gain;
}

// Emission colours: the 557.7 nm green line low down, the 630 nm red line
// above ~200 km, a purple-pink fringe (N2) under strong aurora.
// (Linear colour: a little red or blue here turns grey once it is dim.)
const vec3 AUR_GREEN = vec3(0.05, 1.00, 0.26);
const vec3 AUR_RED = vec3(1.00, 0.06, 0.14);
const vec3 AUR_FRINGE = vec3(0.55, 0.08, 0.80);

// --- From the ground (the sky shader) ---------------------------------------
// The site and its local east / north in the globe frame, and how bright the
// aurora is drawn in the sky.
uniform vec3 aurora_site = vec3(0.0, 1.0, 0.0);
uniform vec3 aurora_east = vec3(1.0, 0.0, 0.0);
uniform vec3 aurora_north = vec3(0.0, 0.0, -1.0);
uniform float aurora_sky_gain = 0.12;

// Kasten & Young (1989) air mass (AuroraModel.air_mass).
float aur_air_mass(float elev_deg) {
	float e = max(elev_deg, 0.0);
	return 1.0 / (sin(radians(e)) + 0.50572 * pow(e + 6.07995, -1.6364));
}

// The aurora as curtains, seen from the ground only (the globe keeps its
// shells and sheets). WHERE is the shared oval (or OVATION); inside it a few
// arcs (one every ARC_SPACING degrees of magnetic latitude, each switched on
// and off by slow noise, so 1-3 show at a time), folded along magnetic
// longitude on a tens-of-seconds scale, with fine rays along the field and a
// diffuse glow under them. `soft` (degrees) widens an arc where one pixel
// covers more of the layer, so far curtains do not flicker. `sheet` 1 = the
// arcs (the green layer), 0 = only the diffuse glow (the red layer above).
const float AUR_ARC_SPACING = 2.3;
float aur_ground_curtain(vec3 p, float t, float soft, float sheet) {
	vec2 mg = aur_mag_angles(p);
	float env = aurora_use_ovation ? aur_ovation(p) : aur_model(p, 0.0);
	if (env <= 0.002) {
		return 0.0;
	}
	float ml = abs(degrees(asin(clamp(dot(p, aurora_pole), -1.0, 1.0))));
	// Folds (degrees of latitude): a slow swing, faster kinks, small curls.
	float fold = 0.7 * sin(mg.x * 19.0 + t * 0.09) + 0.35 * sin(mg.x * 53.0 - t * 0.23)
		+ 0.14 * sin(mg.x * 137.0 + t * 0.55) + 0.5 * (aur_noise(vec2(mg.x * 30.0, t * 0.04)) - 0.5);
	float ph = (ml + fold) / AUR_ARC_SPACING + t * 0.0025;
	float k = floor(ph + 0.5);
	float d = abs(ph - k) * AUR_ARC_SPACING;
	// Each arc comes and goes along the oval and over minutes.
	float on = aur_noise(vec2(k * 7.31 + mg.x * 4.0, t * 0.012 + k * 3.7));
	on = smoothstep(0.2, 0.6, on);
	float w = 0.12 + soft;
	float arc = exp(-(d * d) / (w * w)) * (0.12 / w) * on;
	// Rays along the field: streaks across magnetic longitude.
	float r1 = aur_noise(vec2(mg.x * 620.0 + t * 0.25, t * 0.5));
	float r2 = aur_noise(vec2(mg.x * 170.0 - t * 0.09, t * 0.17));
	float rays = mix(0.35, 1.0, r1) * mix(0.55, 1.0, r2);
	// Patches brighten and fade over tens of seconds.
	float pulse = 0.7 + 0.3 * aur_noise(vec2(mg.x * 9.0 + t * 0.02, t * 0.045));
	float body = mix(0.5, 0.12 + 5.5 * arc * rays, sheet);
	return env * body * pulse * aurora_gain;
}

// What a sky direction `eye` (world: +Y up, north = -Z, east = +X) sees of
// the aurora: the ray is followed to six heights through the emission layer
// (100–260 km), each the point on the globe below it, so a curtain hundreds of
// km away stands low over the horizon and one overhead fills the sky. The
// green line peaks near 110 km with a sharp lower border, red above ~200 km.
// No horizon boost: the air dims the last degrees (AuroraModel.extinction),
// and a sky too faint for the eye is left dark.
vec3 aurora_sky(vec3 eye, float t) {
	if (!aurora_on || eye.y <= 0.0) {
		return vec3(0.0);
	}
	vec3 h = normalize(vec3(eye.x, 0.0, eye.z) + vec3(1e-5, 0.0, 0.0));
	vec3 dir = aurora_north * (-h.z) + aurora_east * h.x;
	float e = asin(clamp(eye.y, 0.0, 1.0));
	float ed = degrees(e);
	// How much of the layer one pixel spans grows toward the horizon.
	float soft = 0.02 / max(eye.y, 0.03);
	vec3 col = vec3(0.0);
	float peak = 0.0;
	for (int i = 0; i < 6; i++) {
		float hk = i == 0 ? 100.0 : (i == 1 ? 112.0 : (i == 2 ? 130.0 : (i == 3 ? 160.0 : (i == 4 ? 205.0 : 260.0))));
		float g = acos(clamp(6371.0 * cos(e) / (6371.0 + hk), -1.0, 1.0)) - e;
		vec3 p = normalize(aurora_site * cos(g) + dir * sin(g));
		float s = aur_ground_curtain(p, t, soft, i <= 3 ? 1.0 : 0.25);
		float gw = i == 0 ? 0.35 : (i == 1 ? 1.0 : (i == 2 ? 0.75 : (i == 3 ? 0.4 : (i == 4 ? 0.12 : 0.04))));
		float rw = i < 3 ? 0.0 : (i == 3 ? 0.06 : (i == 4 ? 0.22 : 0.28));
		vec3 green = i == 0 ? mix(AUR_GREEN, AUR_FRINGE, 0.35 * smoothstep(5.5, 8.5, aurora_kp)) : AUR_GREEN;
		col += (green * gw + AUR_RED * rw) * s;
		if (i == 1) {
			// The oval itself (no curtain detail) at the green line's height:
			// what AuroraModel.sky_strength judges as seen or not.
			peak = aurora_use_ovation ? aur_ovation(p) : aur_model(p, 0.0);
		}
	}
	col *= 0.6;
	// Air in the way.
	float ext = exp(-AUR_EXT_K * (aur_air_mass(ed) - 1.0));
	// Fainter than a dark-adapted eye picks out: nothing.
	float seen = smoothstep(0.35 * AUR_VISIBLE, AUR_VISIBLE, peak * ext);
	return col * ext * seen * smoothstep(0.0, 0.02, eye.y) * aurora_sky_gain;
}
