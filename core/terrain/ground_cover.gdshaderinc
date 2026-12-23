// What covers the ground near the camera, drawn BY THE TERRAIN: the lawn's
// and the meadow's ground colour, and painted ground covers (gravel, asphalt,
// concrete, pavers, sand, bare dirt, woodchips, pebbles). All of it fades to
// the aerial photo with distance, so from a drone the photo is what you see.
//
// One world-space window round the camera (SwardRuntime keeps it):
//   ground_cover_tex       RGBA: lawn, meadow, hay, cover (0.5 m texels)
//   ground_cover_kind_tex  R: the cover's kind (GroundCoverLayer.KINDS index)
// With no window (rect.w = 0) every function returns its input untouched.
// GroundCover (core/terrain/ground_cover_layer.gd) mirrors the kind ids.

#include "res://vegetation/sward/sward_ground.gdshaderinc"

global uniform sampler2D ground_cover_tex : filter_linear, repeat_disable;
global uniform sampler2D ground_cover_kind_tex : filter_nearest, repeat_disable;
// x0, z0, size m, on (0 / 1).
global uniform vec4 ground_cover_rect;
// Covers: full to x, photo from y. Grass: full to z, photo from w.
global uniform vec4 ground_cover_fade;
// Lawn cure, meadow cure, hay cure, lawn stripes.
global uniform vec4 sward_ground_a;
// Meadow heading, hay heading, flowers, (free).
global uniform vec4 sward_ground_b;
// Lawn colour variation, meadow colour variation, lawn blades from, to (m).
global uniform vec4 sward_ground_c;
// Tall blades from, to (m); camera height over the ground: all of it full
// under z, the photo from w (m).
global uniform vec4 sward_ground_d;

// A private studio that draws terrain sets 0: its x / z mean nothing here.
uniform float ground_cover_receive = 1.0;

const int GCV_GRAVEL = 1;
const int GCV_ASPHALT = 2;
const int GCV_CONCRETE = 3;
const int GCV_PAVERS = 4;
const int GCV_SAND = 5;
const int GCV_DIRT = 6;
const int GCV_WOODCHIPS = 7;
const int GCV_PEBBLES = 8;

vec2 gcv_hash2(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}

// (distance to the nearest centre, to the second, the nearest's own 0..1
// number); `to_c` = the vector to the nearest centre.
vec3 gcv_voronoi(vec2 p, out vec2 to_c) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float f1 = 8.0;
	float f2 = 8.0;
	float id = 0.0;
	to_c = vec2(0.0);
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = gcv_hash2(i + g);
			vec2 r = g + 0.15 + 0.7 * o - f;
			float dd = dot(r, r);
			if (dd < f1) {
				f2 = f1;
				f1 = dd;
				id = fract(o.x * 7.31 + o.y * 3.17);
				to_c = r;
			} else if (dd < f2) {
				f2 = dd;
			}
		}
	}
	return vec3(sqrt(f1), sqrt(f2), id);
}

// One cover's look at a spot. `slope` tilts the normal (x, z); `loose` 1 = a
// ragged edge (stones, chips), 0 = a clean one (paving).
void gcv_material(int kind, vec2 wp, float dist, out vec3 col, out vec2 slope, out float rough, out float loose) {
	slope = vec2(0.0);
	rough = 0.95;
	loose = 1.0;
	float broad = swg_noise(wp * 0.31 + 3.0);
	float mid_keep = 1.0 - smoothstep(18.0, 60.0, dist);
	float mid = 0.5 + (swg_noise(wp * 3.7 + 11.0) - 0.5) * mid_keep;
	if (kind == GCV_GRAVEL) {
		vec3 base = vec3(0.30, 0.28, 0.25) * (0.86 + 0.28 * broad);
		col = base * (0.80 + 0.24 * (mid - 0.5));
		float k = 1.0 - smoothstep(2.5, 8.0, dist);
		if (k > 0.001) {
			vec2 tc;
			vec3 v = gcv_voronoi(wp * 46.0, tc);
			float gap = smoothstep(0.0, 0.2, v.y - v.x);
			vec3 tone = mix(vec3(1.04, 0.98, 0.90), vec3(0.92, 0.97, 1.05), fract(v.z * 7.3));
			vec3 stone = base * tone * mix(0.55, 1.45, v.z) * mix(0.3, 1.0, gap);
			col = mix(col, stone, k);
			slope = tc * (2.6 * gap * k);
		}
	} else if (kind == GCV_PEBBLES) {
		vec3 base = vec3(0.34, 0.32, 0.29) * (0.9 + 0.2 * broad);
		col = base * 0.8;
		float k = 1.0 - smoothstep(6.0, 18.0, dist);
		rough = 0.7;
		if (k > 0.001) {
			vec2 tc;
			vec3 v = gcv_voronoi(wp * 17.0, tc);
			float gap = smoothstep(0.0, 0.26, v.y - v.x);
			float which = fract(v.z * 5.7);
			vec3 tone = which < 0.3 ? vec3(1.5, 1.45, 1.36) : (which < 0.6 ? vec3(0.95, 0.9, 0.82) : (which < 0.85 ? vec3(0.62, 0.64, 0.68) : vec3(1.1, 0.86, 0.66)));
			vec3 stone = base * tone * mix(0.22, 1.0, gap);
			col = mix(col, stone, k);
			slope = tc * (3.2 * gap * k);
		}
	} else if (kind == GCV_ASPHALT) {
		loose = 0.0;
		rough = 0.9;
		vec3 base = vec3(0.045, 0.045, 0.047) * (0.85 + 0.3 * broad);
		col = base * (1.0 + 0.3 * (mid - 0.5));
		float k = 1.0 - smoothstep(1.5, 6.0, dist);
		if (k > 0.001) {
			float agg = swg_hash(floor(wp * 240.0));
			col *= 1.0 + k * (agg * agg * agg * 1.6 - 0.3);
		}
		float kc = 1.0 - smoothstep(10.0, 30.0, dist);
		if (kc > 0.001) {
			vec2 tc;
			// A few hairline cracks.
			vec3 v = gcv_voronoi(wp * 0.3 + swg_noise(wp * 1.3) * 0.5, tc);
			col *= 1.0 - kc * 0.22 * (1.0 - smoothstep(0.002, 0.009, v.y - v.x));
		}
	} else if (kind == GCV_CONCRETE) {
		loose = 0.0;
		rough = 0.85;
		vec3 base = vec3(0.40, 0.39, 0.37) * (0.9 + 0.2 * broad);
		col = base * (1.0 + 0.16 * (mid - 0.5));
		float k = 1.0 - smoothstep(2.0, 8.0, dist);
		if (k > 0.001) {
			// A broom finish and the sand in the mix.
			float broom = swg_noise(wp * vec2(7.0, 260.0));
			float grit = swg_hash(floor(wp * 300.0));
			col *= 1.0 + k * ((broom - 0.5) * 0.12 + (grit - 0.5) * 0.10);
		}
		float kc = 1.0 - smoothstep(10.0, 30.0, dist);
		if (kc > 0.001) {
			// Tooled joints every 1.8 m.
			vec2 jf = abs(fract(wp / 1.8) - 0.5) * 1.8;
			float jpx = max(dist * 0.0012, 0.002);
			float joint = 1.0 - smoothstep(0.006, 0.008 + jpx, min(jf.x, jf.y));
			col *= 1.0 - kc * 0.32 * joint;
		}
	} else if (kind == GCV_PAVERS) {
		loose = 0.0;
		rough = 0.9;
		vec3 mean_c = vec3(0.30, 0.15, 0.10) * (0.9 + 0.2 * broad);
		col = mean_c;
		float k = 1.0 - smoothstep(18.0, 50.0, dist);
		if (k > 0.001) {
			vec2 q = wp / vec2(0.205, 0.105);
			q.x += 0.5 * mod(floor(q.y), 2.0);
			vec2 cell = floor(q);
			vec2 f = fract(q);
			float jx = min(f.x, 1.0 - f.x) * 0.205;
			float jy = min(f.y, 1.0 - f.y) * 0.105;
			float px = max(dist * 0.0012, 0.0015);
			float joint = smoothstep(0.003, 0.004 + px, min(jx, jy));
			float id = swg_hash(cell);
			vec3 brick = mix(vec3(0.34, 0.12, 0.08), vec3(0.40, 0.23, 0.14), id) * (0.8 + 0.4 * swg_hash(cell + 7.0));
			brick *= 0.93 + 0.14 * swg_noise(wp * 60.0);
			col = mix(col, mix(vec3(0.15, 0.13, 0.10), brick, joint), k);
			slope = vec2(0.0);
		}
	} else if (kind == GCV_SAND) {
		rough = 1.0;
		vec3 base = vec3(0.56, 0.46, 0.31) * (0.9 + 0.2 * broad);
		col = base * (1.0 + 0.12 * (mid - 0.5));
		float k = 1.0 - smoothstep(2.0, 9.0, dist);
		if (k > 0.001) {
			float grain = swg_hash(floor(wp * 420.0));
			// Wind ripples: a bent sine, faint.
			float bend = swg_noise(wp * 1.1) * 5.0;
			float ripple = sin(wp.x * 46.0 + wp.y * 9.0 + bend * 3.0);
			col *= 1.0 + k * ((grain - 0.5) * 0.16 + ripple * 0.035);
			slope = vec2(cos(wp.x * 46.0 + wp.y * 9.0 + bend * 3.0), 0.0) * (0.10 * k);
		}
	} else if (kind == GCV_DIRT) {
		rough = 1.0;
		vec3 base = vec3(0.155, 0.105, 0.065) * (0.8 + 0.4 * broad);
		col = base * (1.0 + 0.3 * (mid - 0.5));
		float k = 1.0 - smoothstep(3.0, 12.0, dist);
		if (k > 0.001) {
			float clod = swg_noise(wp * 23.0) * 0.6 + swg_noise(wp * 71.0) * 0.4;
			col *= 1.0 + k * (clod - 0.5) * 0.5;
			vec2 tc;
			vec3 v = gcv_voronoi(wp * 19.0, tc);
			// A stone now and then.
			float stone = step(0.86, v.z) * (1.0 - smoothstep(0.16, 0.26, v.x));
			col = mix(col, vec3(0.30, 0.28, 0.25) * (0.7 + 0.5 * fract(v.z * 9.0)), stone * k);
			slope = vec2(swg_noise(wp * 23.0 + vec2(0.04, 0.0)) - swg_noise(wp * 23.0 - vec2(0.04, 0.0)),
					swg_noise(wp * 23.0 + vec2(0.0, 0.04)) - swg_noise(wp * 23.0 - vec2(0.0, 0.04))) * (2.5 * k) + tc * (2.0 * stone * k);
		}
	} else {
		// Woodchips: two layers of long chips lying every which way.
		vec3 mean_c = vec3(0.25, 0.155, 0.08) * (0.85 + 0.3 * broad);
		col = mean_c * (1.0 + 0.2 * (mid - 0.5));
		float k = 1.0 - smoothstep(3.5, 12.0, dist);
		if (k > 0.001) {
			vec3 chip_c = vec3(0.0);
			float chip_gap = 0.0;
			vec2 chip_n = vec2(0.0);
			for (int layer = 0; layer < 2; layer++) {
				float ang = 0.6 + float(layer) * 1.15;
				vec2 r = vec2(cos(ang) * wp.x - sin(ang) * wp.y, sin(ang) * wp.x + cos(ang) * wp.y);
				vec2 tc;
				vec3 v = gcv_voronoi(r * vec2(64.0, 21.0) + float(layer) * 17.0, tc);
				float gap = smoothstep(0.0, 0.16, v.y - v.x);
				if (layer == 0 || v.z > 0.45) {
					float which = fract(v.z * 6.1);
					vec3 c = which < 0.45 ? vec3(0.21, 0.12, 0.055) : (which < 0.8 ? vec3(0.36, 0.23, 0.11) : vec3(0.50, 0.37, 0.21));
					// The grain runs along the chip.
					c *= 0.85 + 0.3 * swg_noise(r * vec2(30.0, 400.0));
					chip_c = c * mix(0.3, 1.0, gap) * (layer == 0 ? 0.8 : 1.0);
					chip_gap = gap;
					chip_n = tc;
				}
			}
			col = mix(col, chip_c * (0.85 + 0.3 * broad), k);
			slope = chip_n * (1.6 * chip_gap * k);
		}
	}
}

// The kind that holds most of the bilinear weight at `uv` (0 = none), so the
// line between two covers is as smooth as a cover's outer edge.
int gcv_kind_at(vec2 uv) {
	vec2 size = vec2(textureSize(ground_cover_kind_tex, 0));
	vec2 tp = uv * size - 0.5;
	ivec2 i0 = ivec2(floor(tp));
	vec2 f = fract(tp);
	ivec2 hi = ivec2(size) - 1;
	int k[4];
	float w[4];
	k[0] = int(texelFetch(ground_cover_kind_tex, clamp(i0, ivec2(0), hi), 0).r * 255.0 + 0.5);
	k[1] = int(texelFetch(ground_cover_kind_tex, clamp(i0 + ivec2(1, 0), ivec2(0), hi), 0).r * 255.0 + 0.5);
	k[2] = int(texelFetch(ground_cover_kind_tex, clamp(i0 + ivec2(0, 1), ivec2(0), hi), 0).r * 255.0 + 0.5);
	k[3] = int(texelFetch(ground_cover_kind_tex, clamp(i0 + ivec2(1, 1), ivec2(0), hi), 0).r * 255.0 + 0.5);
	w[0] = (1.0 - f.x) * (1.0 - f.y);
	w[1] = f.x * (1.0 - f.y);
	w[2] = (1.0 - f.x) * f.y;
	w[3] = f.x * f.y;
	int best = 0;
	float best_w = 0.0;
	for (int a = 0; a < 4; a++) {
		if (k[a] == 0) {
			continue;
		}
		float sum = 0.0;
		for (int b = 0; b < 4; b++) {
			if (k[b] == k[a]) {
				sum += w[b];
			}
		}
		if (sum > best_w) {
			best_w = sum;
			best = k[a];
		}
	}
	return best;
}

// The mask through a cubic B-spline, as four bilinear taps.
vec4 gcv_smooth_cov(vec2 uv) {
	vec2 ts = vec2(textureSize(ground_cover_tex, 0));
	vec2 st = uv * ts - 0.5;
	vec2 i = floor(st);
	vec2 f = st - i;
	vec2 w0 = (1.0 - f) * (1.0 - f) * (1.0 - f) / 6.0;
	vec2 w1 = (4.0 - 6.0 * f * f + 3.0 * f * f * f) / 6.0;
	vec2 w2 = (1.0 + 3.0 * f + 3.0 * f * f - 3.0 * f * f * f) / 6.0;
	vec2 w3 = f * f * f / 6.0;
	vec2 g0 = w0 + w1;
	vec2 g1 = w2 + w3;
	vec2 h0 = (i - 0.5 + w1 / g0) / ts;
	vec2 h1 = (i + 1.5 + w3 / g1) / ts;
	return (textureLod(ground_cover_tex, vec2(h0.x, h0.y), 0.0) * g0.x + textureLod(ground_cover_tex, vec2(h1.x, h0.y), 0.0) * g1.x) * g0.y
		+ (textureLod(ground_cover_tex, vec2(h0.x, h1.y), 0.0) * g0.x + textureLod(ground_cover_tex, vec2(h1.x, h1.y), 0.0) * g1.x) * g1.y;
}

// Lays the grass's ground colour and any painted cover over `col` (the
// photo), by distance. `geo_n` = the ground's own normal (world).
// `stripe_px` = fwidth(swg_stripe_band(world xz)), taken by the caller outside
// any branch.
void gcv_apply(inout vec3 col, inout vec3 world_n, inout float rough, vec3 wpos, vec3 cam_pos, vec3 geo_n, float stripe_px) {
	if (ground_cover_rect.w < 0.5 || ground_cover_receive < 0.5) {
		return;
	}
	float dist = distance(wpos, cam_pos);
	if (dist > max(ground_cover_fade.y, ground_cover_fade.w)) {
		return;
	}
	// From a drone the photo is the better picture: fade by height too.
	float alt_keep = 1.0 - smoothstep(sward_ground_d.z, max(sward_ground_d.w, sward_ground_d.z + 0.1), cam_pos.y - wpos.y);
	if (alt_keep < 0.001) {
		return;
	}
	vec2 uv = (wpos.xz - ground_cover_rect.xy) / ground_cover_rect.z;
	if (uv.x < 0.004 || uv.y < 0.004 || uv.x > 0.996 || uv.y > 0.996) {
		return;
	}
	// Near the camera the masks are read through a smooth (B-spline) filter:
	// plain bilinear draws every slanted edge as a row of scallops.
	vec4 cov = dist < 70.0 ? gcv_smooth_cov(uv) : textureLod(ground_cover_tex, uv, 0.0);
	vec2 wp = wpos.xz;
	float sum = cov.r + cov.g + cov.b;
	float g_fade = ground_cover_fade.w > 0.5 ? (1.0 - smoothstep(ground_cover_fade.z, ground_cover_fade.w, dist)) * alt_keep : 0.0;
	if (sum > 0.02 && g_fade > 0.001) {
		// A soft, tufted edge: grass thins into the ground, never a ruled line.
		float edge_n = swg_noise(wp * 9.0) * 0.55 + swg_noise(wp * 2.6) * 0.45;
		// Tall grass gives way over a wider strip than a mown lawn.
		float tall_s = (cov.g + cov.b) / sum;
		float w = smoothstep(mix(0.3, 0.1, tall_s), mix(0.7, 0.92, tall_s), min(sum, 1.0) + (edge_n - 0.5) * mix(0.32, 0.5, tall_s)) * g_fade;
		if (w > 0.001) {
			vec3 d = swg_detail(wp, dist);
			vec3 grass = vec3(0.0);
			if (cov.r > 0.004) {
				float lawn_rise = smoothstep(sward_ground_c.z, sward_ground_c.w, dist);
				grass += swg_lawn(wp, cam_pos.xz, d, lawn_rise, sward_ground_a.x, sward_ground_c.x, sward_ground_a.w, stripe_px, sward_ground_b.w) * cov.r;
			}
			float tall_w = cov.g + cov.b;
			if (tall_w > 0.004) {
				float rise = smoothstep(sward_ground_d.x, sward_ground_d.y, dist);
				float cure_t = (cov.g * sward_ground_a.y + cov.b * sward_ground_a.z) / tall_w;
				float head_t = (cov.g * sward_ground_b.x + cov.b * sward_ground_b.y) / tall_w;
				float fl = cov.g > 0.3 * sum ? sward_ground_b.z : 0.0;
				grass += swg_tall(wp, dist, d, rise, cure_t, head_t, sward_ground_c.y, fl, sward_ground_d.y) * tall_w;
			}
			grass /= sum;
			col = mix(col, grass, w);
			rough = mix(rough, 0.95, w);
			world_n = normalize(mix(world_n, geo_n, w * 0.6));
		}
	}
	float c_fade = (1.0 - smoothstep(ground_cover_fade.x, ground_cover_fade.y, dist)) * alt_keep;
	if (cov.a > 0.02 && c_fade > 0.001) {
		int kind = gcv_kind_at(uv);
		if (kind > 0) {
			vec3 m_col;
			vec2 m_slope;
			float m_rough;
			float m_loose;
			gcv_material(kind, wp, dist, m_col, m_slope, m_rough, m_loose);
			// The fine break-up is smaller than a pixel from a few metres off: there it
			// would draw the edge as jagged steps, so it eases out to its mean.
			float edge_fine = mix(0.5, swg_noise(wp * 14.0), 1.0 - smoothstep(5.0, 14.0, dist));
			float edge_n = edge_fine * 0.6 + swg_noise(wp * 4.0) * 0.4;
			float w_loose = smoothstep(0.36, 0.64, cov.a + (edge_n - 0.5) * 0.4);
			float w_hard = smoothstep(0.44, 0.56, cov.a);
			float w = mix(w_hard, w_loose, m_loose) * c_fade;
			col = mix(col, m_col, w);
			rough = mix(rough, m_rough, w);
			vec3 cover_n = normalize(geo_n - vec3(m_slope.x, 0.0, m_slope.y));
			world_n = normalize(mix(world_n, cover_n, w));
		}
	}
}
