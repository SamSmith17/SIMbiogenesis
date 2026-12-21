// The snow skin (F-051 Phase 3): the snow's DEPTH on the ground near the camera. One flat mesh of
// 160 x 160 squares in a window round the camera (SnowSkin places it); each vertex is lifted off the
// DRAWN ground by the depth of snow there. LOOK ONLY.
//
// The window's two textures and its place are shader globals (project.godot), swapped in one frame:
//   snow_ground_tex  161 x 161: r the drawn ground's world height at each vertex, g how much snow may
//                    lie there (0..1), b and a the ground normal's x and z
//   snow_clear_tex   480 x 480: r how much snow may lie (0 a house, water; 0.15 a road), g what an
//                    evergreen's crown lets through
//   snow_skin_rect   (smallest x, smallest z, 1 / span, on)
//
// Its snow is the GROUND's snow: the same depth (winter_look, snow_band), the same colour and
// roughness (snow_map), called the way core/terrain/terrain_detail_body.gdshaderinc calls them, so
// the skin's rim does not show against the ground beyond it. The skin only stands where the ground
// would be all snow: deep enough to hide the ground, held by the hold map, off roofs' shelter.
//
// The constants mirror core/snow/snow_ground.gd (the selftest reads both). Every name here starts
// ssk_ or SSK_, bar the uniforms the ground's own shader has under the same names.

global uniform vec3 terrain_sky_ambient;
global uniform float veg_sky_fill;
global uniform sampler2D snow_ground_tex : filter_nearest, repeat_disable;
global uniform sampler2D snow_clear_tex : filter_linear, repeat_disable;
global uniform vec4 snow_skin_rect;

// The ground material's own values, copied by SnowSkin.
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float snow_depth_m = 0.0;
uniform vec3 snow_color : source_color = vec3(0.90, 0.93, 0.98);
uniform float snow_slope_min : hint_range(0.0, 1.0) = 0.45;
uniform float snow_slope_max : hint_range(0.0, 1.0) = 0.80;
uniform float ground_sky_fill : hint_range(0.0, 3.0) = 1.0;

// The eye (never CAMERA_POSITION_WORLD: a lens preview and a video draw through other cameras).
uniform vec3 ssk_eye = vec3(0.0, 1000.0, 0.0);
// 1 near the ground .. 0 high up or flying fast.
uniform float ssk_fade = 1.0;
// "Snow depth drawn".
uniform float ssk_scale = 1.0;

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"
#include "res://core/snow/snow_map.gdshaderinc"
#include "res://core/snow/snow_cover.gdshaderinc"
#include "res://core/wildfire/fire_ground.gdshaderinc"

const float SSK_STEP_M = 1.5;
const float SSK_SPAN_M = 240.0;
const int SSK_VERTS = 161;
const float SSK_BLOCK_AT = 0.08;
const float SSK_LIFT_KNEE_M = 0.5;
const float SSK_LIFT_MORE_M = 0.4;
const float SSK_LIFT_FALL_M = 0.6;
const float SSK_LIFT_MAX_M = 0.9;
const float SSK_PREVIEW_MAX_M = 0.35;
const float SSK_MIN_T_M = 0.02;
const float SSK_THIN_FROM_M = 0.22;
const float SSK_THIN_TO_M = 0.32;
const float SSK_SLOPE_FROM = 0.55;
const float SSK_SLOPE_TO = 0.80;
const float SSK_HOLD_BAND = 0.12;
const float SSK_RIM_FROM_M = 84.0;
const float SSK_RIM_TO_M = 104.0;
const float SSK_EDGE_M = 8.0;
const float SSK_EYE_NEAR_M = 2.5;
const float SSK_EYE_FAR_M = 4.0;
const float SSK_EYE_UNDER_M = 0.9;
// Drifts lie deeper in hollows and thinner on scoured ridges (estimates).
const float SSK_HOLLOW_GAIN = 0.35;
const float SSK_SCOUR_LOSS = 0.5;
// How far the lit normal leans back to straight up under a full lift.
const float SSK_SOFTEN = 0.6;
// Phase 5 (SnowGround's twins; all ESTIMATES). The drift behind something that stands in the wind:
// looked for at SSK_DRIFT_STEPS distances upwind (0.5, 1, 1.5, 2, 3.5, 6 m: SnowGround.drift_step_m).
const int SSK_DRIFT_STEPS = 6;
const int SSK_DRIFT_NEAR_N = 4;
const float SSK_DRIFT_NEAR_STEP_M = 0.5;
const float SSK_DRIFT_FAR_FROM_M = 3.5;
const float SSK_DRIFT_FAR_STEP_M = 2.5;
const float SSK_DRIFT_REACH_M = 7.5;
const float SSK_DRIFT_MIN_H_M = 0.4;
const float SSK_DRIFT_SHARE = 0.5;
const float SSK_DRIFT_MAX_M = 0.6;
const float SSK_DRIFT_REACH_H = 6.0;
// The strip the wind sweeps on the windward side of it.
const float SSK_SWEEP_M = 1.0;
const float SSK_SWEEP_LOSS = 0.6;
// The bank a plough leaves along a cleared road.
const float SSK_BANK_M = 0.25;
const float SSK_BANK_SHARE = 0.6;
const float SSK_BANK_RING_M = 1.5;
const float SSK_BANK_FULL = 3.0;
const float SSK_BANK_OWN = 0.9;
const float SSK_ROAD_MAX = 0.3;
const int SSK_CLEAR_PX = 480;
// Wet snow on ploughed ground is slush.
const vec3 SSK_SLUSH_COLOR = vec3(0.36, 0.35, 0.34);
const float SSK_SLUSH_MIX = 0.7;
const float SSK_SLUSH_ROUGH = 0.3;

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec3 v_ssk_ground_n;
varying float v_ssk_t;
varying float v_ssk_wet;
varying vec2 v_ssk_drift;

// SnowGround.lift_m.
float ssk_lift(float ssk_d) {
	float ssk_x = max(ssk_d, 0.0);
	float ssk_over = SSK_LIFT_KNEE_M + SSK_LIFT_MORE_M * (1.0 - exp(-max(ssk_x - SSK_LIFT_KNEE_M, 0.0) / SSK_LIFT_FALL_M));
	return ssk_x <= SSK_LIFT_KNEE_M ? ssk_x : ssk_over;
}

// SnowGround.lee_extra_m: the extra depth `ssk_ld` metres downwind of something `ssk_lh` high.
float ssk_lee_m(float ssk_lh, float ssk_ld) {
	float ssk_reach = min(SSK_DRIFT_REACH_H * ssk_lh, SSK_DRIFT_REACH_M);
	return step(SSK_DRIFT_MIN_H_M, ssk_lh) * min(SSK_DRIFT_SHARE * ssk_lh, SSK_DRIFT_MAX_M)
			* clamp(1.0 - ssk_ld / max(ssk_reach, 0.01), 0.0, 1.0);
}

// 1 where the clear mask's texel at `ssk_pxz` is ploughed ground.
float ssk_ploughed(vec2 ssk_pxz) {
	ivec2 ssk_pc = clamp(ivec2(floor((ssk_pxz - snow_skin_rect.xy) * snow_skin_rect.z * float(SSK_CLEAR_PX))),
			ivec2(0), ivec2(SSK_CLEAR_PX - 1));
	float ssk_pr = texelFetch(snow_clear_tex, ssk_pc, 0).r;
	return step(SSK_BLOCK_AT, ssk_pr) * (1.0 - step(SSK_ROAD_MAX, ssk_pr));
}

void vertex() {
	ivec2 ssk_ij = clamp(ivec2(floor(VERTEX.xz / SSK_STEP_M + 0.5)), ivec2(0), ivec2(SSK_VERTS - 1));
	vec4 ssk_g = texelFetch(snow_ground_tex, ssk_ij, 0);
	vec3 ssk_gn = vec3(ssk_g.b, sqrt(max(1.0 - ssk_g.b * ssk_g.b - ssk_g.a * ssk_g.a, 0.0001)), ssk_g.a);
	vec3 ssk_gp = vec3(snow_skin_rect.x + VERTEX.x, ssk_g.r, snow_skin_rect.y + VERTEX.z);

	// The depth of snow here, read as the ground reads it.
	float ssk_sa = wxl_snow_amount(snow_amount);
	float ssk_sd = wxl_snow_depth(snow_depth_m);
	snm_local(ssk_gp, ssk_gn, ssk_sa, ssk_sd);
	// Phase 5: how wet it is and which way the wind has drifted it (0 with the bands off).
	vec3 ssk_wd = snm_wet_drift(ssk_gp, ssk_gn);
	float ssk_depth_t = clamp(ssk_sd / 1.5, 0.0, 1.0);
	float ssk_slope = smoothstep(snow_slope_min, snow_slope_max, clamp(ssk_gn.y, 0.0, 1.0));

	// Where the hold map calls the ground all snow, and how the drifts lie. No map, no skin: without
	// it the ground's snow is a see-through blend the skin's edge would show against.
	float ssk_held = 0.0;
	float ssk_drift = 1.0;
	if (snow_map_receive > 0.5 && (snow_hold_rect.w > 0.5 || snow_hold_near_rect.w > 0.5)) {
		vec4 ssk_m = snm_hold_at(ssk_gp.xz, SSK_STEP_M);
		// The wind scours the side that faces it more.
		ssk_m.z *= snm_lean(ssk_gn, ssk_wd.yz);
		float ssk_k = snm_hold(ssk_slope, ssk_m, ssk_depth_t);
		float ssk_kt = snm_look_hold(ssk_k, ssk_slope, ssk_m.x);
		// The ground's own rule: all snow at or over ssk_dc.z (snm_decide, with no gully or ledge bias).
		float ssk_hollow = clamp(ssk_m.y, -1.0, 1.0);
		vec3 ssk_vbn = snm_broad(ssk_gp, SSK_STEP_M);
		float ssk_vbd = (ssk_vbn.r - 0.5) * (1.0 - SNM_BIG_HOLLOW * clamp(ssk_hollow * ssk_m.w, 0.0, 1.0));
		vec3 ssk_dc = snm_decide(ssk_vbd, ssk_depth_t, 0.0);
		ssk_held = smoothstep(ssk_dc.z - SSK_HOLD_BAND, ssk_dc.z, ssk_kt) * clamp(ssk_m.w, 0.0, 1.0);
		ssk_drift = (1.0 + SSK_HOLLOW_GAIN * clamp(ssk_m.y, -1.0, 1.0) * ssk_m.w)
				* (1.0 - SSK_SCOUR_LOSS * clamp(ssk_m.z, 0.0, 1.0) * ssk_m.w);
	}

	// Phase 5: the wind's drift behind what stands here, and the strip it sweeps bare on the side that
	// faces it. Only with the cover map drawn from above (snm_cover_top has no height otherwise).
	float ssk_lee = 0.0;
	float ssk_swept = 0.0;
	float ssk_wl = length(ssk_wd.yz);
	if (ssk_wl > 0.01 && snow_cover_rect.w > 0.5 && snow_cover_rect.w < 1.5) {
		vec2 ssk_dir = ssk_wd.yz / ssk_wl;
		for (int ssk_i = 0; ssk_i < SSK_DRIFT_STEPS; ssk_i++) {
			float ssk_far = ssk_i < SSK_DRIFT_NEAR_N ? SSK_DRIFT_NEAR_STEP_M * float(ssk_i + 1)
					: SSK_DRIFT_FAR_FROM_M + SSK_DRIFT_FAR_STEP_M * float(ssk_i - SSK_DRIFT_NEAR_N);
			ssk_lee = max(ssk_lee, ssk_lee_m(snm_cover_top(ssk_gp.xz - ssk_dir * ssk_far) - ssk_gp.y, ssk_far));
		}
		ssk_swept = step(SSK_DRIFT_MIN_H_M, snm_cover_top(ssk_gp.xz + ssk_dir * SSK_SWEEP_M) - ssk_gp.y);
		ssk_lee *= min(ssk_wl, 1.0);
		ssk_swept *= min(ssk_wl, 1.0);
	}
	// Phase 5: a low bank on open snow that has ploughed ground beside it.
	vec2 ssk_uv = (ssk_gp.xz - snow_skin_rect.xy) * snow_skin_rect.z;
	float ssk_bank = 0.0;
	if (textureLod(snow_clear_tex, ssk_uv, 0.0).r > SSK_BANK_OWN) {
		for (int ssk_i = 0; ssk_i < 8; ssk_i++) {
			float ssk_a = float(ssk_i) * 0.7853982;
			ssk_bank += ssk_ploughed(ssk_gp.xz + SSK_BANK_RING_M * vec2(cos(ssk_a), sin(ssk_a)));
		}
		ssk_bank = clamp(ssk_bank / SSK_BANK_FULL, 0.0, 1.0);
	}

	float ssk_t = ssk_lift(ssk_sd * ssk_drift * (1.0 - SSK_SWEEP_LOSS * ssk_swept) + ssk_lee);
	// A previewed snowfall (the weather look) is a thin skin; the real pack is not capped.
	float ssk_look_m = wx_look.x * wx_look_receive * WXL_SNOW_LOOK_DEPTH_M;
	ssk_t = mix(ssk_t, min(ssk_t, SSK_PREVIEW_MAX_M), step(ssk_sd - 0.0001, ssk_look_m));
	ssk_t += ssk_bank * min(SSK_BANK_M, SSK_BANK_SHARE * ssk_sd);
	// Thin snow is colour on the ground only.
	ssk_t *= smoothstep(SSK_THIN_FROM_M, SSK_THIN_TO_M, ssk_sd);
	ssk_t *= ssk_held;
	ssk_t *= smoothstep(SSK_SLOPE_FROM, SSK_SLOPE_TO, ssk_gn.y);
	// Houses, water, roads (g of the ground texture) and under an evergreen's crown.
	ssk_t *= max(ssk_g.g, ssk_bank) * textureLod(snow_clear_tex, ssk_uv, 0.0).g;
	// Under a roof, a deck, a tent.
	ssk_t *= snm_open(ssk_gp);
	// The rim: round the eye, and the window's own edge.
	float ssk_eye_d = distance(ssk_gp.xz, ssk_eye.xz);
	float ssk_edge = min(min(VERTEX.x, SSK_SPAN_M - VERTEX.x), min(VERTEX.z, SSK_SPAN_M - VERTEX.z));
	ssk_t *= (1.0 - smoothstep(SSK_RIM_FROM_M, SSK_RIM_TO_M, ssk_eye_d)) * smoothstep(0.0, SSK_EDGE_M, ssk_edge);
	ssk_t *= clamp(ssk_scale, 0.0, 1.0) * clamp(ssk_fade, 0.0, 1.0) * step(0.5, snow_skin_rect.w);
	ssk_t = min(ssk_t, SSK_LIFT_MAX_M);
	// Never over the eye.
	float ssk_cap = max(ssk_eye.y - SSK_EYE_UNDER_M - ssk_gp.y, SSK_MIN_T_M);
	ssk_t = mix(min(ssk_t, ssk_cap), ssk_t, smoothstep(SSK_EYE_NEAR_M, SSK_EYE_FAR_M, ssk_eye_d));

	VERTEX = ssk_gp + vec3(0.0, ssk_t, 0.0);
	vec3 ssk_n = normalize(mix(ssk_gn, vec3(0.0, 1.0, 0.0), clamp(ssk_t / SSK_LIFT_KNEE_M, 0.0, 1.0) * SSK_SOFTEN));
	NORMAL = ssk_n;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(ssk_n, 0.0)).xyz);
	v_ssk_ground_n = ssk_gn;
	v_ssk_t = ssk_t;
	v_ssk_wet = ssk_wd.x;
	v_ssk_drift = ssk_wd.yz;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	vec3 ssk_n = normalize(v_world_normal);
	vec3 ssk_gn = normalize(v_ssk_ground_n);
	// The ground under this pixel: the snow's pattern is the ground's, so it runs on past the rim.
	vec3 ssk_gp = v_world_pos - vec3(0.0, v_ssk_t, 0.0);

	// The ground's own snow, as if it covered all of it.
	float ssk_sa = wxl_snow_amount(snow_amount);
	float ssk_sd = wxl_snow_depth(snow_depth_m);
	snm_local(ssk_gp, ssk_gn, ssk_sa, ssk_sd);
	float ssk_depth_t = clamp(ssk_sd / 1.5, 0.0, 1.0);
	float ssk_slope = smoothstep(snow_slope_min, snow_slope_max, clamp(ssk_gn.y, 0.0, 1.0));
	vec3 ssk_col = mix(snow_color, vec3(0.96, 0.98, 1.0), ssk_depth_t * ssk_slope * 0.35);
	float ssk_rough = mix(0.72, 0.88, ssk_depth_t);
	float ssk_face = abs(dot(normalize(NORMAL), normalize(VIEW)));
	float ssk_foot = snm_footprint_m(length(VERTEX), PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y, ssk_face);
	float ssk_nfoot = snm_footprint_m(length(VERTEX), PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y, max(ssk_face, 0.4));
	vec4 ssk_m = snm_hold_at(ssk_gp.xz, ssk_foot);
	ssk_m.z *= snm_lean(ssk_gn, v_ssk_drift);
	vec3 ssk_hsw = vec3(clamp(ssk_m.y, -1.0, 1.0), clamp(ssk_m.z, 0.0, 1.0), ssk_m.w);
	vec3 ssk_bn = snm_broad(ssk_gp, ssk_nfoot);
	float ssk_bd = (ssk_bn.r - 0.5) * (1.0 - SNM_BIG_HOLLOW * clamp(ssk_hsw.x * ssk_hsw.z, 0.0, 1.0));
	ssk_col = snm_snow(ssk_col, ssk_hsw.x, 1.0 - clamp(ssk_gn.y, 0.0, 1.0), ssk_bd, ssk_depth_t, ssk_hsw.z);
	ssk_rough = snm_snow_rough(ssk_rough, ssk_hsw.x, ssk_hsw.y, ssk_hsw.z);
	// Phase 5: wet snow, as on the ground.
	ssk_col = snm_wet_snow(ssk_col, v_ssk_wet);
	ssk_rough = snm_wet_rough(ssk_rough, v_ssk_wet);

	// Not drawn: too thin, in a house or water, under a roof, switched off.
	vec2 ssk_uv = (v_world_pos.xz - snow_skin_rect.xy) * snow_skin_rect.z;
	float ssk_allow = textureLod(snow_clear_tex, ssk_uv, 0.0).r;
	if (v_ssk_t < SSK_MIN_T_M || ssk_allow < SSK_BLOCK_AT || snow_skin_rect.w < 0.5 || snm_open(ssk_gp) < 0.5) {
		discard;
	}
	// Phase 5: wet snow on ploughed ground is slush.
	float ssk_slush = clamp(v_ssk_wet, 0.0, 1.0) * (1.0 - smoothstep(SSK_ROAD_MAX, 0.6, ssk_allow));
	ssk_col = mix(ssk_col, SSK_SLUSH_COLOR, ssk_slush * SSK_SLUSH_MIX);
	ssk_rough = mix(ssk_rough, SSK_SLUSH_ROUGH, ssk_slush);

	// Hail, rime and glaze, a wildfire's char, the clouds' shadows: as on the ground.
	float ssk_sp = 0.5;
	vec3 ssk_em;
	float ssk_cv;
	wxl_surface(ssk_gp, clamp(ssk_n.y, 0.0, 1.0), 1.0 - ssk_face, length(VERTEX), 1.0, ssk_col, ssk_rough, ssk_sp, ssk_em, ssk_cv);
	vec3 ssk_fire_e;
	float ssk_fire_a;
	ssk_col = fire_ground_mark(ssk_col, ssk_gp, 0.0, cloud_shadow_receive, ssk_fire_e, ssk_fire_a);
	ALBEDO = ssk_col * cloud_light_at(v_world_pos);
	ROUGHNESS = ssk_rough;
	SPECULAR = ssk_sp;
	METALLIC = 0.0;
#ifdef TERRAIN_CUSTOM_AMBIENT
	float ssk_hemi = 0.84 + 0.16 * clamp(ssk_n.y, 0.0, 1.0);
	EMISSION = ssk_col * terrain_sky_ambient * ssk_hemi;
#endif
#ifndef TERRAIN_CUSTOM_AMBIENT
	if (veg_sky_fill > 0.0005 && ground_sky_fill > 0.001) {
		vec3 ssk_sky = water_sky_zenith.rgb;
		float ssk_sky_l = max(dot(ssk_sky, vec3(0.2126, 0.7152, 0.0722)), 0.02);
		vec3 ssk_tint = mix(vec3(1.0), clamp(ssk_sky / ssk_sky_l, vec3(0.0), vec3(2.0)), 0.32);
		float ssk_hemi_f = 0.75 + 0.25 * clamp(ssk_n.y, 0.0, 1.0);
		EMISSION += ssk_col * ssk_tint * (veg_sky_fill * ground_sky_fill * 1.6 * ssk_hemi_f);
	}
#endif
	EMISSION += ssk_em;
	EMISSION += ssk_fire_e;
	NORMAL = normalize((VIEW_MATRIX * vec4(ssk_n, 0.0)).xyz);
}
