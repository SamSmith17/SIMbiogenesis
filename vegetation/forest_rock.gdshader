shader_type spatial;

// A granite boulder on a forest floor (VegDeadwood "rock"): grey and speckled,
// lichen patches, moss on top, leaves caught against its foot. World space,
// linear colours. INSTANCE_CUSTOM = (seed, size m, moss 0..1, unused).

#include "res://vegetation/veg_lighting.gdshaderinc"

varying vec3 v_world;
varying vec3 v_wn;
varying vec3 v_custom;
varying float v_up;

float rk_hash(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float rk_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(rk_hash(i), rk_hash(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(rk_hash(i + vec3(0.0, 1.0, 0.0)), rk_hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(rk_hash(i + vec3(0.0, 0.0, 1.0)), rk_hash(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(rk_hash(i + vec3(0.0, 1.0, 1.0)), rk_hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}

void vertex() {
	v_custom = INSTANCE_CUSTOM.rgb;
	v_up = VERTEX.y;
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 p = v_world + v_custom.x * 37.0;
	float broad = rk_noise(p * 1.7);
	float mid = rk_noise(p * 6.0);
	float fine = rk_noise(p * 46.0);
	float d = length(VERTEX);
	float near = 1.0 - smoothstep(10.0, 26.0, d);
	vec3 col = mix(vec3(0.105, 0.102, 0.098), vec3(0.215, 0.208, 0.196), broad * 0.6 + mid * 0.4);
	col *= mix(1.0, mix(0.62, 1.32, smoothstep(0.25, 0.75, fine)), near);
	// Stains running down from the top.
	col *= 1.0 - 0.35 * smoothstep(0.5, 0.8, rk_noise(vec3(p.x * 5.0, p.y * 0.8, p.z * 5.0))) * (1.0 - v_wn.y);
	// Pale grey-green lichen discs.
	float li = smoothstep(0.60, 0.70, rk_noise(p * 4.3 + 9.0) * 0.75 + fine * 0.25);
	col = mix(col, vec3(0.230, 0.255, 0.190), li * 0.65);
	float moss = smoothstep(0.35, 0.85, v_wn.y + (mid - 0.5) * 0.9 + (broad - 0.5) * 0.6) * v_custom.z;
	col = mix(col, mix(vec3(0.052, 0.088, 0.020), vec3(0.100, 0.135, 0.036), fine), moss);
	// Soil and leaves round the foot.
	float foot = 1.0 - smoothstep(0.02, 0.20, v_up + (mid - 0.5) * 0.16);
	col = mix(col, vec3(0.085, 0.052, 0.028) * (0.6 + 0.8 * fine), foot * 0.8);
	vec3 wn = normalize(v_wn + (vec3(rk_noise(p * 11.0), rk_noise(p * 11.0 + 31.0), rk_noise(p * 11.0 + 57.0)) - 0.5) * 0.55 * near);
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
	ALBEDO = col;
	ROUGHNESS = mix(0.82, 1.0, moss);
	SPECULAR = 0.3;
	EMISSION = col * veg_fill_amount();
}
