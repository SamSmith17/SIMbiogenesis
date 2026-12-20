// Leaf litter on a forest floor, all year (VegForestFloor). Names: ffl_ / FFL_.
// ffl_mask: R = broadleaf litter, G = conifer needles, over ffl_rect (x0, z0, size m).
// Near the eye single curled leaves; further off their average colour.
// ffl_strength 0 (the default) returns its input untouched.

uniform sampler2D ffl_mask : filter_linear, repeat_disable;
uniform vec4 ffl_rect = vec4(0.0);
uniform float ffl_strength : hint_range(0.0, 1.0) = 0.0;

vec3 ffl_hash3(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	q += dot(q, q.yxz + 33.33);
	return fract((q.xxy + q.yzz) * q.zyx);
}

float ffl_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(ffl_hash3(i).x, ffl_hash3(i + vec2(1.0, 0.0)).x, f.x),
		mix(ffl_hash3(i + vec2(0.0, 1.0)).x, ffl_hash3(i + vec2(1.0, 1.0)).x, f.x), f.y);
}

// Dead oak, beech and maple leaves: linear colours.
vec3 ffl_leaf_color(float a, float b) {
	vec3 oak = vec3(0.150, 0.078, 0.034);
	vec3 pale = vec3(0.265, 0.172, 0.088);
	vec3 dark = vec3(0.058, 0.034, 0.019);
	vec3 c = mix(oak, pale, smoothstep(0.45, 0.95, a));
	return mix(c, dark, smoothstep(0.62, 0.95, b) * 0.8);
}

// One layer of leaves on a jittered grid of `cell` m. rgb = colour, a = cover;
// `tilt` = how the leaf's face leans.
vec4 ffl_leaves(vec2 xz, float cell, float salt, inout vec2 tilt) {
	vec2 p = xz / cell;
	vec2 base = floor(p);
	vec4 best = vec4(0.0);
	float top = -1.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = base + vec2(float(x), float(y));
			vec3 h = ffl_hash3(g + salt);
			vec3 k = ffl_hash3(g * 1.7 + salt + 19.7);
			vec2 d = p - (g + 0.15 + 0.7 * h.xy);
			float ang = h.z * 6.2832;
			vec2 q = vec2(cos(ang) * d.x + sin(ang) * d.y, -sin(ang) * d.x + cos(ang) * d.y);
			// A leaf: long along x, wavy (lobed) edge.
			float lob = 1.0 + 0.22 * cos(atan(q.y * 1.7, q.x) * 7.0) * step(0.4, k.z);
			float r = length(q * vec2(1.35, 2.2)) / (0.72 * lob);
			if (r < 1.0 && k.x > top) {
				top = k.x;
				float rib = smoothstep(0.0, 0.035, abs(q.y));
				best = vec4(ffl_leaf_color(k.y, k.x) * mix(0.72, 1.0, rib) * (0.82 + 0.3 * (1.0 - r)), 1.0);
				tilt = (h.yx - 0.5) * 0.9 + q * 0.7;
			}
		}
	}
	return best;
}

void ffl_apply(inout vec3 col, inout vec3 n, inout float rough, vec3 wpos, vec3 cam) {
	if (ffl_strength < 0.001 || ffl_rect.z <= 0.0) {
		return;
	}
	vec2 uv = (wpos.xz - ffl_rect.xy) / ffl_rect.z;
	if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
		return;
	}
	vec2 m = texture(ffl_mask, uv).rg;
	float cover = 1.0 - (1.0 - m.r) * (1.0 - m.g);
	if (cover < 0.004) {
		return;
	}
	float broad = ffl_noise(wpos.xz * 0.22);
	float mid = ffl_noise(wpos.xz * 1.3 + 11.0);
	// A ragged edge, thin spots where the soil shows.
	float amt = smoothstep(0.16, 0.52, cover + (broad - 0.5) * 0.35 + (mid - 0.5) * 0.18) * ffl_strength;
	if (amt < 0.004) {
		return;
	}
	float needles = smoothstep(0.35, 0.65, m.g / max(m.r + m.g, 0.01) + (mid - 0.5) * 0.5);
	vec3 far_leaf = mix(vec3(0.098, 0.056, 0.028), vec3(0.165, 0.102, 0.052), broad);
	vec3 far_needle = mix(vec3(0.088, 0.046, 0.021), vec3(0.135, 0.072, 0.032), mid);
	vec3 c = mix(far_leaf, far_needle, needles);
	float dist = distance(wpos, cam);
	float near = 1.0 - smoothstep(9.0, 24.0, dist);
	if (near > 0.003) {
		vec2 t1 = vec2(0.0);
		vec2 t2 = vec2(0.0);
		vec4 under = ffl_leaves(wpos.xz + 3.7, 0.085, 5.0, t1);
		vec4 over = ffl_leaves(wpos.xz, 0.115, 0.0, t2);
		vec3 soil = vec3(0.034, 0.023, 0.015);
		vec3 leaf = mix(soil, under.rgb * 0.72, under.a);
		leaf = mix(leaf, over.rgb, over.a);
		vec2 tilt = mix(t1, t2, over.a);
		// Needles: fine crossed streaks.
		vec2 w = wpos.xz + 0.04 * vec2(ffl_noise(wpos.xz * 9.0), ffl_noise(wpos.zx * 9.0));
		float s1 = ffl_noise(vec2(w.x * 22.0 + w.y * 9.0, (w.y - w.x * 0.4) * 190.0));
		float s2 = ffl_noise(vec2(w.y * 24.0 - w.x * 11.0, (w.x + w.y * 0.5) * 190.0));
		vec3 ndl = mix(vec3(0.040, 0.022, 0.012), vec3(0.215, 0.118, 0.052), max(s1, s2) * max(s1, s2));
		float few = step(0.90, ffl_hash3(floor(wpos.xz / 0.115)).z) * over.a;
		vec3 detail = mix(leaf, mix(ndl, leaf, few), needles);
		c = mix(c, detail * mix(0.85, 1.15, broad), near);
		n = normalize(n + vec3(tilt.x, 0.0, tilt.y) * 0.45 * near * amt * (1.0 - needles * 0.8));
	}
	col = mix(col, c, amt * 0.96);
	rough = mix(rough, 0.93, amt);
}
