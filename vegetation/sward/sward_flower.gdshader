// Wildflowers in a meadow (SwardRuntime). One small mesh per flower: a stem and
// a flat head (SwardMesh.flower_mesh, modelled in metres at FLOWER_H tall).
// COLOR.r = 1 on the head, 0 on the stem; UV = the head's own disc (-1..1).
// INSTANCE_CUSTOM.r picks the kind, .g its height factor, .b when in the
// season it opens (0 early .. 1 late).
shader_type spatial;
render_mode cull_disabled;

#include "res://vegetation/veg_lighting.gdshaderinc"
#include "res://vegetation/wind_vertex.gdshaderinc"
#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"

uniform float height_m = 0.8;
uniform float nominal_h = 0.6;
// How far through the flowering the meadow is: 0 none .. 1 full.
uniform float bloom : hint_range(0.0, 1.0) = 1.0;
uniform float fade_start_m = 22.0;
uniform float fade_end_m = 30.0;
uniform vec3 stem_color : source_color = vec3(0.20, 0.36, 0.10);
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
uniform float night_darkness : hint_range(0.0, 1.0) = 0.82;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float snow_depth_m = 0.0;

varying float v_head;
varying float v_pick;
varying float v_sheen;
varying vec3 v_world_pos;

void vertex() {
	v_head = COLOR.r;
	v_pick = INSTANCE_CUSTOM.r;
	vec3 inst_pos = MODEL_MATRIX[3].xyz;
	float dist = distance(inst_pos, CAMERA_POSITION_WORLD);
	float fade = 1.0 - smoothstep(fade_start_m, fade_end_m, dist);
	// Each flower opens in its own part of the season.
	float open = smoothstep(INSTANCE_CUSTOM.b * 0.6, INSTANCE_CUSTOM.b * 0.6 + 0.25, bloom);
	float tall = (height_m / nominal_h) * INSTANCE_CUSTOM.g * 0.92;
	float top = VERTEX.y / nominal_h;
	VERTEX.y *= tall;
	// F-051: this height's snow (as before with no snow bands).
	float snow_here = snow_amount;
	float deep_here = snow_depth_m;
	snm_local(inst_pos, vec3(0.0, 1.0, 0.0), snow_here, deep_here);
	if (fade * open <= 0.01 || snow_here > 0.6) {
		VERTEX = vec3(0.0, -0.5, 0.0);
	} else if (v_head > 0.5) {
		// The head shrinks about its own middle as it fades or before it opens.
		VERTEX.xz *= mix(0.25, 1.0, fade * open);
	}
	float sheen;
	VERTEX = apply_vegetation_wind(VERTEX, inst_pos, mat3(MODEL_MATRIX), clamp(top, 0.0, 1.0), v_pick * 6.283, sheen);
	v_sheen = sheen;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	vec3 col = stem_color;
	if (v_head > 0.5) {
		float r = length(UV);
		// Daisy white, buttercup yellow, clover / vetch purple, pink, blue.
		vec3 petal = vec3(0.96, 0.95, 0.90);
		vec3 eye = vec3(0.92, 0.70, 0.10);
		float eye_r = 0.34;
		if (v_pick > 0.38 && v_pick <= 0.66) {
			petal = vec3(0.98, 0.82, 0.10);
			eye = vec3(0.90, 0.62, 0.05);
		} else if (v_pick > 0.66 && v_pick <= 0.82) {
			petal = vec3(0.55, 0.30, 0.72);
			eye = vec3(0.42, 0.20, 0.55);
			eye_r = 0.5;
		} else if (v_pick > 0.82 && v_pick <= 0.92) {
			petal = vec3(0.90, 0.48, 0.62);
			eye = vec3(0.95, 0.80, 0.30);
		} else if (v_pick > 0.92) {
			petal = vec3(0.32, 0.42, 0.85);
			eye = vec3(0.20, 0.25, 0.60);
			eye_r = 0.45;
		}
		// Petals: gaps between them round the rim.
		float ang = atan(UV.y, UV.x);
		float petals = 0.78 + 0.22 * cos(ang * 9.0 + v_pick * 30.0);
		if (r > petals) {
			discard;
		}
		col = mix(eye, petal, smoothstep(eye_r - 0.06, eye_r + 0.06, r));
	}
	col = veg_saturate(col, veg_saturation);
	col = vwl_sheen_lift(col, v_sheen * 0.5);
	col *= 1.0 - night_factor * night_darkness;
	ALBEDO = col * cloud_light_at(v_world_pos);
	BACKLIGHT = col * 0.35;
	EMISSION = col * veg_fill_amount() * (1.0 - night_factor);
	ROUGHNESS = 0.8;
	SPECULAR = 0.2;
}
