// Equirect (plate carree) lookups from a direction in the globe frame
// (GlobeMath: +Y north pole, lon 0 on +Z, 90° E on +X). Row 0 = 90° N.

vec2 globe_eq_uv(vec3 n) {
	return vec2(atan(n.x, n.z) / (2.0 * PI) + 0.5, 0.5 - asin(clamp(n.y, -1.0, 1.0)) / PI);
}

// textureGrad with the gradient of a seam-free copy of u where that is the
// smaller one, so mip selection does not draw a line down the antimeridian.
vec4 globe_eq_sample(sampler2D t, vec3 n) {
	vec2 uv = globe_eq_uv(n);
	vec2 uvb = vec2(fract(uv.x + 0.5), uv.y);
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	vec2 dxb = dFdx(uvb);
	vec2 dyb = dFdy(uvb);
	if (dot(dxb, dxb) + dot(dyb, dyb) < dot(dx, dx) + dot(dy, dy)) {
		dx = dxb;
		dy = dyb;
	}
	return textureGrad(t, uv, dx, dy);
}

// A picture read as a smooth surface: the cubic B-spline over 4 x 4 texels in
// four bilinear taps (Sigg & Hadwiger 2005, GPU Gems 2 ch. 20). Mip 0 only:
// for a picture drawn larger than its own pixels.
vec4 globe_bicubic(sampler2D t, vec2 uv) {
	vec2 size = vec2(textureSize(t, 0));
	vec2 x = uv * size - 0.5;
	vec2 i = floor(x);
	vec2 f = x - i;
	vec2 f2 = f * f;
	vec2 f3 = f2 * f;
	vec2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
	vec2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
	vec2 w3 = f3 / 6.0;
	vec2 w2 = 1.0 - w0 - w1 - w3;
	vec2 g0 = w0 + w1;
	vec2 g1 = w2 + w3;
	vec2 h0 = (i - 0.5 + w1 / g0) / size;
	vec2 h1 = (i + 1.5 + w3 / g1) / size;
	return mix(
		mix(textureLod(t, h1, 0.0), textureLod(t, vec2(h0.x, h1.y), 0.0), g0.x),
		mix(textureLod(t, vec2(h1.x, h0.y), 0.0), textureLod(t, h0, 0.0), g0.x), g0.y);
}

// How many texels of an equirect picture one screen pixel covers at n (under
// 1 = the picture is drawn larger than itself). From the direction, so it has
// no jump at the antimeridian.
float globe_eq_texels(sampler2D t, vec3 n) {
	return length(fwidth(n)) * 0.7071 * float(textureSize(t, 0).y) / PI;
}

// globe_eq_sample, turning into the smooth reading as the picture is drawn
// larger than its own pixels. warp: an offset in texels.
vec4 globe_eq_sample_smooth(sampler2D t, vec3 n, vec2 warp) {
	vec4 plain = globe_eq_sample(t, n);
	float big = 1.0 - smoothstep(0.35, 0.75, globe_eq_texels(t, n));
	if (big <= 0.0) {
		return plain;
	}
	return mix(plain, globe_bicubic(t, globe_eq_uv(n) + warp / vec2(textureSize(t, 0))), big);
}

float globe_hash3(ivec3 c) {
	uint h = uint(c.x) * 0x9E3779B1u ^ uint(c.y) * 0x85EBCA77u ^ uint(c.z) * 0xC2B2AE3Du;
	h ^= h >> 15u;
	h *= 0x2C1B3C6Du;
	h ^= h >> 12u;
	return float(h >> 8u) / 16777216.0;
}

float globe_noise3(vec3 p) {
	vec3 fl = floor(p);
	ivec3 i = ivec3(fl);
	vec3 f = p - fl;
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(globe_hash3(i), globe_hash3(i + ivec3(1, 0, 0)), f.x),
		mix(globe_hash3(i + ivec3(0, 1, 0)), globe_hash3(i + ivec3(1, 1, 0)), f.x), f.y);
	float b = mix(mix(globe_hash3(i + ivec3(0, 0, 1)), globe_hash3(i + ivec3(1, 0, 1)), f.x),
		mix(globe_hash3(i + ivec3(0, 1, 1)), globe_hash3(i + ivec3(1, 1, 1)), f.x), f.y);
	return mix(a, b, f.z);
}

// Three octaves, 0..1 about 0.5; each stops where a screen pixel is as wide
// as its lumps.
float globe_fbm3(vec3 p) {
	float px = length(fwidth(p));
	float s = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		s += a * mix(globe_noise3(p), 0.5, smoothstep(0.35, 0.9, px));
		p = p * 2.13 + 17.3;
		px *= 2.13;
		a *= 0.5;
	}
	return s / 0.875;
}
