shader_type spatial;
// The flames along a wildfire's burning edge (F-048 slice 8c): camera-facing cards, each a STRIP of
// flame a burning cell wide (several tongues side by side), overlapping its neighbours so the front
// reads as one line of fire. A card's foot is sunk a little into the ground and tilted with it (the
// ground's slope rides in the instance's basis: MODEL_MATRIX[1] = (dy/dx, 1, dy/dz)), so the terrain
// cuts the bottom and no flat edge shows. The tongues lick upward on the fire's cosmetic clock
// (fx_time_fire: still while paused). INSTANCE_CUSTOM = (height m, width m, age 0..1, seed).
// Drawn opaque at its hot core (a flame shows in daylight inside the smoke), thin at the tips.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled, skip_vertex_transform;

global uniform float fx_time_fire;

uniform float night = 0.0;
uniform float gain = 1.0;

varying vec2 v_uv;
varying vec4 v_c;
varying float v_foot;

const float SINK = 0.22;   // the share of the height under the ground
const float TALL = 1.3;    // the card over the flame's own height (room for the tongues)

void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	vec2 slope = vec2(MODEL_MATRIX[1].x, MODEL_MATRIX[1].z);
	vec3 to = CAMERA_POSITION_WORLD - o;
	vec3 right = normalize(vec3(to.z, 0.0, -to.x) + vec3(1e-4, 0.0, 0.0));
	float h = INSTANCE_CUSTOM.x;
	float w = INSTANCE_CUSTOM.y;
	float sx = VERTEX.x * w;
	float sink = SINK * h + 0.3;
	float up = (VERTEX.y + 0.5) * (h * TALL + sink) - sink;
	vec3 wp = o + right * sx + vec3(0.0, up + dot(right.xz, slope) * sx, 0.0);
	VERTEX = (VIEW_MATRIX * vec4(wp, 1.0)).xyz;
	v_uv = vec2(UV.x - 0.5, (up + sink) / (h * TALL + sink));
	v_foot = sink / (h * TALL + sink);
	v_c = INSTANCE_CUSTOM;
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
	// 0 at the ground, 1 at the card's top.
	float y = clamp((v_uv.y - v_foot) / (1.0 - v_foot), -0.4, 1.0);
	float yy = max(y, 0.0);
	float t = fx_time_fire * 1.4 + v_c.w * 37.0;
	// Across the strip in flame heights: tongues about as wide as half the flame is tall.
	float xs = x * v_c.y / max(v_c.x, 0.8);
	float sway = (fbm(vec2(xs * 0.9 + v_c.w * 9.0, yy * 1.1 - t * 0.6)) - 0.5) * 0.6 * yy;
	float xw = xs + sway;
	float d = fbm(vec2(xw * 2.1 + v_c.w * 17.0, yy * 2.4 - t * 1.9));
	float d2 = fbm(vec2(xw * 4.6 - v_c.w * 5.0, yy * 5.0 - t * 2.8));
	// Solid at the foot all along the strip; higher up only the tongues reach.
	float v = pow(1.0 - yy, 0.7) * (0.9 - 0.5 * v_c.z) - 0.36 + (d - 0.5) * 1.45 + (d2 - 0.5) * 0.5;
	// The strip's ends fade (its neighbours overlap them); the top is never a straight line.
	// (Where the ground is lower than the card took it to be, the foot fades out: no flat edge.)
	float f = smoothstep(0.0, 0.2, v) * smoothstep(0.5, 0.3, abs(x)) * smoothstep(1.0, 0.8, yy) * smoothstep(-0.12, 0.02, y);
	if (f < 0.02) {
		discard;
	}
	float heat = clamp(v * 1.25 * (1.0 - 0.65 * yy) * (0.55 + 0.9 * d2), 0.0, 1.0);
	vec3 col = mix(vec3(0.7, 0.07, 0.01), vec3(1.0, 0.36, 0.04), smoothstep(0.05, 0.45, heat));
	col = mix(col, vec3(1.0, 0.72, 0.28), smoothstep(0.62, 1.0, heat));
	// Brighter than the day can wash out; far more so at night. A dying flame is dimmer and redder.
	float k = gain * (1.5 + 1.3 * night) * (1.0 - 0.5 * v_c.z);
	ALBEDO = col * k;
	ALPHA = f * mix(0.4, 0.96, smoothstep(0.0, 0.7, heat));
}
