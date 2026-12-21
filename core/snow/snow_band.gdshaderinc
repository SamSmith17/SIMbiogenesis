// F-051 Phase 2: the SNOWLINE. How deep the snow lies at a height, on a slope that faces the
// sun, a flat one, or one that faces away. core/snow/snow_bands.gd (SnowBands) works the depths
// out from the weather; core/snow/snow_runtime.gd publishes them. Included by the ground, the
// buildings and the plants, right after core/weather/winter_look.gdshaderinc (it uses that
// file's two rules, so a previewed blizzard still covers low ground).
//
// IDENTITY. snow_band_params.w is 0 with no table yet, with no snow at any height, and when the
// bands are switched off: snm_local then returns at once and every reader keeps the site's own
// snow cover and depth, exactly as before.
//
// Look only. Every name here starts snm_ / SNM_ (an include may not name a local or a parameter
// like a uniform of the shader that includes it). No derivatives, no TIME, no instance uniforms.

// 16 heights across, 3 rows down: facing away from the sun, flat, facing the sun.
// R = depth in metres, G = how wet the snow is (0..1), B and A = the way the wind has drifted
// it (x east, z south) times a strength 0..1; the drift is the same in the three rows (Phase 5,
// SnowBands.look).
global uniform sampler2D snow_band_tex : filter_linear, repeat_disable;
// x = world height of the lowest band, y = 1 / the metres the bands span, z = which way the sun
// stands (+1 = south, -1 = north, fading out toward the tropics), w = on.
global uniform vec4 snow_band_params;

// 1 = take the snow maps; a private studio (the impostor bake, Tune look, a building preview)
// sets 0: the maps are the WORLD's.
uniform float snow_map_receive = 1.0;

const float SNM_BANDS = 16.0;
const float SNM_COVER_DEPTH_M = 0.12;
// The tilt toward (or away from) the sun at which a slope counts as fully facing it: sin 20 degrees.
const float SNM_FACING_FULL = 0.35;
// Phase 5. SnowBands.SCOUR_LEAN: a slope facing the wind is scoured more, one in its lee less.
const float SNM_SCOUR_LEAN = 0.6;
// Wet snow against dry (ESTIMATES): what is left of its colour (old wet snow reflects about three
// quarters of what fresh dry snow does), how much smoother it is, and how much sooner thin wet snow
// at the snowline breaks into patches.
const vec3 SNM_WET_TINT = vec3(0.76, 0.79, 0.83);
const float SNM_WET_SMOOTH = 0.3;
const float SNM_WET_PATCH = 0.5;

// `snm_pos` and `snm_n` in WORLD space (+z is south). `snm_sa` and `snm_sd` come in as the site's
// own cover and depth and leave as the ones of this height and slope.
void snm_local(vec3 snm_pos, vec3 snm_n, inout float snm_sa, inout float snm_sd) {
	if (snow_band_params.w * snow_map_receive <= 0.0) {
		return;
	}
	float snm_t = clamp((snm_pos.y - snow_band_params.x) * snow_band_params.y, 0.0, 1.0);
	float snm_f = clamp(snm_n.z * snow_band_params.z / SNM_FACING_FULL, -1.0, 1.0);
	vec2 snm_uv = vec2((snm_t * (SNM_BANDS - 1.0) + 0.5) / SNM_BANDS, 0.5 + snm_f / 3.0);
	float snm_d = textureLod(snow_band_tex, snm_uv, 0.0).r;
	snm_sd = wxl_snow_depth(snm_d);
	snm_sa = wxl_snow_amount(clamp(snm_d / SNM_COVER_DEPTH_M, 0.0, 1.0));
}

// Phase 5: (how wet the snow is, the drift's x, the drift's z) at this height and slope. All 0 when
// the bands are off. One read of the same small table snm_local reads.
vec3 snm_wet_drift(vec3 snm_pos, vec3 snm_n) {
	if (snow_band_params.w * snow_map_receive <= 0.0) {
		return vec3(0.0);
	}
	float snm_wt = clamp((snm_pos.y - snow_band_params.x) * snow_band_params.y, 0.0, 1.0);
	float snm_wf = clamp(snm_n.z * snow_band_params.z / SNM_FACING_FULL, -1.0, 1.0);
	vec2 snm_wuv = vec2((snm_wt * (SNM_BANDS - 1.0) + 0.5) / SNM_BANDS, 0.5 + snm_wf / 3.0);
	return textureLod(snow_band_tex, snm_wuv, 0.0).gba;
}

// What the hold map's scour is multiplied by (SnowBands.scour_lean); 1 with no drift.
float snm_lean(vec3 snm_lean_n, vec2 snm_lean_d) {
	return clamp(1.0 - SNM_SCOUR_LEAN * dot(snm_lean_n.xz, snm_lean_d), 0.0, 2.0);
}

// Wet snow: darker and greyer, smoother, patchier where it is thin. Each gives its input back at 0.
vec3 snm_wet_snow(vec3 snm_wc, float snm_ww) {
	return mix(snm_wc, snm_wc * SNM_WET_TINT, clamp(snm_ww, 0.0, 1.0));
}

float snm_wet_rough(float snm_wr, float snm_ww) {
	return snm_wr * (1.0 - SNM_WET_SMOOTH * clamp(snm_ww, 0.0, 1.0));
}

float snm_wet_thin(float snm_wn, float snm_ww) {
	return snm_wn * (1.0 - SNM_WET_PATCH * clamp(snm_ww, 0.0, 1.0) * (1.0 - snm_wn));
}
