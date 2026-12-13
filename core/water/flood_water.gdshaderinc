// Flood water (F-048 slice 9): FloodSurface. One mesh over the land a flood can reach, a vertex a
// cell of the drainage grid at the ground's height. The clock never changes the mesh: the vertex stage
// puts each vertex at its water level, read from a small texture of the segments' stages (a texel a
// channel segment: stage, speed, backwater level, 0), and a vertex the water has not reached stays on
// the ground. The fragment stage draws only where the interpolated depth is above zero, so the shore
// is a clean line through the cells (FloodStage.level_cell is this stage's maths for the CPU; keep the
// two in step).
// Vertex data: VERTEX (x, ground y, z); CUSTOM0 (segment a, segment b, blend 0..0.5, bed of the cell,
// all in world units); UV the way the stream here runs (unit x, z); UV2.x the level the water has to
// pass to get in (the lowest rim round a hollow).
// Muddy: flood water carries silt, so it absorbs hard and its body colour is brown (set by FloodSurface).
// Included by flood_water.gdshader (WL_SCREEN) and flood_water_simple.gdshader.

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/water/water_look.gdshaderinc"

// The segments' stage table: (stage m over the bed, speed m/s, backwater level world y, 0). Float data,
// fetched by integer index.
uniform sampler2D flood_tex : filter_nearest, repeat_disable;
uniform float flow_speed_scale : hint_range(0.3, 2.5) = 1.0;

const int FL_ATLAS_W = 1024;
// What a vertex with no channel reads: nothing is there.
const float FL_NONE = -1.0e8;
const float FL_MAX_SPEED = 3.0;
const float FL_THIN = 0.03;

varying vec3 v_world_pos;
varying float v_depth;
varying float v_speed;
varying vec2 v_dir;

ivec2 fl_px(int texel) {
	return ivec2(texel % FL_ATLAS_W, texel / FL_ATLAS_W);
}

void vertex() {
	int fl_a = int(CUSTOM0.x + 0.5);
	float fl_ground = VERTEX.y;
	float fl_level = FL_NONE;
	float fl_speed = 0.0;
	if (CUSTOM0.x > -0.5) {
		int fl_b = int(CUSTOM0.y + 0.5);
		float fl_w = CUSTOM0.z;
		vec4 fl_ta = texelFetch(flood_tex, fl_px(fl_a), 0);
		vec4 fl_tb = texelFetch(flood_tex, fl_px(fl_b), 0);
		fl_level = max(CUSTOM0.w + mix(fl_ta.x, fl_tb.x, fl_w), fl_ta.z);
		fl_speed = mix(fl_ta.y, fl_tb.y, fl_w);
	}
	if (fl_level <= UV2.x + FL_THIN) {
		fl_level = FL_NONE;
	}
	v_depth = max(fl_level - fl_ground, -1.0);
	v_speed = fl_speed;
	v_dir = UV;
	VERTEX.y = max(fl_level, fl_ground);
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (v_depth < 0.02) {
		discard;
	}
	// A step between two streams' levels is not a face of water.
	vec3 fl_n = cross(dFdx(v_world_pos), dFdy(v_world_pos));
	if (abs(fl_n.y) < 0.94 * length(fl_n)) {
		discard;
	}
	soi_clip_fragment(v_world_pos);
	vec2 fl_dir = v_dir;
	fl_dir = length(fl_dir) > 1e-4 ? normalize(fl_dir) : vec2(1.0, 0.0);
	float fl_spd = clamp(v_speed / FL_MAX_SPEED, 0.0, 1.0);
	float fl_speed_ms = v_speed * flow_speed_scale * 0.6;

	vec2 fl_fx = dFdx(v_world_pos.xz);
	vec2 fl_fy = dFdy(v_world_pos.xz);
	float fl_foot = max(length(fl_fx), length(fl_fy));

	WlSurface s;
	s.world_pos = v_world_pos;
	s.view_dir = normalize(CAMERA_POSITION_WORLD - v_world_pos);
	// Flood water is the land under water: nothing grows in it.
	wl_no_life(s);
	float fl_lost_w = 0.0;
	float fl_lost_f = 0.0;
	float fl_run = smoothstep(0.02, 0.3, fl_spd);
#ifdef WL_SCREEN
	vec2 fl_slope = wl_wind_ripples(v_world_pos.xz * 0.6, fl_foot * 0.6, 3, water_quality >= WATER_FULL, fl_lost_w) * (0.9 * (1.0 - 0.6 * fl_run));
	if (fl_run > 0.0) {
		fl_slope += wl_flow_ripples(v_world_pos.xz, fl_dir, max(fl_speed_ms, 0.2), fl_foot, 2, 0.9, fl_lost_f) * (fl_run * (0.7 + 0.8 * fl_spd));
	}
	s.virtual_depth = max(v_depth, 0.05);
	s.interior = 0.0;
#else
	vec2 fl_slope = wl_wind_ripples(v_world_pos.xz * 0.6, fl_foot * 0.6, 2, false, fl_lost_w) * (0.9 * (1.0 - 0.6 * fl_run));
	if (fl_run > 0.0) {
		fl_slope += wl_flow_ripples(v_world_pos.xz, fl_dir, max(fl_speed_ms, 0.2), fl_foot, 1, 0.9, fl_lost_f) * (fl_run * (0.7 + 0.8 * fl_spd));
	}
	s.virtual_depth = max(v_depth, 0.05);
	s.interior = 1.0;
#endif
	s.slope = wl_limit_slope(fl_slope, 0.3);
	s.lost = mix(fl_lost_w, max(fl_lost_w, fl_lost_f), fl_run);
	// The shoreline fades into the ground it is lapping over.
	s.edge = smoothstep(0.02, 0.18, v_depth);
	// Foam in the shallows where it runs, a little everywhere it runs fast.
	s.foam = (1.0 - smoothstep(0.0, 0.35, v_depth)) * (0.15 + 0.6 * fl_spd) * (1.0 - smoothstep(0.7, 1.5, fl_foot));
	// Silt: the water absorbs hard (the look's turbidity scales its absorption).
	s.turbidity = 5.0;
	// Past a hand's depth the bed is not seen through it.
	s.bed_hidden = smoothstep(0.1, 0.6, v_depth);
	s.foot = fl_foot;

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
