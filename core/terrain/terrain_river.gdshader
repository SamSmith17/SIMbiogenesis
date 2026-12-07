shader_type spatial;

// Flowing OSM water (rivers/canals/riverbank areas). WaterAreaMesh builds the
// surface as a grid that falls downstream; per-vertex COLOR carries the flow
// direction (rg, decoded to -1..1; ONE direction along the banks, smooth over
// the whole river), the speed (b, from the level slope: ~0 on a city river) and
// the distance to the bank (a, /20 m).
//
// Ripples and foam ride a two-phase FLOW MAP in world space, as stream_water does:
// two copies of the same isotropic noise advect along the direction half a cycle
// apart and crossfade, so the pattern moves with the current without stretching.
// (The streak coordinates used to be dot(world_xz, dir): at 1000 m from the origin
// a 0.01 rad change of dir moved the pattern 10 m, so streaks radiated from every
// vertex.)
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert, specular_schlick_ggx;

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/water/water_quality.gdshaderinc"

uniform vec4 deep_color : source_color = vec4(0.03, 0.12, 0.16, 1.0);
uniform vec4 shallow_color : source_color = vec4(0.14, 0.34, 0.40, 1.0);
uniform vec4 foam_color : source_color = vec4(0.86, 0.93, 0.97, 1.0);
uniform float water_alpha : hint_range(0.4, 1.0) = 0.88;
uniform float flow_width_scale : hint_range(0.4, 2.5) = 1.0;
uniform float flow_level_m : hint_range(0.0, 1.5) = 0.0;
uniform float flow_speed_scale : hint_range(0.3, 2.5) = 1.0;
uniform float flow_churn : hint_range(0.4, 2.0) = 1.0;
uniform float flow_speed = 1.1;                        // world units/sec base scroll
uniform float wave_scale = 0.55;                       // ripple frequency (1/m)
uniform float ripple_strength : hint_range(0.0, 0.6) = 0.18;
uniform float foam_amount : hint_range(0.0, 1.0) = 0.40;
uniform float base_roughness : hint_range(0.0, 0.3) = 0.06;
uniform float gloss_roughness : hint_range(0.0, 0.15) = 0.02;
uniform float base_specular : hint_range(0.0, 1.0) = 0.42;
uniform float gloss_specular : hint_range(0.0, 1.0) = 0.90;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(41.3, 289.1))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash(i);
	float b = hash(i + vec2(1.0, 0.0));
	float c = hash(i + vec2(0.0, 1.0));
	float d = hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Height field of the ripple pattern (two octaves).
float ripples(vec2 p) {
	if (water_quality == WATER_SIMPLE) {
		return vnoise(p) * 0.85;
	}
	return vnoise(p) * 0.65 + vnoise(p * 2.13 + 7.1) * 0.35;
}

vec2 ripple_grad(vec2 p) {
	float e = 0.08;
	float h = ripples(p);
	return vec2(ripples(p + vec2(e, 0.0)) - h, ripples(p + vec2(0.0, e)) - h) / e;
}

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
	float spd = clamp(v_flow.y, 0.05, 1.0);

	// --- two-phase flow-mapped ripples (WORLD xz: VERTEX in fragment() is VIEW
	// space, so ripples used to swim with the camera instead of riding the water).
	vec2 uv = v_world_pos.xz * wave_scale;
	float t = TIME * flow_speed * flow_speed_scale * (0.25 + spd) * wave_scale;
	float ph0 = fract(t * 0.25);
	float ph1 = fract(t * 0.25 + 0.5);
	float w = abs(ph0 * 2.0 - 1.0);
	vec2 g0 = ripple_grad(uv - dir * ph0 * 4.0);
	vec2 g1 = ripple_grad(uv - dir * ph1 * 4.0 + 13.7);
	// A slow city river is nearly calm: the ripples scale with the speed.
	vec2 g = mix(g0, g1, w) * ripple_strength * flow_churn * (0.25 + 0.75 * spd);
	vec3 n = normalize(vec3(-g.x, 1.0, -g.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 3.5);

	// Foam: the same isotropic noise advected along the flow, only where the
	// water is fast (speed squared, so a slow river has none).
	vec2 fc = v_world_pos.xz * 0.9;
	float f0 = vnoise(fc - dir * ph0 * 5.0);
	float f1 = vnoise(fc - dir * ph1 * 5.0 + 5.3);
	float streak = mix(f0, f1, w);
	float foam = smoothstep(0.62, 0.96, streak) * foam_amount * flow_churn * spd * spd;

	vec3 base = mix(deep_color.rgb, shallow_color.rgb, fres * 0.5);
	// Paler toward the bank (shallower), a little.
	base = mix(base, shallow_color.rgb, (1.0 - smoothstep(0.0, 8.0, v_bank)) * 0.45);
	ALBEDO = mix(base, foam_color.rgb, foam);
	ROUGHNESS = mix(base_roughness, gloss_roughness, fres) + foam * 0.3;
	SPECULAR = mix(base_specular, gloss_specular, fres);
	METALLIC = 0.0;
	ALPHA = water_alpha;
}
