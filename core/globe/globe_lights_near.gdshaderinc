// City lights on the ground. From space GlobeCityLights draws them as points;
// as the camera comes down (night_glow_w, GlobeCityLights.ground_share) each
// patch shows NASA's own picture instead, read smoothly and in its own
// colours, and up close single lamps stand where that picture says a town is.
//
// NASA's night picture stops at 600 m a pixel. Past the point where such a
// pixel would show as a disc, its brightness is read smoothly and only says
// HOW MANY lamps stand somewhere; where they stand comes from a grid that
// covers the whole Earth. Cells are the Mercator quadtree's own (whole
// numbers from tile_key, so nothing swims or shimmers), sized to stay
// LN_CELL_PX or a little more on screen. A lamp keeps its place as the camera
// comes down: it is one of the finer cells' own lamps, and the others fade in
// round it.
//
// ln_tex is LN_TILES x LN_TILES zoom-8 night tiles round the camera, stitched
// so the smooth reading has no seams.

const int LN_Z = 8;
const float LN_CELL_PX = 9.0;
// A night pixel this many screen pixels wide: the smooth picture starts to
// give way to lamps, and is gone.
const float LN_PX_FROM = 1.8;
const float LN_PX_FULL = 5.0;
// The finest cells, about 40 m: closer than street lamps nothing is known.
const int LN_MAX_LEVEL = 20;

uniform bool has_near_lights = false;
uniform sampler2D ln_tex : source_color, filter_linear, repeat_disable;
// The stitched window's first tile (x, y at zoom LN_Z) and its size in tiles.
uniform ivec2 ln_origin = ivec2(0);
uniform float ln_tiles = 5.0;
// The patch's own tile: zoom, x, y.
uniform ivec3 tile_key = ivec3(0);

// The patch's own night tile, or the part of a coarser one over it.
uniform bool has_night = false;
uniform sampler2D night_tex : source_color, filter_linear, repeat_disable;
uniform vec4 night_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform float night_glow_w = 0.0;

// globe_bicubic for a picture that ends at its edges (its own function: one
// function may not read textures with different wrapping).
vec3 ln_cubic(sampler2D t, vec2 uv) {
	vec2 size = vec2(textureSize(t, 0));
	vec2 x = uv * size - 0.5;
	vec2 i = floor(x);
	vec2 f = x - i;
	vec2 f2 = f * f;
	vec2 f3 = f2 * f;
	vec2 w0 = (1.0 - 3.0 * f + 3.0 * f2 - f3) / 6.0;
	vec2 w1 = (4.0 - 6.0 * f2 + 3.0 * f3) / 6.0;
	vec2 w3 = f3 / 6.0;
	vec2 g0 = w0 + w1;
	vec2 g1 = 1.0 - g0;
	vec2 h0 = (i - 0.5 + w1 / g0) / size;
	vec2 h1 = (i + 1.5 + w3 / g1) / size;
	return mix(
		mix(textureLod(t, h1, 0.0).rgb, textureLod(t, vec2(h0.x, h1.y), 0.0).rgb, g0.x),
		mix(textureLod(t, vec2(h1.x, h0.y), 0.0).rgb, textureLod(t, h0, 0.0).rgb, g0.x), g0.y);
}

// Only the lights of the night picture (linear light): its moonlit ground is
// dim and blue.
float ln_light(vec3 c) {
	float warm = 1.0 - smoothstep(0.0, 0.04, c.b - c.r * 1.04);
	return clamp((dot(c, vec3(0.299, 0.587, 0.114)) - 0.025) / 0.75, 0.0, 1.0) * warm;
}

// The night picture's own lights at a fragment, as a smooth surface.
vec3 night_glow(vec2 uv) {
	if (night_glow_w <= 0.0) {
		return vec3(0.0);
	}
	vec3 c = ln_cubic(night_tex, night_rect.xy + uv * night_rect.zw);
	return c * smoothstep(0.0, 0.12, ln_light(c));
}

uint ln_hash(ivec2 c, int l, uint salt) {
	uint h = uint(c.x) * 0x9E3779B1u ^ uint(c.y) * 0x85EBCA77u ^ uint(l) * 0xC2B2AE3Du ^ salt * 0x27D4EB2Fu;
	h ^= h >> 15u;
	h *= 0x2C1B3C6Du;
	h ^= h >> 12u;
	h *= 0x297A2D39u;
	h ^= h >> 15u;
	return h;
}

float ln_unit(uint h) {
	return float(h >> 8u) / 16777216.0;
}

// Which of a cell's four children carries its lamp on.
ivec2 ln_child(ivec2 c, int l) {
	uint h = ln_hash(c, l, 1u);
	return c * 2 + ivec2(int(h & 1u), int((h >> 1u) & 1u));
}

// The lamp of cell c at level l, 0..1 inside the cell: three children down,
// so the same lamp seen from the next level is under an eighth of a cell off.
vec2 ln_place(ivec2 c, int l) {
	ivec2 d = c;
	for (int i = 0; i < 3; i++) {
		d = ln_child(d, l + i);
	}
	return (vec2(d - c * 8) + 0.5) / 8.0;
}

// The light at a fragment. uv: inside the patch, 0..1; photo: how bright the
// day picture is here (roofs and streets are brighter than water and woods);
// w: how far the lamps have taken over from the discs, out.
vec3 near_lights(vec2 uv, float photo, out float w) {
	w = 0.0;
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	float uv_px = sqrt(max(abs(dx.x * dy.y - dx.y * dy.x), 1e-20));
	// Zoom at which a tile is exactly one screen pixel.
	float lod_px = float(tile_key.x) - log2(uv_px);
	float night_px = exp2(lod_px - float(LN_Z)) / 256.0;
	w = smoothstep(LN_PX_FROM, LN_PX_FULL, night_px);
	if (w <= 0.0) {
		return vec3(0.0);
	}
	// Where this is in the stitched window.
	vec2 t8;
	if (tile_key.x >= LN_Z) {
		int s = tile_key.x - LN_Z;
		ivec2 a = tile_key.yz >> s;
		t8 = vec2(a - ln_origin) + (vec2(tile_key.yz - (a << s)) + uv) / float(1 << s);
	} else {
		int s = LN_Z - tile_key.x;
		t8 = vec2((tile_key.yz << s) - ln_origin) + uv * float(1 << s);
	}
	vec2 wuv = t8 / ln_tiles;
	vec2 e2 = min(wuv, 1.0 - wuv);
	w *= smoothstep(0.0, 0.06, min(e2.x, e2.y));
	if (w <= 0.0) {
		return vec3(0.0);
	}
	vec3 c = ln_cubic(ln_tex, wuv);
	float b = ln_light(c);
	if (b <= 0.002) {
		return vec3(0.0);
	}
	// Streets and roofs draw the lamps to them.
	float town = b;
	b = min(b * mix(0.45, 1.2, smoothstep(0.03, 0.22, photo)), 1.0);
	float share = clamp(pow(b, 0.8) * 1.1, 0.0, 0.95);

	float lod = min(lod_px - log2(LN_CELL_PX), float(LN_MAX_LEVEL) - 0.001);
	int l1 = int(floor(lod)) + 1;   // the finer level
	float f = fract(lod);
	// A cell's size on screen, for lamps of a steady size.
	float cell_px = exp2(lod_px - float(l1));
	vec2 p;
	ivec2 cell;
	if (l1 >= tile_key.x) {
		int s = l1 - tile_key.x;
		vec2 q = uv * float(1 << s);
		ivec2 qi = ivec2(floor(q));
		cell = (tile_key.yz << s) + qi;
		p = q - vec2(qi);
	} else {
		int s = tile_key.x - l1;
		cell = tile_key.yz >> s;
		p = (vec2(tile_key.yz - (cell << s)) + uv) / float(1 << s);
	}
	vec3 sum = vec3(0.0);
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			ivec2 cc = cell + ivec2(i, j);
			uint h = ln_hash(cc, l1, 7u);
			ivec2 up = cc >> 1;
			// The parent's own lamp has been here all along; the others come
			// in as the cells grow.
			bool old = all(equal(ln_child(up, l1 - 1), cc));
			float is_new = old ? 1.0 : f;
			if (ln_unit(h) > share && !old) {
				continue;
			}
			if (old && ln_unit(ln_hash(up, l1 - 1, 7u)) > share) {
				continue;
			}
			vec2 d = (vec2(float(i), float(j)) + ln_place(cc, l1) - p) * cell_px;
			float r2 = dot(d, d);
			float big = 0.8 + 1.1 * ln_unit(ln_hash(cc, 0, 11u));
			float g = exp(-r2 / (big * big)) + 0.10 * exp(-r2 / (big * big * 9.0));
			vec3 tint = ln_unit(ln_hash(cc, 0, 5u)) > 0.72 ? vec3(0.80, 0.90, 1.0) : vec3(1.0, 0.62, 0.27);
			sum += tint * g * is_new;
		}
	}
	// The glow a town throws between its lamps.
	vec3 pool = mix(vec3(1.0, 0.62, 0.30), vec3(1.0, 0.82, 0.60), town) * town * (0.05 + 0.07 * town)
		* mix(0.45, 1.5, smoothstep(0.02, 0.25, photo));
	return (sum * (0.35 + 1.25 * b) + pool) * w;
}
