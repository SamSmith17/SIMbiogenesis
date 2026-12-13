// The look of inland water (F-044 slice 6): ONE material language for still
// areas (terrain_water), mapped rivers (terrain_river) and stream strips
// (stream_water). Each of those is a body include with its own vertex stage
// and two thin .gdshader files:
//   <name>_simple.gdshader   no screen or depth read (Water quality: Simple)
//   <name>.gdshader          #define WL_SCREEN: refraction, depth colour, the
//                            sky taken from the screen (Clear), and from the
//                            `water_quality` global, marched reflections and
//                            rain rings (Reflective), longer rays, fine waves
//                            and caustics (Full).
// WaterLook (core/water/water_look.gd) owns the tier -> shader map and swaps
// the shader of every water material when the setting changes.
//
// The includer declares `global uniform int water_quality` first
// (water_quality.gdshaderinc).
//
// Light model:
//   - the surface reflects by Fresnel (Schlick 1994, F0 = 0.02 for water);
//   - what is not reflected enters the water: the bed behind it is seen
//     through Beer-Lambert absorption (red goes first), and the water's own
//     back-scatter (a grey-green body colour) takes over with depth. The blue
//     of water comes from the reflected sky, never from the body colour;
//   - the sun's and moon's glint is the engine's own specular light (it knows
//     cloud dimming and shadows); SPECULAR 0.354 gives F0 = 0.16 s^2 = 0.02;
//   - the engine's ambient and sky radiance are OFF for these materials
//     (render_mode ambient_light_disabled): the radiance is scaled by the
//     player's ambient setting and by the tier-0 sky, so it is often near
//     black. The sky reflected here is the sky on screen where the mirrored
//     direction is on screen, else two colours Main pushes for the hour.
//
// No engine clock: everything moves on the cosmetic clock `fx_time_water` (SimFxRate,
// frozen while paused). No sin() hash: cell_hash is integer-cell based.

// Seconds on the water clock (wrapped by SimFxRate).
global uniform float fx_time_water;
// rgb: the sky's radiance overhead at this hour (linear). a: daylight 0..1.
global uniform vec4 water_sky_zenith;
// rgb: the sky's radiance at the horizon (the haze colour). a: rain 0..1.
global uniform vec4 water_sky_horizon;
// xy: how far the wind has carried the ripples (m, integrated and wrapped on
// the CPU). z: wind strength 0..1. w: the downwind direction (radians, atan2(z, x)).
global uniform vec4 water_wind;

// Algae and water plants (AquaticLife / AquaticRuntime): what lives in the
// water tints it and shortens the view into it; what floats on it is drawn
// over it. All zero = the water as before.
#include "res://core/water/water_life.gdshaderinc"

// What the water body scatters back (its colour where it is deep), linear
// diffuse reflectance. Natural fresh water: a few percent, grey-green.
uniform vec3 body_color : source_color = vec3(0.21, 0.27, 0.20);
// Absorption + scattering loss per metre of path (r, g, b). Pure water is
// (0.34, 0.06, 0.01) /m at 650 / 550 / 450 nm (Pope & Fry 1997); dissolved
// organic matter and silt add most in the blue. These are for a moderately
// clear river (Secchi depth about 2 m); an estimate.
uniform vec3 absorb_per_m = vec3(0.80, 0.42, 0.58);
// Slope of the ripples at full strength. With three octaves this gives an
// rms slope near 0.12 in a wind patch (Cox & Munk 1954: 0.1 to 0.2 for 2 to
// 7 m/s of wind).
uniform float ripple_strength : hint_range(0.0, 1.0) = 0.16;
// Share of the ripple strength left on glassy water between the wind patches.
uniform float calm_share : hint_range(0.0, 1.0) = 0.10;
// Roughness of a smooth patch seen close, and what lost ripple detail adds.
uniform float base_roughness : hint_range(0.0, 0.3) = 0.045;
uniform float far_roughness : hint_range(0.0, 0.6) = 0.22;
// Metres of water at the edge over which the surface fades in.
uniform float shore_m : hint_range(0.005, 1.0) = 0.06;
// How far the bed appears to shift under the ripples (screen share at 1 m).
uniform float refraction : hint_range(0.0, 0.3) = 0.06;
// Depth a mapped area is given where the terrain holds no bed (m): at the
// bank, and what it grows to over `virtual_run_m` metres from the bank.
uniform float virtual_shore_m = 0.25;
uniform float virtual_deep_m = 3.0;
uniform float virtual_run_m = 7.0;
uniform vec3 foam_color : source_color = vec3(0.86, 0.90, 0.90);
// Brightness of the reflected sky and of marched reflections.
uniform float reflect_gain : hint_range(0.0, 2.0) = 1.0;

// GL Compatibility gets the Clear body at every tier: no marched rays.
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
#define WL_NO_MARCH
#endif

#ifdef WL_SCREEN
uniform sampler2D wl_screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D wl_depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
#endif

const float WL_F0 = 0.02;
// Engine SPECULAR for F0 0.02 (F0 = 0.16 * SPECULAR^2).
const float WL_SPECULAR = 0.354;
// 1 / 1.333^2: Snell's law for the ray that enters the water.
const float WL_ETA2 = 0.5627;
// Reflected sky from the screen is capped here (the sun's disc is the engine's
// specular light; it must not be counted twice).
const float WL_SKY_CAP = 3.0;

// --- noise -----------------------------------------------------------------

// Hash of an integer cell (Dave Hoskins' hash12, sine-free; the sea's).
float wl_cell_hash(vec2 c) {
	vec2 w = mod(c, 289.0);
	vec3 p3 = fract(vec3(w.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Value noise with its gradient (Quilez, "value noise derivatives"), quintic
// interpolation so the gradient is smooth across cells. x: value 0..1, yz: d/dp.
vec3 wl_noised(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	vec2 du = 30.0 * f * f * (f * (f - 2.0) + 1.0);
	float a = wl_cell_hash(i);
	float b = wl_cell_hash(i + vec2(1.0, 0.0));
	float c = wl_cell_hash(i + vec2(0.0, 1.0));
	float d = wl_cell_hash(i + vec2(1.0, 1.0));
	float k1 = b - a;
	float k2 = c - a;
	float k4 = a - b - c + d;
	return vec3(a + k1 * u.x + k2 * u.y + k4 * u.x * u.y, du * (vec2(k1, k2) + k4 * u.yx));
}

float wl_noise(vec2 p) {
	return wl_noised(p).x;
}

vec2 wl_rot(vec2 p, float c, float s) {
	return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// How much of a pattern of `freq` cycles per metre survives a pixel `foot`
// metres across (1 = all of it, 0 = averaged away before Nyquist).
float wl_keep(float foot, float freq) {
	return 1.0 - smoothstep(0.22, 0.60, foot * freq);
}

// One octave: the slope (world x, z) of noise at `freq`, turned by (c, s),
// moved by `shift` (m). Slope is per metre times amp / freq, so every octave
// has the same steepness at amp 1.
vec2 wl_octave(vec2 xz, float freq, float c, float s, vec2 shift) {
	vec2 q = wl_rot(xz + shift, c, s) * freq;
	vec2 g = wl_noised(q).yz;
	// Back to world axes (the transpose of the turn).
	return wl_rot(g, c, -s);
}

// Wind ripples on still water. `xz` world metres, `foot` the pixel's size on
// the water (m), `fine` adds the finest octave (Full), `octaves` 2..3.
// Returns the slope; `lost` is the share of the ripple energy the pixel can
// no longer show (it becomes roughness).
vec2 wl_wind_ripples(vec2 xz, float foot, int octaves, bool fine, out float lost) {
	float t = fx_time_water;
	vec2 drift = water_wind.xy;
	float wind = clamp(water_wind.z, 0.0, 1.0);
	// Cat's paws: patches the wind touches, glassy between them. The patches
	// are tens of metres across and drift with the wind.
	float paws = wl_noise(wl_rot(xz + drift * 1.6, 0.94, 0.34) * 0.021);
	float paws_k = wl_keep(foot, 0.057);
	if (paws_k > 0.0) {
		float fine_paws = wl_noise(wl_rot(xz + drift * 2.1, 0.31, 0.95) * 0.057 + 7.3);
		paws = mix(paws, 0.6 * paws + 0.4 * fine_paws, paws_k);
	}
	float lo = mix(0.62, 0.28, wind);
	float patch_k = mix(calm_share, 1.0, smoothstep(lo, lo + 0.22, paws));
	patch_k *= mix(0.55, 1.25, wind);
	// The pattern is stretched across the wind (crests lie across it).
	float wa = water_wind.w;
	vec2 wdir = vec2(cos(wa), sin(wa));
	vec2 slope = vec2(0.0);
	float kept = 0.0;
	float total = 0.0;
	// Octave 1: 3.4 m.
	float k1 = wl_keep(foot, 0.29);
	total += 1.0;
	if (k1 > 0.0) {
		slope += wl_octave(xz, 0.29, 0.83, 0.56, drift * 1.0 + wdir * t * 0.22) * k1;
		kept += k1;
	}
	// Octave 2: 1.2 m, crossing the first.
	float k2 = wl_keep(foot, 0.83);
	total += 0.64;
	if (k2 > 0.0) {
		slope += wl_octave(xz, 0.83, 0.26, 0.97, drift * 1.3 - vec2(wdir.y, -wdir.x) * t * 0.11) * (0.8 * k2);
		kept += 0.64 * k2;
	}
	if (octaves > 2) {
		// Octave 3: 0.43 m.
		float k3 = wl_keep(foot, 2.3);
		total += 0.36;
		if (k3 > 0.0) {
			slope += wl_octave(xz, 2.3, -0.52, 0.85, drift * 1.7 + wdir * t * 0.31) * (0.6 * k3);
			kept += 0.36 * k3;
		}
	}
	if (fine) {
		// Octave 4: 0.16 m, only ever seen close.
		float k4 = wl_keep(foot, 6.1);
		total += 0.16;
		if (k4 > 0.0) {
			slope += wl_octave(xz, 6.1, 0.71, -0.70, drift * 2.0 + wdir * t * 0.4) * (0.4 * k4);
			kept += 0.16 * k4;
		}
	}
	lost = (1.0 - kept / total) * patch_k;
	return slope * (ripple_strength * patch_k);
}

// Ripples carried by a current: two copies of the pattern ride along `dir`
// half a cycle apart and cross-fade (a flow map: Vlachos, "Water Flow in
// Portal 2", SIGGRAPH 2010), so the pattern moves with the water for ever and
// never stretches. The blend is weighted to keep the pattern's strength
// constant (w0^2 + w1^2 normalised), so there is no pulse at the hand-over.
// `speed_ms` the surface speed, `freq` the first octave (cycles per metre: a
// river 0.7, a stream 2.4), `octaves` 1..2. The slope ACROSS the current is
// damped, so the waves stand across it as on running water. (The pattern
// itself is isotropic in world space: coordinates turned by a per-vertex
// direction slide by metres far from the origin.)
vec2 wl_flow_ripples(vec2 xz, vec2 dir, float speed_ms, float foot, int octaves, float freq, out float lost) {
	float t = fx_time_water;
	// A cycle lasts CYCLE_S; the pattern is carried at most speed * CYCLE_S / 2
	// from where it belongs before it is handed over.
	const float CYCLE_S = 3.2;
	float ph0 = fract(t / CYCLE_S);
	float ph1 = fract(t / CYCLE_S + 0.5);
	float w0 = 1.0 - abs(ph0 * 2.0 - 1.0);
	float w1 = 1.0 - w0;
	float norm = inversesqrt(w0 * w0 + w1 * w1);
	vec2 adv0 = -dir * (speed_ms * CYCLE_S * (ph0 - 0.5));
	vec2 adv1 = -dir * (speed_ms * CYCLE_S * (ph1 - 0.5)) + vec2(37.3, 11.9);
	vec2 slope = vec2(0.0);
	float kept = 0.0;
	float total = 1.0;
	float k1 = wl_keep(foot, freq);
	if (k1 > 0.0) {
		vec2 a = wl_octave(xz, freq, 0.80, 0.60, adv0);
		vec2 b = wl_octave(xz, freq, 0.80, 0.60, adv1);
		slope += (a * w0 + b * w1) * (norm * k1);
		kept += k1;
	}
	if (octaves > 1) {
		total += 0.5;
		float f2 = freq * 2.9;
		float k2 = wl_keep(foot, f2);
		if (k2 > 0.0) {
			vec2 a2 = wl_octave(xz, f2, -0.45, 0.89, adv0 * 1.15);
			vec2 b2 = wl_octave(xz, f2, -0.45, 0.89, adv1 * 1.15);
			slope += (a2 * w0 + b2 * w1) * (norm * 0.7 * k2);
			kept += 0.5 * k2;
		}
	}
	lost = 1.0 - kept / total;
	// Waves stand across the current: keep the slope along it, damp the rest.
	vec2 across = vec2(-dir.y, dir.x);
	slope = dir * dot(slope, dir) * 1.25 + across * dot(slope, across) * 0.4;
	return slope * ripple_strength;
}

// A slope no steeper than `limit` (a ripple never stands on end).
vec2 wl_limit_slope(vec2 slope, float limit) {
	float len = length(slope);
	return len > limit ? slope * (limit / len) : slope;
}

// Noise carried by a current the same way (0..1): white water and flood foam.
float wl_flow_noise(vec2 xz, vec2 dir, float speed_ms, float freq) {
	float t = fx_time_water;
	const float CYCLE_S = 2.6;
	float ph0 = fract(t / CYCLE_S);
	float ph1 = fract(t / CYCLE_S + 0.5);
	float w0 = 1.0 - abs(ph0 * 2.0 - 1.0);
	vec2 p = wl_rot(xz, 0.80, 0.60) * freq;
	vec2 d = wl_rot(dir, 0.80, 0.60) * (freq * speed_ms * CYCLE_S);
	float a = wl_noise(p - d * (ph0 - 0.5));
	float b = wl_noise(p - d * (ph1 - 0.5) + vec2(19.7, 5.3));
	float fine_a = wl_noise((p - d * (ph0 - 0.5)) * 2.7 + 3.1);
	float fine_b = wl_noise((p - d * (ph1 - 0.5)) * 2.7 + 8.9);
	return mix(b * 0.65 + fine_b * 0.35, a * 0.65 + fine_a * 0.35, w0);
}

// Rings of rain drops: the slope they add. `rain` 0..1 is the share of cells
// with a drop in flight. Each cell's drop lands at a hashed moment of the
// water clock, its ring grows to under half a cell and dies away.
vec2 wl_rain_rings(vec2 xz, float rain) {
	vec2 slope = vec2(0.0);
	for (int li = 0; li < 2; li++) {
		float fl = float(li);
		vec2 q = wl_rot(xz, 0.92 - fl * 0.5, 0.39 + fl * 0.5) * (1.9 + fl * 1.1) + fl * 23.7;
		vec2 c = floor(q);
		vec2 f = q - c - 0.5;
		float h = wl_cell_hash(c + fl * 71.0);
		float h2 = wl_cell_hash(c.yx + 13.0 + fl * 29.0);
		if (h2 > rain) {
			continue;
		}
		// Where in the cell the drop lands (kept clear of the cell's edge).
		vec2 o = (vec2(h, fract(h * 57.31)) - 0.5) * 0.3;
		vec2 v = f - o;
		float r = length(v);
		float ph = fract(fx_time_water * (0.9 + 0.5 * h2) + h * 9.0);
		float ring = ph * 0.34;
		float w = (r - ring) * 30.0;
		float amp = (1.0 - ph) * (1.0 - ph) * (1.0 - smoothstep(0.30, 0.36, r));
		// A short wave packet across the ring; its slope points along the radius.
		slope += (v / max(r, 1e-3)) * (-sin(w) * exp(-w * w * 0.22) * amp);
	}
	return slope * 0.55;
}

// --- optics ----------------------------------------------------------------

// A wave face tilted further from the eye than the view's own grazing angle is
// hidden behind its crest on real water; a flat mesh would show it as a hard
// patch of pure sky. `slope`'s component away from the eye is eased under half
// the tangent of the view's elevation, so the mirrored ray also stays above the
// horizon (r.y = 2 (n.v) n.y - v.y >= 0).
vec2 wl_visible_slope(vec2 slope, vec3 view_dir) {
	float flat_len = max(length(view_dir.xz), 1e-3);
	vec2 h = view_dir.xz / flat_len;
	float lim = max(0.5 * view_dir.y / flat_len, 0.01);
	float a = dot(slope, h);
	return a <= 0.0 ? slope : slope + h * (lim * (1.0 - exp(-a / lim)) - a);
}

// Schlick's Fresnel for water.
float wl_fresnel(float ndv) {
	float m = 1.0 - clamp(ndv, 0.0, 1.0);
	float m2 = m * m;
	return WL_F0 + (1.0 - WL_F0) * m2 * m2 * m;
}

// The two-colour sky Main pushes, in the direction `r` (world, unit).
vec3 wl_sky_model(vec3 r) {
	float up = clamp(r.y, 0.0, 1.0);
	// Ripples mostly mirror the low sky, and the zenith colour is the sky's
	// deepest blue: lean toward the horizon so this agrees with the sky the
	// screen shows at the same height.
	return mix(water_sky_horizon.rgb, water_sky_zenith.rgb, 0.95 * pow(up, 0.6));
}

// Depth a mapped area is given at `bank_m` metres from its bank.
float wl_virtual_depth(float bank_m) {
	return virtual_shore_m + (virtual_deep_m - virtual_shore_m) * (1.0 - exp(-max(bank_m, 0.0) / virtual_run_m));
}

// Metres of water a ray crosses to reach a bed `depth_m` under the surface,
// entering at cosine `ndv` to the vertical (Snell).
float wl_path(float depth_m, float ndv) {
	float cos_t = sqrt(1.0 - WL_ETA2 * (1.0 - ndv * ndv));
	return depth_m / max(cos_t, 0.3);
}

struct WlSurface {
	vec3 world_pos;
	// Unit vector from the surface to the camera, world space.
	vec3 view_dir;
	// Surface slope (d height / dx, d height / dz).
	vec2 slope;
	// Share of ripple detail lost to distance, 0..1.
	float lost;
	// Depth to give the water where the scene holds no bed (m); 0 = use the
	// scene's bed only.
	float virtual_depth;
	// 1 inside the surface, 0 at an edge of the mesh that must fade out.
	float edge;
	// Interior of a mapped area, 0..1: 1 keeps the surface whatever the
	// terrain under it says.
	float interior;
	// White water / foam 0..1.
	float foam;
	// Muddiness: scales absorption (1 = the material's own).
	float turbidity;
	// 1 where the scene behind is NOT the bed (a mapped area lies on a photo
	// of the same water): nothing shows through, only the water's own colour.
	float bed_hidden;
	// The pixel's size on the water (m).
	float foot;
	// What lives in it (wlf_life_at / wlf_none, set by the body):
	float life_algae;
	float life_cover;
	int life_kind;
	int life_tint;
	// Metres to the bank (a large number when the body does not know).
	float shore_m;
};

// Fills the life fields of `s` at its own point.
void wl_set_life(inout WlSurface s, bool flowing, float speed_ms, float wls_bank_m) {
	WlLife l = wlf_life_at(s.world_pos.xz, flowing, speed_ms);
	s.life_algae = l.algae;
	s.life_cover = l.cover;
	s.life_kind = l.kind;
	s.life_tint = l.tint;
	s.shore_m = wls_bank_m;
}

void wl_no_life(inout WlSurface s) {
	s.life_algae = 0.0;
	s.life_cover = 0.0;
	s.life_kind = WLF_NONE;
	s.life_tint = 0;
	s.shore_m = 100.0;
}

WlLife wl_life_of(WlSurface s) {
	WlLife l;
	l.algae = s.life_algae;
	l.cover = s.life_cover;
	l.kind = s.life_kind;
	l.tint = s.life_tint;
	return l;
}

struct WlResult {
	vec3 normal;     // world
	vec3 albedo;
	vec3 emission;
	float roughness;
	float specular;
	float alpha;     // used by the Simple variants only
};

#ifdef WL_SCREEN

// View-space z (negative in front of the camera) of a depth sample.
float wl_view_z(vec2 uv, float raw, mat4 inv_proj) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 p = inv_proj * vec4(uv * 2.0 - 1.0, raw * 2.0 - 1.0, 1.0);
#else
	vec4 p = inv_proj * vec4(uv * 2.0 - 1.0, raw, 1.0);
#endif
	float w = abs(p.w) < 1e-7 ? 1e-7 : p.w;
	return p.z / w;
}

vec3 wl_view_pos(vec2 uv, float raw, mat4 inv_proj) {
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 p = inv_proj * vec4(uv * 2.0 - 1.0, raw * 2.0 - 1.0, 1.0);
#else
	vec4 p = inv_proj * vec4(uv * 2.0 - 1.0, raw, 1.0);
#endif
	float w = abs(p.w) < 1e-7 ? 1e-7 : p.w;
	return p.xyz / w;
}

// 1 well inside the screen, 0 at its edge.
float wl_screen_fade(vec2 uv) {
	vec2 m = min(uv, 1.0 - uv);
	return smoothstep(0.0, 0.15, m.x) * smoothstep(0.0, 0.15, m.y);
}

// The sky in the mirrored direction `rv` (view space, unit), taken from the
// screen. The direction is CLAMPED into the screen, so one that points above
// the top edge takes the sky along that edge: there is no line where the
// screen ends. Only what is far counts (the sky, a distant ridge): anything
// near would be reflected in the wrong place, and the two-colour sky stands
// in for it. A ridge (not sky) fades out with the water's own distance: far
// ripples average it away. rgb + how much of it to use.
vec4 wl_sky_from_screen(vec3 rv, float own_dist, mat4 proj, mat4 inv_proj) {
	// In front of the camera, with a wide band before it turns away.
	float front = smoothstep(0.03, 0.30, -rv.z);
	if (front <= 0.0) {
		return vec4(0.0);
	}
	vec4 clip = proj * vec4(rv, 0.0);
	vec2 uv0 = clip.xy / max(clip.w, 1e-4) * 0.5 + 0.5;
	vec2 uv = clamp(uv0, vec2(0.03), vec2(0.97));
	float raw = textureLod(wl_depth_tex, uv, 0.0).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	bool is_sky = raw > 0.999999;
#else
	bool is_sky = raw < 1e-6;
#endif
	float far_k = 1.0;
	if (!is_sky) {
		float dist = -wl_view_z(uv, raw, inv_proj);
		far_k = smoothstep(max(150.0, own_dist * 3.0), max(400.0, own_dist * 6.0), dist);
		far_k *= 1.0 - smoothstep(120.0, 450.0, own_dist);
		// Past the top edge the sky goes on, a hillside does not: held there its
		// last row would smear down the water in stripes. It fades out before the
		// edge instead (the sides may run a little past theirs).
		far_k *= 1.0 - smoothstep(0.38, 0.49, abs(uv0.y - 0.5));
		far_k *= 1.0 - smoothstep(0.52, 0.80, abs(uv0.x - 0.5));
		if (far_k <= 0.0) {
			return vec4(0.0);
		}
	}
	vec3 col = min(textureLod(wl_screen_tex, uv, 0.0).rgb, vec3(WL_SKY_CAP));
	// Past the top of the screen the pushed sky takes over in a wide band, so a
	// column that ends in sky and one that ends in land meet in one colour.
	float top = 1.0 - smoothstep(0.38, 0.60, abs(uv0.y - 0.5));
	return vec4(col, front * far_k * top);
}

// Marched screen-space reflection from `p` along `rv` (view space). Bounded:
// at most 24 steps and 4 refinements. A hit is taken only where the ray has
// just passed behind a surface (within `thick`): something standing in front
// of the ray, nearer the camera, is passed over. rgb + hit strength.
vec4 wl_ssr(vec3 p, vec3 rv, int steps, float reach_m, float jitter, mat4 proj, mat4 inv_proj) {
	float prev_t = 0.0;
	float inv_n = 1.0 / float(steps);
	for (int i = 1; i <= 24; i++) {
		if (i > steps) {
			break;
		}
		// Steps grow with distance: short ones for the bank at the water's
		// edge, long ones for the far shore.
		float fi = (float(i) - 1.0 + jitter) * inv_n;
		float t = reach_m * (0.15 * fi + 0.85 * fi * fi) + 0.05;
		vec3 q = p + rv * t;
		vec4 clip = proj * vec4(q, 1.0);
		if (clip.w <= 1e-5) {
			break;
		}
		vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
		if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
			break;
		}
		float sz = wl_view_z(uv, textureLod(wl_depth_tex, uv, 0.0).r, inv_proj);
		float behind = sz - q.z;
		float thick = (t - prev_t) * 1.3 + 0.25 + 0.02 * t;
		if (behind > 0.0 && behind < thick) {
			// Refine between the last point in front and this one.
			float lo = prev_t;
			float hi = t;
			for (int k = 0; k < 4; k++) {
				float mid = 0.5 * (lo + hi);
				vec3 qm = p + rv * mid;
				vec4 cm = proj * vec4(qm, 1.0);
				vec2 um = cm.xy / max(cm.w, 1e-5) * 0.5 + 0.5;
				float zm = wl_view_z(um, textureLod(wl_depth_tex, um, 0.0).r, inv_proj);
				if (zm - qm.z > 0.0) {
					hi = mid;
					uv = um;
				} else {
					lo = mid;
				}
			}
			vec3 col = textureLod(wl_screen_tex, uv, 0.0).rgb;
			float a = wl_screen_fade(uv) * (1.0 - smoothstep(0.75, 1.0, hi / reach_m));
			return vec4(col, a);
		}
		prev_t = t;
	}
	return vec4(0.0);
}

// Caustics on a shallow bed at world `xz`: a fine moving net of soft bright
// cells about a decimetre across, where two drifting noise fields agree.
// Returns the light gained or lost, about -0.12..+0.26.
float wl_caustics(vec2 xz) {
	float t = fx_time_water;
	float a = wl_noise(wl_rot(xz, 0.86, 0.50) * 8.5 + vec2(t * 0.45, t * 0.31));
	float b = wl_noise(wl_rot(xz, -0.34, 0.94) * 10.5 - vec2(t * 0.37, -t * 0.41) + 4.7);
	float c = max(1.0 - abs(a - b) * 2.2, 0.0);
	return c * c * 0.38 - 0.12;
}

// The whole surface for the screen-reading variants (Clear and up). The
// result is OPAQUE (no ALPHA): what lies behind the water is read from the
// screen, bent, filtered by the water and written back with the reflection,
// so the edge fades into exactly what was there.
WlResult wl_shade(WlSurface s, vec3 view_pos, vec2 screen_uv, vec2 frag_xy,
		mat4 view, mat4 inv_view, mat4 proj, mat4 inv_proj) {
	WlResult o;
	float own_dist = max(-view_pos.z, 0.05);
	vec2 slope = s.slope;
	float rain = water_sky_horizon.a;
	WlLife life = wl_life_of(s);
	float mat_p = wlf_presence(s.world_pos.xz, life.cover, s.shore_m, s.foot);
	WlMat fmat = wlf_mat(s.world_pos.xz, s.foot, life, mat_p);
	// A floating mat calms the water between its plants.
	slope *= 1.0 - 0.75 * mat_p * (life.kind == WLF_LILY ? 0.5 : 1.0);
#ifndef WL_NO_MARCH
	if (water_quality >= WATER_REFLECTIVE && rain > 0.001 && own_dist < 60.0) {
		slope += wl_rain_rings(s.world_pos.xz, rain) * (1.0 - smoothstep(30.0, 60.0, own_dist));
	}
#endif
	slope = wl_visible_slope(slope, s.view_dir);
	vec3 n = normalize(vec3(-slope.x, 1.0, -slope.y));
	o.normal = n;
	float ndv = max(dot(n, s.view_dir), 0.0);
	// Seen at a grazing angle a rippled surface shows the faces tilted toward
	// the eye, so its mean reflectance stays under the flat mirror's.
	float fres = wl_fresnel(max(ndv, 0.06 + 0.20 * s.lost));

	// --- what is behind: the bed ------------------------------------------
	// Deep inside a mapped area nothing behind is needed: no depth or screen
	// read for the bed at all (most of a lake's pixels).
	bool sealed = s.interior >= 1.0 && s.edge >= 1.0 && s.bed_hidden >= 1.0;
	float shore = s.edge;
	vec3 behind = vec3(0.0);
	vec3 under = vec3(0.0);
	float through = 0.0;
	if (!sealed) {
		float raw0 = textureLod(wl_depth_tex, screen_uv, 0.0).r;
		float z0 = wl_view_z(screen_uv, raw0, inv_proj);
		// Length of the view ray inside the water, then the depth it stands for.
		float ray_scale = length(view_pos) / own_dist;
		through = max(view_pos.z - z0, 0.0) * ray_scale;
		float depth0 = through * max(s.view_dir.y, 0.0);
		shore = max(smoothstep(0.0, shore_m, depth0), s.interior) * s.edge;
		vec2 uv_r = screen_uv;
		float raw_r = raw0;
		// The bed shifts under the ripples, less in shallow water. Not worth a
		// depth read far away, where the shift is under a pixel.
		if (own_dist < 80.0 && s.bed_hidden < 1.0) {
			vec3 tilt_v = (view * vec4(-slope.x, 0.0, -slope.y, 0.0)).xyz;
			vec2 bend = tilt_v.xy * (refraction * min(depth0 + s.virtual_depth, 1.0) / max(own_dist, 1.0));
			vec2 uv_b = clamp(screen_uv + bend * shore, vec2(0.001), vec2(0.999));
			float raw_b = textureLod(wl_depth_tex, uv_b, 0.0).r;
			float z_b = wl_view_z(uv_b, raw_b, inv_proj);
			// Kept only if the bent ray did not land on something in front.
			if (z_b <= view_pos.z) {
				uv_r = uv_b;
				raw_r = raw_b;
				through = max(view_pos.z - z_b, 0.0) * ray_scale;
			}
		}
		behind = textureLod(wl_screen_tex, uv_r, 0.0).rgb;
		// Ground under water is wet: darker and a little richer in colour
		// (water fills the pores; a wet soil's albedo is 0.5 to 0.7 of dry).
		float luma = dot(behind, vec3(0.2126, 0.7152, 0.0722));
		under = mix(vec3(luma), behind, 1.18) * 0.66;
#ifndef WL_NO_MARCH
		if (water_quality >= WATER_FULL && s.bed_hidden <= 0.0 && through < 1.6 && own_dist < 22.0
				&& water_sky_zenith.a > 0.01) {
			vec3 bed_v = wl_view_pos(uv_r, raw_r, inv_proj);
			vec3 bed_w = (inv_view * vec4(bed_v, 1.0)).xyz;
			float k = (1.0 - smoothstep(0.5, 1.6, through)) * smoothstep(0.02, 0.15, through)
				* (1.0 - smoothstep(10.0, 22.0, own_dist)) * wl_keep(s.foot, 9.0) * water_sky_zenith.a;
			if (k > 0.0) {
				under *= 1.0 + wl_caustics(bed_w.xz) * k;
			}
		}
#endif
	}
	float path = max(through, wl_path(s.virtual_depth, ndv));
	vec3 trans = exp(-(absorb_per_m * s.turbidity + wlf_algae_absorb(life)) * path) * (1.0 - s.bed_hidden);
	vec3 body_c = wlf_body(body_color, life);

	// --- what is reflected -------------------------------------------------
	vec3 r = reflect(-s.view_dir, n);
	// A ripple can throw the mirrored ray under the horizon: fold it back.
	r.y = abs(r.y) + 0.015;
	r = normalize(r);
	vec3 rv = (view * vec4(r, 0.0)).xyz;
	vec3 refl = wl_sky_model(r);
	vec4 sky = wl_sky_from_screen(rv, own_dist, proj, inv_proj);
	refl = mix(refl, sky.rgb, sky.a);
	float hit = 0.0;
#ifndef WL_NO_MARCH
	if (water_quality >= WATER_REFLECTIVE && shore > 0.0) {
		bool full = water_quality >= WATER_FULL;
		// Interleaved gradient noise (Jimenez 2014) staggers the steps.
		float jitter = fract(52.9829189 * fract(dot(frag_xy, vec2(0.06711056, 0.00583715))));
		float reach = clamp(own_dist * 1.5 + 12.0, 12.0, full ? 160.0 : 70.0);
		vec4 ssr = wl_ssr(view_pos, rv, full ? 24 : 12, reach, jitter, proj, inv_proj);
		// Far water's ripples are smaller than a pixel: what they mirror is
		// averaged, so a crisp far reflection fades toward the sky.
		ssr.a *= 1.0 - 0.75 * smoothstep(0.35, 1.0, s.lost);
		refl = mix(refl, ssr.rgb, ssr.a);
		hit = ssr.a;
	}
#endif
	refl *= reflect_gain;

	// --- together ----------------------------------------------------------
	float foam = clamp(s.foam, 0.0, 1.0) * shore;
	float t_avg = dot(trans, vec3(0.333));
	// Light the water sends back from its own body: lit by the sun through
	// ALBEDO, by the sky here.
	vec3 body = body_c * (1.0 - t_avg) * (1.0 - fres);
	vec3 sky_light = mix(water_sky_horizon.rgb, water_sky_zenith.rgb, 0.5);
	vec3 water = under * trans * (1.0 - fres) + refl * fres + body * sky_light;
	water = mix(water, foam_color * sky_light, foam);
	// The rim: dry ground, then wet ground, then water.
	vec3 rim = mix(behind, under, smoothstep(0.0, 0.4, shore));
	o.emission = mix(rim, water, smoothstep(0.25, 1.0, shore));
	float wet = smoothstep(0.25, 1.0, shore);
	o.albedo = mix(body, foam_color, foam) * wet;
	o.roughness = clamp(base_roughness + far_roughness * s.lost + foam * 0.5, 0.02, 1.0);
	// Where a bank or a tree is reflected the sun is not.
	o.specular = WL_SPECULAR * wet * (1.0 - foam * 0.7) * (1.0 - hit * 0.85);
	o.alpha = 1.0;
	// The floating mat over it all: lit by the sun through ALBEDO and by the
	// sky here (a horizontal diffuse leaf under the sky's radiance).
	float ma = clamp(fmat.alpha, 0.0, 1.0) * wet;
	if (ma > 0.0) {
		vec3 mn = normalize(vec3(-fmat.slope.x, 1.0, -fmat.slope.y));
		o.emission = mix(o.emission, fmat.albedo * sky_light * WLF_MAT_SKY, ma);
		o.albedo = mix(o.albedo, fmat.albedo, ma);
		o.roughness = mix(o.roughness, fmat.roughness, ma);
		o.specular = mix(o.specular, fmat.specular, ma);
		o.normal = normalize(mix(o.normal, mn, ma));
	}
	return o;
}

#else

// The whole surface with no screen read (Simple): blended over what is
// behind it by how much light the water lets through.
WlResult wl_shade_simple(WlSurface s) {
	WlResult o;
	WlLife life = wl_life_of(s);
	float mat_p = wlf_presence(s.world_pos.xz, life.cover, s.shore_m, s.foot);
	WlMat fmat = wlf_mat(s.world_pos.xz, s.foot, life, mat_p);
	vec2 slope = wl_visible_slope(s.slope * (1.0 - 0.75 * mat_p), s.view_dir);
	vec3 n = normalize(vec3(-slope.x, 1.0, -slope.y));
	o.normal = n;
	float ndv = max(dot(n, s.view_dir), 0.0);
	float fres = wl_fresnel(max(ndv, 0.06 + 0.20 * s.lost));
	vec3 r = reflect(-s.view_dir, n);
	r.y = abs(r.y) + 0.015;
	r = normalize(r);
	vec3 refl = wl_sky_model(r) * reflect_gain;
	float path = wl_path(max(s.virtual_depth, 0.05), ndv);
	vec3 trans = exp(-(absorb_per_m * s.turbidity + wlf_algae_absorb(life)) * path);
	float t_avg = dot(trans, vec3(0.333));
	float foam = clamp(s.foam, 0.0, 1.0);
	vec3 body_c = wlf_body(body_color, life);
	vec3 body = body_c * (1.0 - t_avg) * (1.0 - fres);
	vec3 sky_light = mix(water_sky_horizon.rgb, water_sky_zenith.rgb, 0.5);
	// What gets through, (1 - fres) * t_avg, is the background's share.
	float cover = clamp(1.0 - (1.0 - fres) * t_avg * (1.0 - foam), 0.05, 1.0);
	vec3 lit = mix(refl * fres + body * sky_light, foam_color * sky_light, foam);
	o.emission = lit / cover;
	o.albedo = mix(body_c, foam_color, foam) / cover;
	o.roughness = clamp(base_roughness + far_roughness * s.lost + foam * 0.5, 0.02, 1.0);
	o.specular = WL_SPECULAR * (1.0 - foam * 0.7);
	o.alpha = cover * s.edge;
	// The floating mat on the blended water: alpha = mat + (1 - mat) water.
	float ma = clamp(fmat.alpha, 0.0, 1.0) * s.edge;
	if (ma > 0.0) {
		float a_out = ma + (1.0 - ma) * o.alpha;
		float w_share = (1.0 - ma) * o.alpha / max(a_out, 1e-4);
		float m_share = ma / max(a_out, 1e-4);
		o.emission = o.emission * w_share + fmat.albedo * sky_light * WLF_MAT_SKY * m_share;
		o.albedo = o.albedo * w_share + fmat.albedo * m_share;
		o.roughness = mix(o.roughness, fmat.roughness, m_share);
		o.specular = mix(o.specular, fmat.specular, m_share);
		o.normal = normalize(mix(n, normalize(vec3(-fmat.slope.x, 1.0, -fmat.slope.y)), m_share));
		o.alpha = a_out;
	}
	return o;
}

#endif
