shader_type spatial;
render_mode cull_back, depth_draw_opaque;

// The algae culture inside a photobioreactor or a phototron flask, and the
// open water of a raceway or an Azolla / duckweed tray (PbrBuilder).
//   mode 0  closed: inside glass, acrylic or film. Deep green by `density`,
//           lit through (backlight), bubbles rising (or running along x in a
//           tube, `flow_x`), on the water clock (fx_time_water: still while
//           the sim is paused).
//   mode 1  open water of a raceway: the same green, ripples pushed round by
//           the paddlewheel.
//   mode 2  a tray's floating mat: the water life's own look (wlf_mat, the
//           pond's duckweed / azolla), `mat_kind` WLF_* and `mat_cover`.
// Colour follows a real culture: chlorophyll rises with density, a
// cyanobacterium (spirulina) is blue-green (`tint` 1). The player's world
// ambient may be near zero, so the culture adds its own share of the sky's
// light (water_sky_zenith, Main's push) as emission.

global uniform vec4 water_wind;
global uniform float fx_time_water;
global uniform vec4 water_sky_zenith;
#include "res://core/water/water_life.gdshaderinc"

uniform float density : hint_range(0.0, 1.0) = 0.8;
uniform float tint : hint_range(0.0, 1.0) = 0.0;
uniform int mode = 0;
uniform float flow_x = 0.0;
uniform int mat_kind = 2;
uniform float mat_cover : hint_range(0.0, 1.0) = 0.9;
uniform float lamp = 0.0; // a phototron's LEDs on (0..1): the culture glows

varying vec3 v_obj;
varying vec3 v_world;

void vertex() {
	v_obj = VERTEX;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float pc_hash(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

vec3 culture_color(float d) {
	// From pale water toward a dense culture (absorbing nearly all red and
	// blue): green algae olive-green, cyanobacteria blue-green.
	vec3 pale = vec3(0.55, 0.72, 0.42);
	vec3 deep = vec3(0.05, 0.20, 0.03);
	if (tint > 0.5) {
		pale = vec3(0.40, 0.70, 0.62);
		deep = vec3(0.02, 0.17, 0.13);
	}
	return mix(pale, deep, smoothstep(0.0, 1.0, d));
}

// Bubbles: small bright dots rising (y) or carried along the tube (x).
float bubbles(vec3 p, float t) {
	float axis_v = flow_x > 0.5 ? p.x : p.y;
	vec2 across = flow_x > 0.5 ? p.yz : p.xz;
	float speed = flow_x > 0.5 ? 0.35 : 0.22;
	float s = 0.0;
	for (int i = 0; i < 2; i++) {
		float cell = i == 0 ? 0.035 : 0.06;
		vec3 q = vec3(across / cell, (axis_v - t * speed * (1.0 + float(i) * 0.4)) / cell);
		vec3 g = floor(q);
		vec3 f = fract(q) - 0.5;
		float h = pc_hash(g + float(i) * 17.0);
		if (h > 0.82) {
			vec3 off = vec3(pc_hash(g + 3.1), pc_hash(g + 7.7), pc_hash(g + 11.3)) - 0.5;
			float r = length(f - off * 0.5);
			s = max(s, smoothstep(0.24, 0.12, r));
		}
	}
	return s;
}

void fragment() {
	float d = clamp(density, 0.0, 1.0);
	vec3 col = culture_color(d);
	float t = fx_time_water;
	vec3 sky = water_sky_zenith.rgb;
	float day = water_sky_zenith.a;
	if (mode == 0) {
		float b = bubbles(v_obj, t);
		col = mix(col, vec3(0.82, 0.92, 0.80), b * 0.55);
		ALBEDO = col;
		ROUGHNESS = 0.25;
		SPECULAR = 0.4;
		// A dense culture scatters light sideways: let the sun through.
		BACKLIGHT = col * mix(1.2, 0.5, d);
		EMISSION = col * (sky * 0.18 + vec3(0.06) * day) + col * lamp * 0.9;
	} else if (mode == 1) {
		vec2 xz = v_world.xz;
		float n = sin(xz.x * 3.1 + t * 1.3) * 0.5 + sin(xz.y * 4.3 - t * 1.7 + xz.x * 1.1) * 0.5;
		vec3 nrm = normalize(vec3(cos(xz.x * 3.1 + t * 1.3) * 0.08, 1.0, cos(xz.y * 4.3 - t * 1.7) * 0.08));
		NORMAL = normalize((VIEW_MATRIX * vec4(nrm, 0.0)).xyz);
		col = col * (0.94 + 0.06 * n);
		ALBEDO = col;
		// A thick culture's surface is scummed and stirred: dull, so the sky's
		// reflection does not hide its colour at a low angle.
		ROUGHNESS = 0.32;
		SPECULAR = 0.3;
		EMISSION = col * (sky * 0.16 + vec3(0.05) * day);
	} else {
		vec2 xz = v_world.xz;
		float foot = length(fwidth(xz));
		WlLife l = wlf_none();
		l.algae = d * 0.7;
		l.cover = mat_cover;
		l.kind = mat_kind;
		l.tint = 0;
		float pres = wlf_presence(xz, mat_cover, 0.5, foot);
		WlMat m = wlf_mat(xz, foot, l, pres);
		vec3 water = culture_color(d * 0.6) * 0.55;
		float a = clamp(m.alpha, 0.0, 1.0);
		col = mix(water, m.albedo, a);
		ALBEDO = col;
		ROUGHNESS = mix(0.08, m.roughness, a);
		SPECULAR = mix(0.5, m.specular, a);
		EMISSION = col * (sky * 0.14 + vec3(0.04) * day);
	}
}
