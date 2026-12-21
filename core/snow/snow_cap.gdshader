shader_type spatial;
// A snow cap (F-051 Phase 4b): the snow's DEPTH on a roof or a prop. SnowCapMesh makes the mesh (the
// up-facing faces again, with a shoulder and a skirt), SnowCaps places it; here each vertex is lifted
// straight up by the depth of snow at its height. LOOK ONLY.
//
// Per vertex, CUSTOM0: x the share of the lift it takes, y 1 on the top / 0 on a skirt, z and w the
// way out of the cap on its outline (in the cap's own frame).
//
// Its snow is the ROOF's and the GROUND's snow: the same depth (winter_look, snow_band), the roof
// shader's colour (core/terrain/building_roof.gdshader), the ground's variation (snow_map), called
// the way core/snow/snow_skin_body.gdshaderinc calls them. What stands under a roof is cut away per
// pixel (snow_cover). Where the snow is too thin to stand off the surface the cap thins out and the
// surface's own shader carries the snow.
//
// The lift's constants mirror core/snow/snow_ground.gd (the selftest reads both). Every name here
// starts snm_cap_ or SNM_CAP_, bar the uniforms the roof's own shader has under the same names.
render_mode cull_back, diffuse_lambert, specular_disabled;

global uniform float veg_sky_fill;

// The site's own snow, as the roofs get it (SnowCaps copies them).
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float snow_depth_m = 0.0;
uniform vec3 snow_color : source_color = vec3(0.90, 0.93, 0.98);

// The eye (never CAMERA_POSITION_WORLD: a lens preview and a video draw through other cameras).
uniform vec3 snm_cap_eye = vec3(0.0, 1000.0, 0.0);
// How far from the eye caps are drawn, metres.
uniform float snm_cap_reach = 80.0;
// "Snow depth drawn".
uniform float snm_cap_scale = 1.0;

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"
#include "res://core/snow/snow_map.gdshaderinc"
#include "res://core/snow/snow_cover.gdshaderinc"

const float SNM_CAP_LIFT_KNEE_M = 0.5;
const float SNM_CAP_LIFT_MORE_M = 0.4;
const float SNM_CAP_LIFT_FALL_M = 0.6;
const float SNM_CAP_LIFT_MAX_M = 0.9;
const float SNM_CAP_PREVIEW_MAX_M = 0.35;
const float SNM_CAP_MIN_T_M = 0.02;
const float SNM_CAP_THIN_FROM_M = 0.22;
const float SNM_CAP_THIN_TO_M = 0.32;
// A top face nearer its surface than this is not drawn (it would flicker against it).
const float SNM_CAP_MIN_TOP_M = 0.012;
// The caps thin out from this share of the reach to the reach itself.
const float SNM_CAP_RIM_FROM = 0.8;
// How far the lit normal leans back to straight up under a full lift, and out over the shoulder.
const float SNM_CAP_SOFTEN = 0.6;
const float SNM_CAP_LEAN = 0.9;
const float SNM_CAP_ROUND_M = 0.25;
// The cover map's texel: one texel up a pitched roof stands this far away.
const float SNM_CAP_TEXEL_M = 0.5;

varying vec3 v_snm_cap_pos;
varying vec3 v_snm_cap_n;
varying vec3 v_snm_cap_lit;
varying float v_snm_cap_t;
varying float v_snm_cap_full;
varying float v_snm_cap_top;
varying float v_snm_cap_show;

// SnowGround.lift_m.
float snm_cap_lift(float snm_cap_d) {
	float snm_cap_x = max(snm_cap_d, 0.0);
	float snm_cap_over = SNM_CAP_LIFT_KNEE_M + SNM_CAP_LIFT_MORE_M * (1.0 - exp(-max(snm_cap_x - SNM_CAP_LIFT_KNEE_M, 0.0) / SNM_CAP_LIFT_FALL_M));
	return snm_cap_x <= SNM_CAP_LIFT_KNEE_M ? snm_cap_x : snm_cap_over;
}

void vertex() {
	vec3 snm_cap_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 snm_cap_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);

	// The depth of snow at this height, read as the roof reads it. A skirt's vertices carry the
	// surface's own normal, so the two vertices of one place get one depth.
	float snm_cap_sa = wxl_snow_amount(snow_amount);
	float snm_cap_sd = wxl_snow_depth(snow_depth_m);
	snm_local(snm_cap_wp, snm_cap_wn, snm_cap_sa, snm_cap_sd);

	float snm_cap_full = snm_cap_lift(snm_cap_sd);
	// A previewed snowfall (the weather look) is a thin cap; the real pack is not capped.
	float snm_cap_look_m = wx_look.x * wx_look_receive * WXL_SNOW_LOOK_DEPTH_M;
	snm_cap_full = mix(snm_cap_full, min(snm_cap_full, SNM_CAP_PREVIEW_MAX_M), step(snm_cap_sd - 0.0001, snm_cap_look_m));
	// Thin snow is colour on the surface only; far from the eye too.
	float snm_cap_show = smoothstep(SNM_CAP_THIN_FROM_M, SNM_CAP_THIN_TO_M, snm_cap_sd);
	float snm_cap_far = distance(snm_cap_wp.xz, snm_cap_eye.xz);
	snm_cap_show *= 1.0 - smoothstep(snm_cap_reach * SNM_CAP_RIM_FROM, snm_cap_reach, snm_cap_far);
	snm_cap_full *= snm_cap_show * clamp(snm_cap_scale, 0.0, 1.0);
	// A beam or a ledge holds only as much as it is wide (SnowCapMesh.LIFT_PER_WIDTH).
	snm_cap_full = min(snm_cap_full, min(UV.x, SNM_CAP_LIFT_MAX_M));
	float snm_cap_t = snm_cap_full * clamp(CUSTOM0.x, 0.0, 1.0);

	// Straight up in the world, in the cap's own frame (SnowCaps gives a cap no scale).
	vec3 snm_cap_up_l = vec3(MODEL_MATRIX[0].y, MODEL_MATRIX[1].y, MODEL_MATRIX[2].y);
	VERTEX += snm_cap_up_l * snm_cap_t;

	// The normal to light with: leaning out over the shoulder, softened toward straight up.
	vec3 snm_cap_out = mat3(MODEL_MATRIX) * vec3(CUSTOM0.z, 0.0, CUSTOM0.w);
	float snm_cap_round = clamp(snm_cap_full / SNM_CAP_ROUND_M, 0.0, 1.0);
	vec3 snm_cap_ln = normalize(snm_cap_wn + snm_cap_out * (SNM_CAP_LEAN * snm_cap_round));
	snm_cap_ln = normalize(mix(snm_cap_ln, vec3(0.0, 1.0, 0.0), clamp(snm_cap_t / SNM_CAP_LIFT_KNEE_M, 0.0, 1.0) * SNM_CAP_SOFTEN));
	vec3 snm_cap_side = normalize(snm_cap_out * 0.85 + vec3(0.0, 0.5, 0.0));
	snm_cap_ln = mix(snm_cap_side, snm_cap_ln, step(0.5, CUSTOM0.y));

	v_snm_cap_pos = snm_cap_wp + vec3(0.0, snm_cap_t, 0.0);
	v_snm_cap_n = snm_cap_wn;
	v_snm_cap_lit = snm_cap_ln;
	v_snm_cap_t = snm_cap_t;
	v_snm_cap_full = snm_cap_full;
	v_snm_cap_top = CUSTOM0.y;
	v_snm_cap_show = snm_cap_show;
}

// Open sky, averaged over a metre and a half: a roof's edge runs across the cover map's half-metre squares in steps,
// and a raised cap cut along those steps stood in scraps.
float snm_cap_open(vec3 snm_cap_at) {
	if (snow_cover_rect.w < 0.5) {
		return 1.0;
	}
	float snm_cap_sum = snm_open(snm_cap_at) * 2.0;
	snm_cap_sum += snm_open(snm_cap_at + vec3(SNM_CAP_TEXEL_M, 0.0, 0.0)) + snm_open(snm_cap_at - vec3(SNM_CAP_TEXEL_M, 0.0, 0.0));
	snm_cap_sum += snm_open(snm_cap_at + vec3(0.0, 0.0, SNM_CAP_TEXEL_M)) + snm_open(snm_cap_at - vec3(0.0, 0.0, SNM_CAP_TEXEL_M));
	return snm_cap_sum / 6.0;
}

void fragment() {
	soi_clip_fragment(v_snm_cap_pos);
	// The surface under this pixel.
	vec3 snm_cap_base = v_snm_cap_pos - vec3(0.0, v_snm_cap_t, 0.0);
	vec3 snm_cap_gn = normalize(v_snm_cap_n);
	float snm_cap_up = clamp(snm_cap_gn.y, 0.05, 1.0);

	// Not drawn: too thin, lying on its surface, under a roof (a pitched roof is not its own cover:
	// a texel or two up the slope it stands higher by its pitch), thinning out.
	float snm_cap_rise = 2.0 * SNM_CAP_TEXEL_M * sqrt(max(1.0 - snm_cap_up * snm_cap_up, 0.0)) / snm_cap_up;
	float snm_cap_sky = snm_cap_open(snm_cap_base + vec3(0.0, snm_cap_rise, 0.0));
	float snm_cap_dither = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));
	bool snm_cap_flat = v_snm_cap_top > 0.5 && v_snm_cap_t < SNM_CAP_MIN_TOP_M;
	if (v_snm_cap_full < SNM_CAP_MIN_T_M || snm_cap_flat || snm_cap_sky < 0.5 || v_snm_cap_show * 1.5 < snm_cap_dither + 0.02) {
		discard;
	}

	// The roof's own snow colour, at this height's depth.
	float snm_cap_sa = wxl_snow_amount(snow_amount);
	float snm_cap_sd = wxl_snow_depth(snow_depth_m);
	snm_local(snm_cap_base, snm_cap_gn, snm_cap_sa, snm_cap_sd);
	float snm_cap_depth_t = clamp(snm_cap_sd / 1.5, 0.0, 1.0);
	vec3 snm_cap_col = mix(snow_color, vec3(0.97, 0.99, 1.0), snm_cap_depth_t * 0.4);
	float snm_cap_rough = mix(0.72, 0.88, snm_cap_depth_t);
	float snm_cap_face = abs(dot(normalize(NORMAL), normalize(VIEW)));
	// The ground's broad light and dark, so a cap beside the snow on the ground is the same snow.
	if (snow_map_receive > 0.5 && (snow_hold_rect.w > 0.5 || snow_hold_near_rect.w > 0.5)) {
		float snm_cap_foot = snm_footprint_m(length(VERTEX), PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y, max(snm_cap_face, 0.4));
		vec3 snm_cap_bn = snm_broad(snm_cap_base, snm_cap_foot);
		snm_cap_col = snm_snow(snm_cap_col, 0.0, 0.0, snm_cap_bn.r - 0.5, snm_cap_depth_t, 1.0);
		snm_cap_rough = snm_snow_rough(snm_cap_rough, 0.0, 0.0, 1.0);
	}

	// Hail, rime and glaze, the clouds' shadows: as on the roof and the ground.
	vec3 snm_cap_ln = normalize(v_snm_cap_lit);
	float snm_cap_sp = 0.5;
	vec3 snm_cap_em;
	float snm_cap_cv;
	wxl_surface(snm_cap_base, clamp(snm_cap_ln.y, 0.0, 1.0), 1.0 - snm_cap_face, length(VERTEX), 2.0, snm_cap_col, snm_cap_rough, snm_cap_sp, snm_cap_em, snm_cap_cv);
	ALBEDO = snm_cap_col * cloud_light_at(v_snm_cap_pos);
	ROUGHNESS = snm_cap_rough;
	SPECULAR = snm_cap_sp;
	METALLIC = 0.0;
	EMISSION = snm_cap_em;
	// The sky's own light on faces the sun does not reach, as the roofs take it.
	if (veg_sky_fill > 0.0005) {
		vec3 snm_cap_zen = water_sky_zenith.rgb;
		float snm_cap_zl = max(dot(snm_cap_zen, vec3(0.2126, 0.7152, 0.0722)), 0.02);
		vec3 snm_cap_tint = mix(vec3(1.0), clamp(snm_cap_zen / snm_cap_zl, vec3(0.0), vec3(2.0)), 0.22);
		float snm_cap_hemi = mix(0.55, 1.0, clamp(snm_cap_ln.y * 0.5 + 0.5, 0.0, 1.0));
		EMISSION += ALBEDO * snm_cap_tint * (veg_sky_fill * 1.6 * snm_cap_hemi);
	}
	NORMAL = normalize((VIEW_MATRIX * vec4(snm_cap_ln, 0.0)).xyz);
}
