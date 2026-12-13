// Flowing water for the stream network (StreamMeshBuilder) and the water of
// stream basins. The strip sits level in its carved channel, so the look is
// driven by HOW MUCH WATER is in front of the bed at each pixel: the scene
// depth behind the surface gives the water column, which sets absorption
// (clear and bed-coloured in the shallows, dark in the pool) and a soft
// shoreline (water_look.gdshaderinc). Ripples ride a two-phase flow map along
// the per-vertex downstream direction; white water only where the station is
// supercritical (v_flow.a, Froude > 1) or in flood.
//
// The strip is STATIC (StreamMeshBuilder.static_strip): the vertex stage moves
// every vertex by what the flow texture says about its station, so a change of
// flow is a texture write and never a new mesh. Vertex data: VERTEX the
// station's centre (x, 0, z), CUSTOM0 (global station index, across x, across
// z), UV2 (lateral -1..1, arc m). StreamMeshBuilder.vertex_at is this stage's
// maths for the CPU; keep the two in step.
// Included by stream_water.gdshader (WL_SCREEN) and stream_water_simple.gdshader.

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/water/water_look.gdshaderinc"

// One atlas for every stream. flow_tex: a texel a station, (level, half width,
// speed 0..1, white 0..1). drape_tex: two texels a station, the ground at
// DRAPE_STEPS offsets across the channel and, last, the reach they span.
// Float data, fetched by integer index: no filtering, no source_color.
uniform sampler2D flow_tex : filter_nearest, repeat_disable;
uniform sampler2D drape_tex : filter_nearest, repeat_disable;
// False for a mesh that is not a strip (a basin's water): it carries its own
// positions and COLOR.
uniform bool use_strip = true;

const int ATLAS_W = 1024;
const int DRAPE_STEPS = 7;
const float DRAPE_LIFT_M = 0.10;
// A wet uncarved station carries this as its level: drape onto the ground.
const float DRAPE_MARK = -1.0e9;

// Surface speed (m/s) at speed 1.
uniform float flow_speed_ms = 1.2;
uniform float flow_speed_scale : hint_range(0.3, 2.5) = 1.0;
uniform float flow_churn : hint_range(0.4, 2.0) = 1.0;
uniform float foam_amount : hint_range(0.0, 1.0) = 0.6;
// Weather: how murky the water runs (0.84 clear .. 0.94 in flood).
uniform float water_alpha : hint_range(0.4, 1.0) = 0.88;

// Wind ripples are sampled at this multiple of world metres (smaller waves).
const float STREAM_WIND_SCALE = 3.0;
// First octave of the running ripples (cycles per metre).
const float STREAM_RIPPLE_FREQ = 2.4;

varying vec3 v_world_pos;
varying vec4 v_flow;
varying float v_lat;
varying float v_wet;

ivec2 atlas_px(int texel) {
	return ivec2(texel % ATLAS_W, texel / ATLAS_W);
}

void vertex() {
	if (use_strip) {
		int g = int(CUSTOM0.x + 0.5);
		vec2 across = CUSTOM0.yz;
		float lat = UV2.x;
		vec4 fl = texelFetch(flow_tex, atlas_px(g), 0);
		float half_w = fl.y;
		float y = fl.x;
		if (half_w > 0.0 && fl.x <= DRAPE_MARK * 0.5) {
			vec4 t0 = texelFetch(drape_tex, atlas_px(2 * g), 0);
			vec4 t1 = texelFetch(drape_tex, atlas_px(2 * g + 1), 0);
			float d[7] = float[7](t0.x, t0.y, t0.z, t0.w, t1.x, t1.y, t1.z);
			float r = t1.w;
			y = 0.0;
			if (r > 0.0) {
				float o = clamp(lat * half_w, -r, r);
				float t = (o + r) / (2.0 * r) * float(DRAPE_STEPS - 1);
				int j = min(int(t), DRAPE_STEPS - 2);
				y = mix(d[j], d[j + 1], t - float(j)) + DRAPE_LIFT_M;
			}
		}
		vec2 pos = VERTEX.xz + across * (lat * half_w);
		VERTEX = vec3(pos.x, y, pos.y);
		v_flow = vec4(across.y * 0.5 + 0.5, -across.x * 0.5 + 0.5, fl.z, fl.w);
		v_wet = half_w > 0.0 ? 1.0 : 0.0;
	} else {
		v_flow = COLOR;
		v_wet = 1.0;
	}
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_lat = UV2.x;
}

void fragment() {
	// A triangle that touches a dry station is not water: the vertex stage
	// marks dry ones 0, so only the sliver at a wet corner survives this.
	if (v_wet < 0.999) {
		discard;
	}
	soi_clip_fragment(v_world_pos);
	vec2 dir = v_flow.rg * 2.0 - 1.0;
	dir = length(dir) > 1e-4 ? normalize(dir) : vec2(1.0, 0.0);
	float spd = clamp(v_flow.b, 0.0, 1.0);
	float white = clamp(v_flow.a, 0.0, 1.0);
	float lat = clamp(abs(v_lat), 0.0, 1.0);
	// Slower along the banks than in the thread of the current.
	float speed_ms = flow_speed_ms * flow_speed_scale * spd * (1.0 - 0.5 * lat * lat);

	vec2 fx = dFdx(v_world_pos.xz);
	vec2 fy = dFdy(v_world_pos.xz);
	float foot = max(length(fx), length(fy));

	WlSurface s;
	s.world_pos = v_world_pos;
	s.view_dir = normalize(CAMERA_POSITION_WORLD - v_world_pos);
	// A stream strip is running water; a basin (no strip) is a still pond.
	wl_set_life(s, use_strip, speed_ms, (1.0 - lat) * 2.0);
	float lost_w = 0.0;
	float lost_f = 0.0;
	// How much of the surface the current shapes (0 in a still basin).
	float run = smoothstep(0.03, 0.35, spd);
#ifdef WL_SCREEN
	// A stream is narrow and sheltered: its wind ripples are a third the size
	// of a lake's (0.14 to 1.1 m), its running ripples 0.15 to 0.4 m.
	vec2 slope = wl_wind_ripples(v_world_pos.xz * STREAM_WIND_SCALE, foot * STREAM_WIND_SCALE, 3,
		water_quality >= WATER_FULL, lost_w) * (0.8 * (1.0 - 0.7 * run));
	if (run > 0.0) {
		slope += wl_flow_ripples(v_world_pos.xz, dir, speed_ms, foot, 2, STREAM_RIPPLE_FREQ, lost_f)
			* (run * (0.8 + 0.8 * spd + white));
	}
	// The bed is in the scene: its depth is the water's. A thin film at least,
	// so a stream draped over uncarved ground still reads as wet.
	s.virtual_depth = 0.10;
	s.interior = 0.0;
#else
	vec2 slope = wl_wind_ripples(v_world_pos.xz * STREAM_WIND_SCALE, foot * STREAM_WIND_SCALE, 2,
		false, lost_w) * (0.8 * (1.0 - 0.7 * run));
	if (run > 0.0) {
		slope += wl_flow_ripples(v_world_pos.xz, dir, speed_ms, foot, 1, STREAM_RIPPLE_FREQ, lost_f)
			* (run * (0.8 + 0.8 * spd + white));
	}
	// No screen read: deep in the middle, gone at the bank.
	s.virtual_depth = 0.05 + 0.7 * (1.0 - lat * lat);
	s.interior = 1.0;
#endif
	s.slope = wl_limit_slope(slope * flow_churn, 0.38);
	s.lost = mix(lost_w, max(lost_w, lost_f), run);
	// The strip's own edge fades out, so it never reads as a hard ribbon.
	s.edge = 1.0 - smoothstep(0.80, 1.0, lat);
	// White water where the flow is supercritical, and some in flood.
	float foam_k = white + smoothstep(1.1, 1.5, flow_churn) * spd * 0.5;
	s.foam = 0.0;
	if (foam_k > 0.01 && foot < 1.5) {
		float fnoise = wl_flow_noise(v_world_pos.xz, dir, max(speed_ms, 0.3), 0.9);
		s.foam = smoothstep(0.75 - 0.4 * foam_k, 0.95 - 0.3 * foam_k, fnoise) * foam_k * foam_amount
			* (1.0 - smoothstep(0.7, 1.5, foot));
	}
	s.turbidity = 1.0 + max(water_alpha - 0.84, 0.0) * 12.0;
	s.bed_hidden = 0.0;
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
