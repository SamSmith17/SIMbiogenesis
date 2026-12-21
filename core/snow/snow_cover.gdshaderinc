// F-051 Phase 4a: is this spot open to the sky? What lies under a roof, a deck or a tent has no snow.
// core/snow/snow_cover_map.gd (SnowCoverMap) keeps a 256 m map of the tops of the houses, props and camps
// round the camera, half a metre a texel, and publishes it here. `snm_open` is mirrored on the CPU by
// SnowRaster.open_share: edit both.
//
// IDENTITY. snow_cover_rect.w is 0 with no map (no snow in the window, the lowest graphics tier, the map
// switched off): snm_open then returns 1 at once and nothing is sampled.
//
// w is 1 for the map drawn from above and 2 for the plain one made of outlines and boxes. The plain one
// knows only that something stands there, not its shape, so only the GROUND may use it: any other reader
// must leave it out while w is over 1.5.
//
// Look only. Every name here starts snm_ / SNM_ (an include may not name a local or a parameter like a
// uniform of the shader that includes it). No derivatives, no TIME, no instance uniforms.

// R = world height of the top of what covers the spot, metres; -10000 = nothing does. Row 0 is the north
// edge (the smallest z), column 0 the west.
global uniform sampler2D snow_cover_tex : filter_nearest, repeat_disable;
// xy = the window's smallest x and z, z = 1 / its size, w = 0 off, 1 drawn from above, 2 the plain one.
global uniform vec4 snow_cover_rect;

// A spot this far under the top still counts as the top itself: a roof is not its own cover, and the
// ground sampled half a metre off on a slope is not either.
const float SNM_COVER_LIFT_M = 0.30;
// The map fades out over this share of the window at its edges.
const float SNM_COVER_FADE = 0.10;

// 1 = open sky over world position `snm_at`, 0 = covered; between the two along an eave.
float snm_open(vec3 snm_at) {
	if (snow_cover_rect.w < 0.5) {
		return 1.0;
	}
	vec2 snm_uv = (snm_at.xz - snow_cover_rect.xy) * snow_cover_rect.z;
	float snm_rim = min(min(snm_uv.x, 1.0 - snm_uv.x), min(snm_uv.y, 1.0 - snm_uv.y));
	if (snm_rim <= 0.0) {
		return 1.0;
	}
	ivec2 snm_last = textureSize(snow_cover_tex, 0) - ivec2(1);
	vec2 snm_t = snm_uv * vec2(snm_last + ivec2(1)) - 0.5;
	ivec2 snm_c = ivec2(floor(snm_t));
	vec2 snm_f = snm_t - vec2(snm_c);
	vec4 snm_top = vec4(
			texelFetch(snow_cover_tex, clamp(snm_c, ivec2(0), snm_last), 0).r,
			texelFetch(snow_cover_tex, clamp(snm_c + ivec2(1, 0), ivec2(0), snm_last), 0).r,
			texelFetch(snow_cover_tex, clamp(snm_c + ivec2(0, 1), ivec2(0), snm_last), 0).r,
			texelFetch(snow_cover_tex, clamp(snm_c + ivec2(1, 1), ivec2(0), snm_last), 0).r);
	vec4 snm_free = step(snm_top, vec4(snm_at.y + SNM_COVER_LIFT_M));
	float snm_share = mix(mix(snm_free.x, snm_free.y, snm_f.x), mix(snm_free.z, snm_free.w, snm_f.x), snm_f.y);
	return mix(1.0, snm_share, smoothstep(0.0, SNM_COVER_FADE, snm_rim));
}

// Phase 5: the world height of the top of what stands over `snm_xz`, for the snow skin's drifts. Only
// from the map drawn from above (w = 1): -10000 with no map, with the plain one, and outside the window.
// SnowCoverMap.top_at is its twin.
float snm_cover_top(vec2 snm_xz) {
	if (snow_cover_rect.w < 0.5 || snow_cover_rect.w > 1.5) {
		return -10000.0;
	}
	vec2 snm_tuv = (snm_xz - snow_cover_rect.xy) * snow_cover_rect.z;
	if (min(min(snm_tuv.x, 1.0 - snm_tuv.x), min(snm_tuv.y, 1.0 - snm_tuv.y)) <= 0.0) {
		return -10000.0;
	}
	ivec2 snm_size = textureSize(snow_cover_tex, 0);
	return texelFetch(snow_cover_tex, clamp(ivec2(floor(snm_tuv * vec2(snm_size))), ivec2(0), snm_size - ivec2(1)), 0).r;
}
