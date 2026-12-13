// Still mapped water: a level surface (WaterAreaMesh lake grid, a pond's own
// plane, or ShorelineHistory's lake plane with its reach mask). Vertex data:
// COLOR.a = distance to the bank / 20 m (a plain plane has none: white = far
// from any bank). Wind ripples in drifting patches on otherwise glassy water.
// Included by terrain_water.gdshader (WL_SCREEN) and terrain_water_simple.gdshader.

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/water/water_look.gdshaderinc"

// Weather (WaterBuilder.apply_flow_visuals): the level's lift, how lively the
// surface is, and how murky the water runs (0.84 clear .. 0.94 in flood).
uniform float flow_level_m : hint_range(0.0, 1.5) = 0.0;
uniform float flow_churn : hint_range(0.4, 2.0) = 1.0;
uniform float water_alpha : hint_range(0.4, 1.0) = 0.88;

// Optional reach mask (ShorelineHistory's lake-level plane, LakeSpill).
#include "res://core/terrain/water_spill.gdshaderinc"

varying vec3 v_world_pos;
varying float v_bank;  // metres to the bank

void vertex() {
	VERTEX.y += flow_level_m;
	v_bank = COLOR.a * 20.0;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	if (spill_dry(v_world_pos.xz)) {
		discard;
	}
	// The pixel's size on the water (m): what ripple detail it can still show.
	vec2 fx = dFdx(v_world_pos.xz);
	vec2 fy = dFdy(v_world_pos.xz);
	float foot = max(length(fx), length(fy));

	WlSurface s;
	s.world_pos = v_world_pos;
	s.view_dir = normalize(CAMERA_POSITION_WORLD - v_world_pos);
	// Algae and water plants of this pond or lake (water_life.gdshaderinc).
	wl_set_life(s, false, 0.0, v_bank);
	float lost = 0.0;
#ifdef WL_SCREEN
	s.slope = wl_wind_ripples(v_world_pos.xz, foot, 3, water_quality >= WATER_FULL, lost) * flow_churn;
	// The outline fades in over the first metre from the bank (as well as by
	// the depth of the ground under it); a coarse far cell cannot show that
	// band, so it sharpens there instead of smearing over the cell.
	s.edge = smoothstep(0.0, clamp(1.2 - 0.5 * foot, 0.25, 1.2), v_bank);
	s.interior = smoothstep(1.5, 4.0, v_bank);
#else
	s.slope = wl_wind_ripples(v_world_pos.xz, foot, 2, false, lost) * flow_churn;
	// No depth to fade the shore with: thin toward the bank instead.
	s.edge = 0.6 + 0.4 * smoothstep(0.0, 2.5, v_bank);
	s.interior = 1.0;
#endif
	s.lost = lost;
	s.virtual_depth = wl_virtual_depth(v_bank);
	s.foam = 0.0;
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
