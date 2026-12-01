// F-032 Display Lab Phase 4: the sphere warp shared by display_sphere_warp
// (one projector's frame) and display_sphere_view (the studio sphere). The
// GPU half of core/displaylab/display_warp.gd (DisplayWarp): edit both, the
// warp selftest reads MAX_PROJ, ramp, graze_cos and GRAZE_BAND out of here.
//
// Frames: the rig's (GlobeMath: +Y north, longitude 0 on +Z, 90 E on +X).
// Projector k: lens at p_pos[k], basis columns p_bx / p_by / p_bz (forward is
// -p_bz), p_lens[k] = (sx, sy, off_h, off_v). Pixel (u, v) in [-1, 1], v up:
//   d = p_bx sx (u + off_h) + p_by sy (v + off_v) - p_bz
// The includer must include globe_eq.gdshaderinc first (globe_eq_sample).

const int MAX_PROJ = 4;
// How far past graze_cos a projector's score ramps to full.
const float GRAZE_BAND = 0.1;
// Summed score under this = the warp leaves the point dark.
const float COVER_EPS = 0.0001;

uniform int count = 0;
// Array sizes are MAX_PROJ (written out: 4).
uniform vec3 p_pos[4];
uniform vec3 p_bx[4];
uniform vec3 p_by[4];
uniform vec3 p_bz[4];
uniform vec4 p_lens[4];
uniform vec3 sphere_centre;
uniform float sphere_radius = 0.5;
// Room -> map frame before the spin: Rx(-tilt).
uniform mat3 tilt_inv;
// How far the map has turned (radians). The map moves EAST with a positive
// spin, so a surface point samples it at (its longitude - spin).
uniform float spin_rad = 0.0;
// Edge blend: the ramp (share of the half image) and the grazing cut-off.
uniform float ramp = 0.15;
uniform float graze_cos = 0.15;

vec3 warp_srgb_to_linear(vec3 c) {
	c = max(c, vec3(0.0));
	vec3 hi = pow((c + vec3(0.055)) / 1.055, vec3(2.4));
	vec3 lo = c / 12.92;
	return mix(lo, hi, step(vec3(0.04045), c));
}

vec3 warp_linear_to_srgb(vec3 c) {
	c = clamp(c, vec3(0.0), vec3(1.0));
	// The base of every pow() is clamped above zero.
	vec3 hi = 1.055 * pow(max(c, vec3(0.0000001)), vec3(1.0 / 2.4)) - vec3(0.055);
	vec3 lo = c * 12.92;
	return mix(lo, hi, step(vec3(0.0031308), c));
}

// The map direction shown at the surface point with room normal n: tilt,
// then the spin about the map's own axis (Ry(-spin)).
vec3 warp_map_dir(vec3 n, float spin) {
	vec3 m = tilt_inv * n;
	float cs = cos(spin);
	float sn = sin(spin);
	return vec3(m.x * cs - m.z * sn, m.y, m.x * sn + m.z * cs);
}

// (u, v, score) of projector k at the sphere point x with outward unit
// normal n. Score 0 = not lit, lit too flat, or on the very edge of the frame.
vec3 warp_uvs(int k, vec3 x, vec3 n) {
	vec3 d = x - p_pos[k];
	float dist = max(length(d), 0.000001);
	float cosv = -dot(d, n) / dist;
	float t = -dot(d, p_bz[k]);
	if (cosv <= 0.0 || t <= 0.000001) {
		return vec3(0.0);
	}
	vec4 l = p_lens[k];
	float u = dot(d, p_bx[k]) / t / l.x - l.z;
	float v = dot(d, p_by[k]) / t / l.y - l.w;
	float edge = min(1.0 - abs(u), 1.0 - abs(v));
	float s = smoothstep(0.0, max(ramp, 0.0001), edge) * smoothstep(graze_cos, graze_cos + GRAZE_BAND, cosv);
	return vec3(u, v, s);
}
