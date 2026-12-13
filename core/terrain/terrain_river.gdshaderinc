// Flowing mapped water (rivers, canals, riverbank areas). WaterAreaMesh builds
// the surface as a grid that falls downstream; per-vertex COLOR carries the
// flow direction (rg, decoded to -1..1; ONE direction along the banks, smooth
// over the whole river), the speed (b, from the level slope: ~0 on a city
// river) and the distance to the bank (a, / 20 m).
//
// A slow river is a lake that drifts: wind ripples in patches. As the speed
// rises the ripples carried by the current take over (a two-phase flow map in
// WORLD space, water_look.gdshaderinc). Foam only in flood.
// Included by terrain_river.gdshader (WL_SCREEN) and terrain_river_simple.gdshader.

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/water/water_look.gdshaderinc"

// Weather (WaterBuilder.apply_flow_visuals).
uniform float water_alpha : hint_range(0.4, 1.0) = 0.88;
uniform float flow_width_scale : hint_range(0.4, 2.5) = 1.0;
uniform float flow_level_m : hint_range(0.0, 1.5) = 0.0;
uniform float flow_speed_scale : hint_range(0.3, 2.5) = 1.0;
uniform float flow_churn : hint_range(0.4, 2.0) = 1.0;
// Surface speed (m/s) at COLOR.b = 1.
uniform float flow_speed_ms = 1.6;
uniform float foam_amount : hint_range(0.0, 1.0) = 0.5;

varying vec3 v_flow;   // xz = downstream direction, y = speed 0..1
varying vec3 v_world_pos;
varying float v_bank;  // metres to the bank

void vertex() {
	vec2 dir = COLOR.rg * 2.0 - 1.0;
	v_flow = vec3(dir.x, COLOR.b, dir.y);
	v_bank = COLOR.a * 20.0;
	vec3 pos = VERTEX;
	// UV2.x = lateral position on an old buffered ribbon; the grid surface is
	// (0, 1) everywhere, so the width scale does nothing and the level lifts the
	// whole river alike.
	float lat = UV2.x;
	float half_w = max(UV2.y, 0.1);
	vec2 across = vec2(-dir.y, dir.x);
	pos.xz += across * (flow_width_scale - 1.0) * half_w * lat;
	float center_w = 1.0 - abs(lat) * 0.35;
	pos.y += flow_level_m * center_w;
	VERTEX = pos;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	vec2 dir = v_flow.xz;
	dir = length(dir) > 1e-4 ? normalize(dir) : vec2(1.0, 0.0);
	float spd = clamp(v_flow.y, 0.0, 1.0);
	// The water runs slower along the banks.
	float speed_ms = flow_speed_ms * flow_speed_scale * spd * (0.45 + 0.55 * smoothstep(0.0, 6.0, v_bank));

	vec2 fx = dFdx(v_world_pos.xz);
	vec2 fy = dFdy(v_world_pos.xz);
	float foot = max(length(fx), length(fy));

	WlSurface s;
	s.world_pos = v_world_pos;
	s.view_dir = normalize(CAMERA_POSITION_WORLD - v_world_pos);
	// Algae of the river; floating plants wash off where it runs.
	wl_set_life(s, true, speed_ms, v_bank);
	float lost_w = 0.0;
	float lost_f = 0.0;
	// How much of the surface the current shapes (0 on a still canal).
	float run = smoothstep(0.03, 0.45, spd);
#ifdef WL_SCREEN
	vec2 slope = wl_wind_ripples(v_world_pos.xz, foot, 3, water_quality >= WATER_FULL, lost_w) * (1.0 - 0.6 * run);
	if (run > 0.0) {
		slope += wl_flow_ripples(v_world_pos.xz, dir, speed_ms, foot, 2, 0.7, lost_f) * (run * (0.6 + 0.8 * spd));
	}
	// The outline fades in over the first metre from the bank (as well as by
	// the depth of the ground under it); a coarse far cell cannot show that
	// band, so it sharpens there instead of smearing over the cell.
	s.edge = smoothstep(0.0, clamp(1.2 - 0.5 * foot, 0.25, 1.2), v_bank);
	s.interior = smoothstep(1.5, 4.0, v_bank);
#else
	vec2 slope = wl_wind_ripples(v_world_pos.xz, foot, 2, false, lost_w) * (1.0 - 0.6 * run);
	if (run > 0.0) {
		slope += wl_flow_ripples(v_world_pos.xz, dir, speed_ms, foot, 1, 0.7, lost_f) * (run * (0.6 + 0.8 * spd));
	}
	s.edge = 0.6 + 0.4 * smoothstep(0.0, 2.5, v_bank);
	s.interior = 1.0;
#endif
	s.slope = wl_limit_slope(slope * flow_churn, 0.45);
	s.lost = mix(lost_w, max(lost_w, lost_f), run);
	s.virtual_depth = wl_virtual_depth(v_bank);
	// Foam belongs to a flood on fast water: none on an ordinary day.
	float flood = smoothstep(1.1, 1.5, flow_churn) * spd * spd * foam_amount;
	s.foam = 0.0;
	if (flood > 0.01 && foot < 1.5) {
		float fnoise = wl_flow_noise(v_world_pos.xz, dir, speed_ms, 0.45);
		s.foam = smoothstep(0.62, 0.85, fnoise) * flood * (1.0 - smoothstep(0.7, 1.5, foot));
	}
	s.turbidity = 1.0 + max(water_alpha - 0.84, 0.0) * 12.0;
	// The ground under a mapped area is a photo of this water, not its bed.
	s.bed_hidden = smoothstep(0.6, 3.0, v_bank);
	s.foot = foot;

#ifdef WL_SCREEN
	WlResult o = wl_shade(s, VERTEX, SCREEN_UV, FRAGCOORD.xy,
		VIEW_MATRIX, INV_VIEW_MATRIX, PROJECTION_MATRIX, INV_PROJECTION_MATRIX);
#else
	WlResult o = wl_shade_simple(s);
	ALPHA = o.alpha;
#endif
	NORMAL = normalize((VIEW_MATRIX * vec4(o.normal, 0.0)).xyz);
	ALBEDO = o.albedo;
	EMISSION = o.emission;
	ROUGHNESS = o.roughness;
	SPECULAR = o.specular;
	METALLIC = 0.0;
}
