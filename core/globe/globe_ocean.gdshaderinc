// The sea as water (F-059): the mask and depth, the wind, and the Sun's glint
// (Cox and Munk). Mirrors GlobeOcean; the selftest reads these constants.
// Include after globe_eq.gdshaderinc.
const float OC_SLOPE_BASE = 0.003;
const float OC_SLOPE_PER_MS = 0.00512;
const float OC_F0 = 0.02;
const float OC_MU_MIN = 0.1;
const float OC_WIND_DEFAULT = 7.0;
const float OC_WIND_SCALE = 40.0;
const float OC_FADE_FAR = 0.30;
const float OC_FADE_NEAR = 0.10;
const float OC_MASK_LO = 0.25;
const float OC_MASK_HI = 0.50;
const float OC_POLE_LO = 0.99027;
const float OC_POLE_HI = 0.99619;
// The look of the glint: a hazy patch with one soft peak. Its size is Cox and
// Munk's; it falls off like exp(-FALL x angle), rounded at the middle by SOFT.
// Strength = K x (the physical peak) ^ POW, so wind dims it only a little.
const float OC_GLINT_K = 1.24;
const float OC_GLINT_POW = 0.3;
const float OC_GLINT_FALL = 1.6;
const float OC_GLINT_SOFT = 0.1;
// The most of a pixel the glint may take.
const float OC_GLINT_MAX = 0.78;
// A faint glint is blue-silver; it is sunlight from TINT_FULL up.
const float OC_TINT_FULL = 0.7;
// Under a low Sun (n.l from LOW_HI down to LOW_LO) even a faint glint is warm.
const float OC_LOW_LO = 0.15;
const float OC_LOW_HI = 0.50;
// The glint is gone below NEAR radii from the ground, whole from FAR.
const float OC_GLINT_NEAR = 0.35;
const float OC_GLINT_FAR = 0.90;
// The glint dies away toward a coast: the mask read COAST_LOD mips down (a
// blur some 400 km wide) is 0.5 or more over water of any depth; the glint is
// whole from COAST_HI (just under that) and gone at COAST_LO.
const float OC_COAST_LOD = 6.5;
const float OC_COAST_LO = 0.14;
const float OC_COAST_HI = 0.46;
// The sky mirrored in the sea: at most SKY_MAX, by day only.
const float OC_SKY_MAX = 0.30;
const float OC_SKY_DARK = -0.05;
const float OC_SKY_DAY = 0.25;
// Linear colours: sunlight, the sky, and what air takes from each channel
// per air mass (blue most, so a low Sun's glint is warm).
const vec3 OC_SUN = vec3(1.0, 0.97, 0.93);
const vec3 OC_SILVER = vec3(0.30, 0.52, 0.95);
const vec3 OC_SKY = vec3(0.13, 0.30, 0.82);
const vec3 OC_AIR = vec3(0.05, 0.10, 0.20);

uniform bool has_ocean = false;
uniform float ocean_amount = 0.0;
// 0 = not water, 128..255 = water with its depth to 200 m.
uniform sampler2D ocean_mask : filter_linear_mipmap, repeat_enable;
uniform bool has_ocean_wind = false;
// 360 x 360: the new wind field on top, the old one below (speed / 40).
uniform sampler2D ocean_wind_tex : filter_linear, repeat_enable;
uniform float ocean_wind_mix = 0.0;
uniform vec3 ocean_deep : source_color = vec3(0.015, 0.16, 0.34);
uniform vec3 ocean_shelf : source_color = vec3(0.055, 0.26, 0.40);
// Scales the glint and the sky's reflection (checks compare 0 with 1).
uniform float ocean_glint_gain = 1.0;

// x = how much this is open water (0 toward the poles), y = how shallow.
vec2 ocean_sample(vec3 n) {
	float v = globe_eq_sample(ocean_mask, n).r;
	float water = smoothstep(OC_MASK_LO, OC_MASK_HI, v)
		* (1.0 - smoothstep(OC_POLE_LO, OC_POLE_HI, abs(n.y)));
	return vec2(water, 1.0 - smoothstep(0.5, 1.0, v));
}

// m/s at a direction.
float ocean_wind(vec3 n) {
	if (!has_ocean_wind) {
		return OC_WIND_DEFAULT;
	}
	vec2 uv = globe_eq_uv(n);
	float y = clamp(uv.y * 0.5, 0.5 / 360.0, 179.5 / 360.0);
	float a = textureLod(ocean_wind_tex, vec2(uv.x, y + 0.5), 0.0).r;
	float b = textureLod(ocean_wind_tex, vec2(uv.x, y), 0.0).r;
	return mix(a, b, ocean_wind_mix) * OC_WIND_SCALE;
}

// How much of a pixel is the Sun (l) mirrored by the waves toward the eye
// (v), wind w m/s: 0..1. Wind makes the patch wider and a little dimmer.
float ocean_glint(vec3 n, vec3 l, vec3 v, float w) {
	float nl = dot(n, l);
	float nv = dot(n, v);
	float out_g = 0.0;
	if (nl > 0.0 && nv > 0.0) {
		vec3 hv = l + v;
		vec3 h = hv / max(length(hv), 1e-4);
		float cb = dot(n, h);
		if (cb >= 0.05) {
			float s2 = OC_SLOPE_BASE + OC_SLOPE_PER_MS * clamp(w, 0.0, 40.0);
			float cb2 = cb * cb;
			float t = max(1.0 - cb2, 0.0) / (cb2 * s2);
			float f = OC_F0 + (1.0 - OC_F0) * pow(max(1.0 - dot(h, v), 0.0), 5.0);
			float base = f / (4.0 * s2 * max(nv, OC_MU_MIN) * cb2 * cb2);
			float x = max(ocean_glint_gain, 0.0) * OC_GLINT_K * pow(max(base, 0.0), OC_GLINT_POW)
				* exp(-OC_GLINT_FALL * (sqrt(t + OC_GLINT_SOFT) - sqrt(OC_GLINT_SOFT)));
			float x2 = x * x / (OC_GLINT_MAX * OC_GLINT_MAX);
			// Close to x when small, never over OC_GLINT_MAX.
			out_g = x / pow(1.0 + x2 * x2, 0.25) * smoothstep(0.0, 0.10, nl);
		}
	}
	return out_g;
}

// The glint's colour at strength g: blue-silver when faint, sunlight when
// strong, after its way down through the air and back up (warm when the Sun
// or the eye is low).
vec3 ocean_sun_tint(float nl, float nv, float g) {
	float m = 1.0 / max(nl, OC_MU_MIN) + 1.0 / max(nv, OC_MU_MIN) - 2.0;
	float k = max(smoothstep(0.0, OC_TINT_FULL, g), 1.0 - smoothstep(OC_LOW_LO, OC_LOW_HI, nl));
	return mix(OC_SILVER, OC_SUN, k) * exp(-OC_AIR * max(m, 0.0));
}

// How much of a pixel is the sky mirrored in the sea (Schlick), by day.
float ocean_sky(float nv, float nl) {
	float f = OC_F0 + (1.0 - OC_F0) * pow(1.0 - clamp(nv, 0.0, 1.0), 5.0);
	return min(f, OC_SKY_MAX) * smoothstep(OC_SKY_DARK, OC_SKY_DAY, nl);
}

// How much of the glint a place keeps for the land round it: 1 on the open
// sea, falling toward a coast, so a bay's glint fades into its shores and is
// not a disc cut out by them.
float ocean_coast(vec3 n) {
	float v = textureLod(ocean_mask, globe_eq_uv(n), OC_COAST_LOD).r;
	return smoothstep(OC_COAST_LO, OC_COAST_HI, v);
}

// The glint against the camera's distance to the ground (radii).
float ocean_glint_fade(float d) {
	return smoothstep(OC_GLINT_NEAR, OC_GLINT_FAR, d);
}
