// What stands inside a hero ruin (F-045 Phase 5, RuinHero): floor slabs,
// columns, rebar, beams and rubble. Vertex colours carry the material; this
// only adds grit and the sky's fill. Every face is wound outward, so plain
// back-face culling (never FRONT_FACING: the street's shell is drawn from
// its back faces). LOOK ONLY.
shader_type spatial;
render_mode cull_back, diffuse_burley;

#include "res://core/env/cloud_shadow.gdshaderinc"

global uniform float veg_sky_fill;
uniform float sky_fill_gain = 1.3;

varying vec3 v_wp;
varying vec3 v_wn;

// Hoskins' hash: no sine.
float rh_hash(vec2 cell) {
	vec3 q = fract(cell.xyx * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float rh_noise(vec2 at) {
	vec2 i = floor(at);
	vec2 f = at - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(rh_hash(i), rh_hash(i + vec2(1.0, 0.0)), f.x),
		mix(rh_hash(i + vec2(0.0, 1.0)), rh_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

void fragment() {
	vec3 base = pow(COLOR.rgb, vec3(2.2));
	// Around the model's origin, so the hash keeps its precision a kilometre out.
	vec3 lp = v_wp - MODEL_MATRIX[3].xyz;
	vec2 at = abs(v_wn.y) > 0.6 ? lp.xz : vec2(lp.x + lp.z, lp.y);
	float px = max(length(fwidth(at)), 1e-4);
	float fine = rh_noise(at * 11.0) * (1.0 - smoothstep(0.03, 0.09, px));
	float broad = rh_noise(at * 1.7 + 31.0);
	base *= 0.72 + 0.4 * broad + 0.22 * (fine - 0.5);
	// Rain marks down the sides.
	if (abs(v_wn.y) < 0.6) {
		float streak = rh_noise(vec2((lp.x + lp.z) * 5.0, lp.y * 0.6));
		base *= 0.82 + 0.18 * streak;
	}
	ALBEDO = base * cloud_light_at(v_wp);
	ROUGHNESS = 0.94;
	SPECULAR = 0.18;
	METALLIC = 0.0;
	EMISSION = base * vec3(0.55, 0.62, 0.75) * (veg_sky_fill * sky_fill_gain * (0.6 + 0.4 * max(v_wn.y, 0.0)));
}
