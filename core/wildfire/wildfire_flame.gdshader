shader_type spatial;
// The flames along a wildfire's burning edge (F-048 slice 8c): one camera-facing card a flame,
// standing on the ground, its tongues licking upward on the fire's cosmetic clock (fx_time_fire:
// still while paused). INSTANCE_CUSTOM = (height m, width m, age 0..1, seed). Additive.
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled, skip_vertex_transform;

global uniform float fx_time_fire;

uniform float night = 0.0;
uniform float gain = 1.0;

varying vec2 v_uv;
varying vec4 v_c;
varying float v_dist;

void vertex() {
	vec3 o = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 to = CAMERA_POSITION_WORLD - o;
	vec3 right = normalize(vec3(to.z, 0.0, -to.x) + vec3(1e-4, 0.0, 0.0));
	float h = INSTANCE_CUSTOM.x;
	float w = INSTANCE_CUSTOM.y;
	vec3 wp = o + right * VERTEX.x * w + vec3(0.0, (VERTEX.y + 0.5) * h, 0.0);
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	v_uv = vec2(UV.x - 0.5, 1.0 - UV.y);
	v_c = INSTANCE_CUSTOM;
	v_dist = length(to);
}

float fh(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float fn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(fh(i), fh(i + vec2(1.0, 0.0)), u.x), mix(fh(i + vec2(0.0, 1.0)), fh(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p) {
	return fn(p) * 0.55 + fn(p * 2.03 + vec2(3.1, 1.7)) * 0.3 + fn(p * 4.1 + vec2(7.3, 2.9)) * 0.15;
}

void fragment() {
	float x = v_uv.x;
	float y = v_uv.y;
	float t = fx_time_fire * 1.4 + v_c.w * 37.0;
	// A turbulent sheet: the noise scrolls up and sways the flame sideways more toward its top.
	float sway = (fbm(vec2(x * 1.7 + v_c.w * 9.0, y * 1.1 - t * 0.6)) - 0.5) * 0.55 * y;
	float xw = x + sway;
	float d = fbm(vec2(xw * 4.2 + v_c.w * 17.0, y * 2.4 - t * 1.9));
	float d2 = fbm(vec2(xw * 9.0 - v_c.w * 5.0, y * 5.0 - t * 2.8));
	// Solid low and in the middle; at the top only the tongues reach.
	float base = pow(max(1.0 - y, 0.0), 0.6) * 0.75 - abs(xw) * 1.15 + 0.05;
	float v = base + (d - 0.5) * 1.3 + (d2 - 0.5) * 0.45;
	// Faded to nothing before the card's edges: no straight line shows.
	float f = smoothstep(0.0, 0.22, v) * smoothstep(0.0, 0.05, y) * smoothstep(1.0, 0.72, y) * smoothstep(0.5, 0.3, abs(x));
	if (f < 0.01) {
		discard;
	}
	float heat = clamp(v * 1.4 * (1.1 - 0.7 * y), 0.0, 1.0);
	vec3 col = mix(vec3(0.75, 0.08, 0.01), vec3(1.0, 0.42, 0.06), smoothstep(0.05, 0.45, heat));
	col = mix(col, vec3(1.0, 0.85, 0.5), smoothstep(0.6, 0.95, heat));
	// Brighter than the day can wash out; far more so at night.
	float k = gain * (1.6 + 2.4 * night) * (1.0 - 0.6 * v_c.z);
	ALBEDO = col * k;
	ALPHA = f * mix(0.55, 1.0, heat);
}
