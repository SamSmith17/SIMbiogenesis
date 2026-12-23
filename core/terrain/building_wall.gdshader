shader_type spatial;

// OSM building walls: procedural materials, no texture fetches.
//   0 LAP        horizontal lap-board siding (the original look)
//   1 TRAILER    ribbed mobile-home aluminum, faded paint + oxidation streaks
//   2 CORRUGATED vertical corrugated steel, rust blooming near the ground
//   3 PLYWOOD    T1-11 vertical-groove plywood, per-panel paint jitter
//   4 STUCCO     stucco / CMU render, fine grain + faint block seams
//   5 BRICK      running-bond brick, mortar joints, per-brick colour
//   6 BATTEN     board-and-batten: wide vertical boards with raised battens
//   7 SHINGLE    cedar shake courses, ragged butt edges
//   8 STONE      rubble stone: courses of uneven stones, mortar joints
// Mesh contract (BuildingBuilder):
//   UV.x = metres along the facade, UV.y = metres above the building base
//   (negative = foundation skirt);
//   COLOR.rgb = wall tint; COLOR.a = (trim colour index + 0.5) / 8;
//   UV2.x = wall code + 0.5, code = mode + 16 * (upper mode + 1)
//           + 256 * (shutter colour index + 1)  (upper / shutter -1 = none);
//   UV2.y = per-building seed 0..1;
//   CUSTOM0 = (facade length m, eave height above base m, window grammar
//   + 0.5, lit fraction);
//   CUSTOM1 = the building's own ruin record (RuinModel.pack), only in blocks
//   that hold one.
// A mesh with no UV2 reads code 0 (lap, one tone, no shutters); with no
// CUSTOM0 it draws no windows, trim or eave shade, so old meshes and the
// modal studio's plain parts are unchanged.
//
// Windows (F-023) are painted, not cut: frame, glass with bars, a sill, a
// door in one ground bay of some long facades, a garage door at the end of
// some wide ones, shutters on some houses. At night (npc_night) some glass
// glows warm; a house whose street light chip is lit
// (BuildingBuilder._add_glow_chips, the SAME hash) lights most of its windows.
// Far away the pattern fades to its average and the light goes, so a wall
// never glows as a whole.
render_mode cull_disabled, diffuse_lambert, specular_schlick_ggx;

uniform float board_height_m : hint_range(0.10, 0.50) = 0.22;
uniform float seam_strength : hint_range(0.0, 1.0) = 0.45;
uniform float color_jitter : hint_range(0.0, 0.30) = 0.07;
uniform float wall_roughness : hint_range(0.3, 1.0) = 0.85;
uniform vec4 foundation_color : source_color = vec4(0.52, 0.52, 0.50, 1.0);
// Desert-town wear on the non-lap modes, scaled per building by the seed.
uniform float weathering : hint_range(0.0, 1.0) = 0.55;
// Age on every wall material (look pass 2026-12): rain streaks under eaves and bands, splash-back and
// algae at the foot, sun fade, paint blotches, wood grain, and real relief (battens, laps, mortar) that
// the sun rakes across. 0 = the clean walls of before. Scaled per building by the seed.
uniform float wall_age : hint_range(0.0, 1.0) = 0.6;
uniform float wall_relief : hint_range(0.0, 2.0) = 1.0;
// Optional real facade texture (styled hero buildings only), tiled in metric
// wall UVs; replaces the procedural material above the foundation line.
uniform bool use_wall_tex = false;
uniform sampler2D wall_tex : source_color, filter_linear_mipmap;
uniform vec2 wall_tex_size_m = vec2(4.0, 3.0);
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float snow_depth_m = 0.0;
uniform vec3 snow_color : source_color = vec3(0.90, 0.93, 0.98);

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"
global uniform float veg_sky_fill;
uniform float sky_fill_gain : hint_range(0.0, 3.0) = 1.0;

global uniform float npc_night;
// 1 = the grid is up, 0 = a solar storm has taken it down (F-048 slice 13): the town's windows go dark.
global uniform float grid_power;
#include "res://core/city/city_dark.gdshaderinc"
uniform float window_strength : hint_range(0.0, 1.0) = 1.0;
uniform float window_glow : hint_range(0.0, 8.0) = 2.4;
uniform float trim_strength : hint_range(0.0, 1.0) = 1.0;
const float STOREY_M = 2.8;
const float FACADE_MARGIN_M = 0.6;

// Ruins (F-045). With nothing ruined rl_d.w is 0 and every block below is one skipped branch.
#include "res://core/ruins/ruin_look.gdshaderinc"
varying flat vec4 rl_a;
varying flat vec4 rl_b;
varying flat vec4 rl_c;
varying flat vec4 rl_d;
varying flat vec4 rl_e;

varying vec2 v_mode_seed;
varying vec4 v_win;
varying vec3 v_world_pos;
varying vec3 v_world_normal;

float hash1(float p) {
	return fract(sin(p * 127.1) * 43758.5453);
}

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(41.3, 289.1))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash2(i);
	float b = hash2(i + vec2(1.0, 0.0));
	float c = hash2(i + vec2(0.0, 1.0));
	float d = hash2(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Trim / shutter colours (mirrors BuildingStylePacks.TRIM).
vec3 trim_color(int i) {
	if (i == 1) return vec3(0.88, 0.84, 0.72);
	if (i == 2) return vec3(0.20, 0.21, 0.22);
	if (i == 3) return vec3(0.30, 0.21, 0.14);
	if (i == 4) return vec3(0.16, 0.27, 0.19);
	if (i == 5) return vec3(0.15, 0.20, 0.32);
	if (i == 6) return vec3(0.46, 0.14, 0.12);
	if (i == 7) return vec3(0.58, 0.42, 0.28);
	return vec3(0.93, 0.93, 0.90);
}

// Window grammar table (mirrors BuildingStylePacks.GRAMMAR_*):
// a = (width, height, spacing, sill) m;
// b = (vertical bars, horizontal bars, frame width m, deep reveal 0/1);
// c = (frame in the trim colour 0/1, arched head 0/1, garage door ok 0/1,
//      fixed frame colour index into trim_color);
void grammar(int g, out vec4 a, out vec4 b, out vec4 c) {
	a = vec4(1.0, 1.35, 3.0, 0.85); b = vec4(1.0, 1.0, 0.09, 0.0); c = vec4(1.0, 0.0, 1.0, 0.0);
	if (g == 2) { a = vec4(1.7, 1.1, 4.4, 1.0); b = vec4(1.0, 0.0, 0.07, 0.0); c = vec4(1.0, 0.0, 1.0, 0.0); }
	else if (g == 3) { a = vec4(0.8, 1.0, 3.2, 1.0); b = vec4(0.0, 0.0, 0.09, 1.0); c = vec4(0.0, 0.0, 0.0, 3.0); }
	else if (g == 4) { a = vec4(0.8, 1.25, 2.4, 0.9); b = vec4(1.0, 2.0, 0.07, 0.0); c = vec4(1.0, 0.0, 0.0, 0.0); }
	else if (g == 5) { a = vec4(2.4, 1.0, 3.6, 2.4); b = vec4(3.0, 1.0, 0.06, 0.0); c = vec4(0.0, 0.0, 0.0, 2.0); }
	else if (g == 6) { a = vec4(1.0, 0.8, 3.6, 1.1); b = vec4(1.0, 0.0, 0.05, 0.0); c = vec4(0.0, 0.0, 0.0, 0.0); }
	else if (g == 7) { a = vec4(1.4, 1.5, 2.7, 0.9); b = vec4(1.0, 0.0, 0.07, 0.0); c = vec4(0.0, 0.0, 0.0, 2.0); }
	else if (g == 8) { a = vec4(0.75, 1.75, 2.2, 0.75); b = vec4(1.0, 1.0, 0.11, 0.0); c = vec4(1.0, 0.0, 0.0, 0.0); }
	else if (g == 9) { a = vec4(2.2, 1.95, 3.4, 0.45); b = vec4(1.0, 0.0, 0.045, 0.0); c = vec4(0.0, 0.0, 1.0, 2.0); }
	else if (g == 10) { a = vec4(0.9, 1.45, 2.6, 0.8); b = vec4(2.0, 2.0, 0.08, 0.0); c = vec4(1.0, 0.0, 1.0, 0.0); }
	else if (g == 11) { a = vec4(0.9, 1.5, 2.8, 0.8); b = vec4(1.0, 1.0, 0.09, 0.0); c = vec4(1.0, 0.0, 1.0, 0.0); }
	else if (g == 12) { a = vec4(0.9, 1.25, 3.0, 1.0); b = vec4(0.0, 0.0, 0.08, 1.0); c = vec4(0.0, 1.0, 0.0, 3.0); }
}

// Antialiased box: 1 inside |p| < half, 0 outside, soft over `aa`.
float box2(vec2 p, vec2 half_size, vec2 aa) {
	vec2 q = 1.0 - smoothstep(half_size - aa, half_size + aa, abs(p));
	return q.x * q.y;
}

// A box whose top is a half circle (arched window head).
float arch2(vec2 p, vec2 half_size, vec2 aa) {
	float r = half_size.x;
	float spring = half_size.y - r;
	if (p.y > spring) {
		float d = length(vec2(p.x, p.y - spring));
		return 1.0 - smoothstep(r - aa.x, r + aa.x, d);
	}
	return box2(p, half_size, aa);
}

// Thin bars at n equal divisions across `size`, not at its ends.
float bars(float x, float size, float n, float half_w, float aa) {
	if (n < 0.5) {
		return 0.0;
	}
	float pitch = size / (n + 1.0);
	float t = (x + size * 0.5) / pitch;
	float k = clamp(floor(t + 0.5), 1.0, n);
	float d = abs(x + size * 0.5 - k * pitch);
	return 1.0 - smoothstep(half_w - aa, half_w + aa, d);
}

// A grammar that paints windows at all (CUSTOM0.z).
bool g_has_windows(float z) {
	return int(floor(z)) >= 1;
}

// One wall material at facade point (u, v). Returns the colour; metal / rough
// / wood (1 = takes painted wood trim) through outs.
vec3 wall_material(int mode, float u, float v, float seed, vec3 tint, float wear,
		out float metal, out float rough, out float wood, out float hgt) {
	float shade = 1.0;
	hgt = 0.0;
	metal = 0.0;
	rough = wall_roughness;
	wood = 0.0;
	vec3 rgb = tint;
	if (mode == 1) {
		float rib = sin(TAU * v / 0.08);
		shade = 1.0 + 0.09 * rib;
		shade = mix(shade, 1.0, clamp(fwidth(v / 0.08) * 2.0, 0.0, 1.0));
		float fade = 0.35 * wear;
		rgb = mix(rgb, vec3(dot(rgb, vec3(0.333)) * 1.25 + 0.08), fade);
		float streak = vnoise(vec2(u * 1.7 + seed * 31.0, v * 0.25));
		rgb = mix(rgb, vec3(0.42, 0.27, 0.18), wear * 0.5 * smoothstep(0.55, 0.9, streak));
		metal = 0.30;
		rough = 0.55 + 0.3 * wear;
	} else if (mode == 2) {
		float rib = sin(TAU * u / 0.075);
		shade = 1.0 + 0.13 * rib;
		shade = mix(shade, 1.0, clamp(fwidth(u / 0.075) * 2.0, 0.0, 1.0));
		float ptch = vnoise(vec2(u * 0.8 + seed * 17.0, v * 0.8));
		float ground_rust = smoothstep(1.4, 0.0, v);
		float rust_amt = wear * clamp(0.65 * ground_rust + 0.45 * smoothstep(0.6, 0.95, ptch), 0.0, 1.0);
		rgb = mix(rgb, vec3(0.45, 0.26, 0.15), rust_amt);
		metal = mix(0.6, 0.05, rust_amt);
		rough = mix(0.45, 0.95, rust_amt);
	} else if (mode == 3) {
		float g = fract(u / 0.2);
		float gaa = fwidth(u / 0.2) * 1.5 + 1e-4;
		float groove = 1.0 - 0.35 * (smoothstep(0.06 + gaa, 0.0, g) + smoothstep(1.0 - 0.06 - gaa, 1.0, g));
		float sheet = floor(u / 1.22);
		float pj = (hash1(sheet + seed * 100.0) - 0.5) * 2.0 * (color_jitter + 0.06);
		shade = (1.0 + pj) * groove;
		shade = mix(shade, 1.0, clamp(fwidth(u / 0.2) * 2.0, 0.0, 1.0));
		float peel = wear * 0.3 * smoothstep(1.0, 0.0, v) * vnoise(vec2(u * 3.0, v * 3.0 + seed * 9.0));
		rgb = mix(rgb, vec3(0.48, 0.44, 0.38), peel);
		rough = 0.92;
		wood = 1.0;
	} else if (mode == 4) {
		float grain = 0.94 + 0.12 * vnoise(vec2(u, v) * 8.0);
		float course = fract(v / 0.4);
		float caa = fwidth(v / 0.4) * 1.5 + 1e-4;
		float seams = 1.0 - 0.07 * smoothstep(0.05 + caa, 0.0, course);
		shade = grain * seams;
		shade = mix(shade, grain, clamp(fwidth(v / 0.4) * 2.0, 0.0, 1.0));
		rough = 0.95;
	} else if (mode == 5) {
		// BRICK: 215 x 65 mm bricks, 10 mm joints, running bond.
		float bh = 0.075;
		float bw = 0.225;
		float row = floor(v / bh);
		float bu = u / bw + mod(row, 2.0) * 0.5;
		float bi = floor(bu);
		float fxu = fract(bu);
		float fyv = fract(v / bh);
		float aax = fwidth(bu) * 1.2 + 1e-4;
		float aay = fwidth(v / bh) * 1.2 + 1e-4;
		float jx = 0.045;
		float jy = 0.13;
		float mortar = max(1.0 - smoothstep(jx, jx + aax, min(fxu, 1.0 - fxu)),
			1.0 - smoothstep(jy, jy + aay, min(fyv, 1.0 - fyv)));
		float far_b = clamp(max(aax, aay) * 1.5, 0.0, 1.0);
		mortar *= 1.0 - far_b;
		int pal = int(seed * 4.0) % 4;
		vec3 brick = vec3(0.55, 0.24, 0.18);
		if (pal == 1) brick = vec3(0.45, 0.28, 0.20);
		else if (pal == 2) brick = vec3(0.70, 0.56, 0.42);
		else if (pal == 3) brick = vec3(0.40, 0.17, 0.14);
		brick = mix(brick, tint, 0.18);
		float bj = (hash2(vec2(bi, row) + seed * 13.0) - 0.5) * 0.22 * (1.0 - far_b);
		vec3 b_rgb = brick * (1.0 + bj) * (0.94 + 0.12 * vnoise(vec2(u, v) * 20.0));
		rgb = mix(b_rgb, vec3(0.62, 0.60, 0.56), mortar * 0.85);
		shade = 1.0;
		hgt = -0.006 * mortar;
		rough = 0.92;
	} else if (mode == 6) {
		// BOARD AND BATTEN: 0.30 m boards, 0.06 m raised battens over joints.
		float p = fract(u / 0.30);
		float paa = fwidth(u / 0.30) * 1.5 + 1e-4;
		float half_b = 0.10;
		float batten = 1.0 - smoothstep(half_b, half_b + paa, min(p, 1.0 - p));
		float edge = 1.0 - smoothstep(half_b + paa, half_b + 0.05 + paa, min(p, 1.0 - p));
		float board = floor(u / 0.30);
		float bj = (hash1(board + seed * 77.0) - 0.5) * 0.06;
		shade = (1.0 + bj) * mix(1.0, 1.08, batten) * (1.0 - 0.16 * (edge - batten));
		shade = mix(shade, 1.0, clamp(paa * 3.0, 0.0, 1.0));
		// A 19 mm batten with eased edges (the relief the sun rakes), gone where a board is under a pixel.
		float dq = min(p, 1.0 - p);
		hgt = 0.019 * (1.0 - smoothstep(half_b - 0.012, half_b + 0.012 + paa, dq)) * (1.0 - clamp(paa * 3.0, 0.0, 1.0));
		rough = 0.88;
		wood = 1.0;
	} else if (mode == 7) {
		// CEDAR SHAKE: 0.18 m courses, random widths, ragged butts.
		float ch = 0.18;
		float row = floor(v / ch);
		float fyv = fract(v / ch);
		float w = 0.18 + 0.12 * hash1(row * 3.1 + seed * 5.0);
		float su = u / w + hash1(row * 7.7) * 3.0;
		float si = floor(su);
		float fx = fract(su);
		float rag = 0.05 * hash2(vec2(si, row));
		float aay = fwidth(v / ch) * 1.5 + 1e-4;
		float butt = 1.0 - 0.45 * smoothstep(0.12 + rag + aay, rag, fyv);
		float gap = 1.0 - 0.35 * (1.0 - smoothstep(0.0, 0.05 + fwidth(su), min(fx, 1.0 - fx)));
		float sj = (hash2(vec2(si, row) + seed) - 0.5) * 0.22;
		shade = (1.0 + sj) * butt * gap;
		shade = mix(shade, 1.0, clamp(aay * 2.0, 0.0, 1.0));
		hgt = 0.010 * (1.0 - smoothstep(0.0, 0.9, fyv)) * (1.0 - clamp(aay * 2.0, 0.0, 1.0));
		rough = 0.95;
		wood = 1.0;
	} else if (mode == 8) {
		// STONE: 0.2 m courses of stones of uneven length, 2 cm mortar joints.
		float ch = 0.2;
		float row = floor(v / ch);
		float fyv = fract(v / ch);
		float w = 0.24 + 0.22 * hash1(row * 3.7 + seed * 5.0);
		float su = u / w + hash1(row * 9.1) * 3.0;
		float si = floor(su);
		float fx = fract(su);
		float aax = fwidth(su) * 1.2 + 1e-4;
		float aay = fwidth(v / ch) * 1.2 + 1e-4;
		float jx = 0.01 / w;
		float jy = 0.05;
		float mortar = max(1.0 - smoothstep(jx, jx + aax, min(fx, 1.0 - fx)),
			1.0 - smoothstep(jy, jy + aay, min(fyv, 1.0 - fyv)));
		float far_s = clamp(max(aax, aay) * 1.5, 0.0, 1.0);
		mortar *= 1.0 - far_s;
		float sh = hash2(vec2(si, row) + seed * 11.0);
		vec3 stone = mix(vec3(0.36, 0.33, 0.30), vec3(0.58, 0.52, 0.44), sh);
		stone = mix(stone, vec3(0.44, 0.34, 0.26), step(0.78, hash2(vec2(row, si) + seed * 3.0)) * 0.7);
		stone = mix(stone, tint, 0.3);
		stone *= 0.88 + 0.24 * vnoise(vec2(u, v) * 14.0) * (1.0 - far_s);
		rgb = mix(stone, vec3(0.50, 0.48, 0.45), mortar * 0.8);
		shade = 1.0;
		hgt = -0.012 * mortar + 0.006 * sh * (1.0 - far_s);
		rough = 0.96;
	} else {
		// LAP (mode 0): the original lap-board path.
		float band = v / board_height_m;
		float det = clamp(fwidth(band) * 2.0, 0.0, 1.0);
		float aa = fwidth(band) * 1.5 + 1e-4;
		float bidx = floor(band);
		float fy = fract(band);
		float jitter = (hash1(bidx) - 0.5) * 2.0 * color_jitter;
		float seam = 1.0 - seam_strength * smoothstep(1.0 - 0.12 - aa, 1.0, fy);
		shade = (1.0 + jitter) * seam;
		shade = mix(shade, 1.0, det);
		// Each board leans out to its lower edge (the lap).
		hgt = 0.011 * (1.0 - smoothstep(0.0, 0.92, fy)) * (1.0 - det);
		wood = 1.0;
	}
	return rgb * shade;
}

void vertex() {
	v_mode_seed = UV2;
	v_win = CUSTOM0;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec4 rl_va;
	vec4 rl_vb;
	vec4 rl_vc;
	vec4 rl_vd;
	vec4 rl_ve;
	rl_channels(CUSTOM1, UV2.y, rl_wall_mat(int(floor(UV2.x)) % 16), 4, rl_va, rl_vb, rl_vc, rl_vd, rl_ve);
	rl_a = rl_va;
	rl_b = rl_vb;
	rl_c = rl_vc;
	rl_d = rl_vd;
	rl_e = rl_ve;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}

	int code = int(floor(v_mode_seed.x));
	int mode = code % 16;
	int upper = (code / 16) % 16 - 1;
	int shutter = code / 256 - 1;
	float seed = v_mode_seed.y;
	float wear = weathering * (0.55 + 0.9 * seed);
	float v = UV.y;
	vec3 tint = COLOR.rgb;
	int trim_i = clamp(int(COLOR.a * 8.0), 0, 7);
	vec3 trim = trim_color(trim_i);

	float L = v_win.x;
	float eave = v_win.y;
	bool facade = L > 1.5 && eave > 0.5;

	// Ruins: a wall broken down from the top is not drawn above its break; a
	// chimney or a dormer's cheek goes with the roof under it.
	float rl_top = 1000.0;
	float rl_under = 0.0;
	int rl_mat = rl_wall_mat(mode);
	if (rl_d.w > 0.5) {
		rl_under = step(dot(v_world_normal, CAMERA_POSITION_WORLD - v_world_pos), 0.0);
		if (rl_b.z > 0.002 && ruin_look.w > 0.5) {
			if (facade) {
				if (v > rl_wall_low(eave, rl_b)) {
					rl_top = rl_wall_top(rl_fall(v_world_pos.xz, seed), UV.x, eave, seed, rl_mat, rl_b);
					if (v > rl_top) {
						discard;
					}
				}
			} else if (v > eave - 0.05 && eave > 0.5
					&& rl_fall_edge(rl_fall(v_world_pos.xz, seed), rl_b.z) < 0.03) {
				discard;
			}
		}
		if (rl_under > 0.5) {
			// Seen from inside the shell: bare and in the dark, and nothing more is
			// worked out (a fallen roof shows a whole street's insides).
			ALBEDO = vec3(0.30, 0.28, 0.26) * RLK_INSIDE * (0.5 + rl_luma(COLOR.rgb))
				* (0.85 + 0.3 * smoothstep(0.0, max(eave, 1.0), v));
			ROUGHNESS = 1.0;
			METALLIC = 0.0;
			if (dot(NORMAL, VIEW) < 0.0) {
				NORMAL = -NORMAL;
			}
		}
	}
	// (a fragment() may not return: the rest of the body is one branch, not re-indented)
	if (rl_under < 0.5) {

	float metal;
	float rough;
	float wood;
	float hgt;
	vec3 wall_rgb = wall_material(mode, UV.x, v, seed, tint, wear, metal, rough, wood, hgt);

	// Two-tone: a second material above the first storey on tall houses, in
	// the gables on single-storey ones; a trim band at the change.
	float split = eave > 4.5 ? STOREY_M : eave;
	if (upper >= 0 && facade && v > split) {
		float m2; float r2; float w2; float h2;
		vec3 up_tint = mode == 5 ? tint : tint * vec3(0.92, 0.94, 0.96);
		wall_rgb = wall_material(upper, UV.x, v, seed + 0.37, up_tint, wear, m2, r2, w2, h2);
		metal = m2; rough = r2; wood = w2; hgt = h2;
	}

	// Wear on the plain, cheap modes.
	if (mode == 1 || mode == 2 || mode == 3 || mode == 4) {
		float dirt = wear * 0.30 * smoothstep(0.6, 0.0, v) * step(0.0, v);
		wall_rgb = mix(wall_rgb, wall_rgb * vec3(0.55, 0.50, 0.45), dirt);
		float sun = wear * 0.18 * smoothstep(1.2, 3.5, v);
		wall_rgb = mix(wall_rgb, wall_rgb * 1.18 + 0.03, sun);
	}
	// A broad wash so big facades do not read as one flat paint job.
	wall_rgb *= 1.0 + (vnoise(UV * 0.35) - 0.5) * 0.08;

	vec2 fw = vec2(fwidth(UV.x), fwidth(v)) + 1e-4;
	float detail = 1.0 - smoothstep(0.10, 0.32, max(fw.x, fw.y));

	// ---- Trim: corner boards, belly band, frieze, eave shade ----
	if (facade && v >= 0.0 && trim_strength > 0.0) {
		float trim_m = 0.0;
		if (wood > 0.5) {
			float cw = 0.12;
			float corner = max(1.0 - smoothstep(cw, cw + fw.x, UV.x),
				smoothstep(L - cw - fw.x, L - cw, UV.x));
			float frieze = smoothstep(eave - 0.24 - fw.y, eave - 0.24, v)
				* (1.0 - smoothstep(eave - 0.02, eave + fw.y, v));
			trim_m = max(corner, frieze);
		}
		if (upper >= 0 && eave > 4.5) {
			float belly = 1.0 - smoothstep(0.08, 0.08 + fw.y, abs(v - split));
			trim_m = max(trim_m, belly);
		}
		wall_rgb = mix(wall_rgb, trim * (0.96 + 0.06 * vnoise(UV * 5.0)), trim_m * detail * trim_strength);
		// Shade under the eaves: the overhang keeps the sky off the top of
		// the wall, strongest right under it.
		float under = smoothstep(eave - 0.9, eave, v) * (1.0 - smoothstep(eave, eave + 0.05, v));
		wall_rgb *= 1.0 - 0.28 * under;
		// Grounding: a little dark at the foot of every wall.
		wall_rgb *= 1.0 - 0.15 * smoothstep(0.35, 0.0, v);
	}

	// ---- Age (look pass 2026-12). Every term fades out before its pattern is finer than a pixel. ----
	float age = clamp(wall_age * (0.55 + 0.9 * seed), 0.0, 1.0);
	float grime_m = 0.0;
	if (age > 0.001 && v >= 0.0) {
		vec2 wq = vec2(v_world_pos.x + v_world_pos.z * 0.73, v_world_pos.y);
		// Paint that has not aged evenly: broad blotches, a little warmer where darker.
		float blot = vnoise(wq * 0.55 + seed * 17.0) * 0.6 + vnoise(wq * 1.9 + 4.1) * 0.4;
		wall_rgb *= 1.0 + (blot - 0.5) * 0.24 * age;
		wall_rgb = mix(wall_rgb, wall_rgb * vec3(1.03, 0.99, 0.93), (1.0 - blot) * 0.5 * age);
		// Wood grain along the boards (painted wood: faint).
		if (wood > 0.5) {
			float gk = 1.0 - smoothstep(0.004, 0.014, fw.x);
			float grain = vnoise(vec2(UV.x * 85.0, v * 2.6 + seed * 9.0)) * 0.6
				+ vnoise(vec2(UV.x * 31.0 + 7.0, v * 0.9)) * 0.4 - 0.5;
			wall_rgb *= 1.0 + grain * 0.06 * gk * age;
			hgt += grain * 0.0003 * gk;
		}
		// Rain streaks: dirt carried down from the eave and from every ledge (the storey band), in runs
		// of uneven length.
		float sk = 1.0 - smoothstep(0.05, 0.16, fw.x);
		float run_n = vnoise(vec2(UV.x * 7.0 + seed * 31.0, 0.5));
		float run_f = vnoise(vec2(UV.x * 23.0 + seed * 7.0, v * 0.6));
		float streak = smoothstep(0.34, 0.72, run_n * 0.65 + run_f * 0.35);
		float from_eave = facade ? (eave - v) : 3.0;
		float drop = (1.0 - smoothstep(0.1, 0.9 + 1.8 * run_n, from_eave));
		if (facade && eave > 4.5) {
			float below_band = split - v;
			drop = max(drop, step(0.0, below_band) * (1.0 - smoothstep(0.05, 0.5 + 1.2 * run_n, below_band)) * 0.8);
		}
		float streak_m = streak * drop * sk * 0.52 * age;
		// Splash-back from the ground and the damp that climbs from it.
		float foot_n = vnoise(vec2(UV.x * 1.3 + seed * 3.0, 0.0)) * 0.6 + vnoise(vec2(UV.x * 5.5, v * 2.0)) * 0.4;
		float foot = 1.0 - smoothstep(0.05, 0.25 + 0.75 * foot_n, v);
		grime_m = clamp(streak_m + foot * 0.6 * age, 0.0, 0.75);
		vec3 dirt_rgb = mix(vec3(0.30, 0.27, 0.22), wall_rgb * vec3(0.52, 0.50, 0.46), 0.6);
		wall_rgb = mix(wall_rgb, dirt_rgb, grime_m);
		// Algae on the side the sun does not dry (north: -Z), low down and under the eaves.
		float north = smoothstep(0.15, 0.75, -v_world_normal.z);
		float alg_n = vnoise(wq * 1.1 + 23.0) * 0.55 + vnoise(wq * 4.3) * 0.45;
		float alg = north * smoothstep(0.42, 0.8, alg_n + 0.35 * (1.0 - smoothstep(0.0, 2.2, v))) * 0.4 * age;
		wall_rgb = mix(wall_rgb, wall_rgb * vec3(0.62, 0.74, 0.50) + vec3(0.0, 0.012, 0.0), alg);
		grime_m = max(grime_m, alg);
		// Sun fade where it does reach (south and west), most at the top.
		float sunny = smoothstep(0.1, 0.8, max(v_world_normal.z, -v_world_normal.x * 0.8));
		float fade_m = sunny * 0.10 * age * (facade ? smoothstep(0.0, eave, v) : 0.5);
		wall_rgb = mix(wall_rgb, vec3(dot(wall_rgb, vec3(0.3333))) * 1.08 + 0.02, fade_m);
		rough = clamp(rough + (blot - 0.5) * 0.14 * age + grime_m * 0.12, 0.3, 1.0);
	}
	// Sky hidden by the eave above and by the ground below: the wall darkens into both (a painted
	// occlusion; the screen-space pass is too fine to carry it at a distance).
	if (v >= 0.0) {
		float occ = 0.16 * exp(-v / 0.18);
		if (eave > 0.5) {
			occ += 0.26 * exp(-max(eave - v, 0.0) / 0.32);
		}
		wall_rgb *= 1.0 - clamp(occ, 0.0, 0.5);
	}

	if (use_wall_tex && v >= 0.0) {
		wall_rgb = texture(wall_tex, UV / wall_tex_size_m).rgb;
		metal = 0.0;
		rough = wall_roughness;
		float tex_dirt = weathering * 0.25 * smoothstep(0.5, 0.0, v);
		wall_rgb = mix(wall_rgb, wall_rgb * vec3(0.6, 0.55, 0.5), tex_dirt);
	}

	// Ruins, after the age and photo blocks, before the windows.
	vec4 rl_veil = vec4(0.0);
	float rl_dim = 1.0;
	if (rl_d.w > 0.5) {
		float rl_li;
		float rl_ro;
		vec4 rl_ve;
		float rl_di;
		float rl_torn = step(rl_top, 999.0);
		wall_rgb = rl_wall(wall_rgb, vec2(UV.x, v), vec2(v_world_pos.x + v_world_pos.z * 0.73, v_world_pos.y),
			facade ? min(rl_top, eave) : 3.0, rl_torn, max(fw.x, fw.y), rl_mat,
			smoothstep(0.15, 0.75, -v_world_normal.z), rl_a, rl_b, rl_c, rl_e, rl_ve, rl_di, rl_li, rl_ro);
		rl_veil = rl_ve;
		rl_dim = rl_di;
		// Roughness and relief also feed the depth pass, which runs on every layer of
		// a street: they come off the flat channels, never off the look's noise.
		rough = mix(rough, 0.97, clamp(rl_a.x * 0.7 + rl_e.z * rl_e.x * 0.4, 0.0, 1.0));
		metal *= 1.0 - rl_ro;
	}

	// ---- Windows, doors, garage doors, shutters, sills ----
	float glass_m = 0.0;
	vec3 win_emit = vec3(0.0);
	int g = int(floor(v_win.z));
	if (g >= 1 && facade && v >= 0.0 && window_strength > 0.0) {
		vec4 ga; vec4 gb; vec4 gc;
		grammar(g, ga, gb, gc);
		int hi = int(seed * 1024.0);
		// Each house its own window size, a little.
		float ww = ga.x * (0.9 + 0.2 * hash1(seed * 19.0));
		float wh = ga.y * (0.92 + 0.16 * hash1(seed * 23.0));
		float sp = ga.z;
		float sill = ga.w;
		vec3 frame_rgb = gc.x > 0.5 ? trim : trim_color(int(gc.w));
		// A garage door at one end of a wide facade on some houses.
		bool garage = gc.z > 0.5 && L >= 9.0 && eave >= 2.6
			&& hash1(seed * 61.0 + floor(L * 2.0)) < 0.35;
		float gw = 2.7;
		float g0 = L - FACADE_MARGIN_M - gw;
		float avail = L - 2.0 * FACADE_MARGIN_M;
		float n = floor(avail / sp);
		if (n < 1.0 && avail >= ww + 0.4) {
			n = 1.0;
		}
		if (n >= 1.0) {
			float s_eff = avail / n;
			float uu = UV.x - FACADE_MARGIN_M;
			float cell = floor(uu / s_eff);
			float row = floor(v / STOREY_M);
			float uc = FACADE_MARGIN_M + (cell + 0.5) * s_eff;
			float lu = UV.x - uc;
			float lv = v - row * STOREY_M - sill - wh * 0.5;
			float in_cell = step(0.0, cell) * step(cell, n - 1.0);
			float fits = step(row * STOREY_M + sill + wh, eave - 0.2);
			bool in_garage_zone = garage && row < 0.5 && uc + ww * 0.5 > g0 - 0.3;
			float door_cell = floor(hash2(vec2(seed * 97.0, L * 3.1)) * n);
			if (garage && FACADE_MARGIN_M + (door_cell + 0.5) * s_eff + 0.5 > g0 - 0.3) {
				door_cell = 0.0;
			}
			bool door = row < 0.5 && L >= 5.5 && cell == door_cell
				&& hash1(seed * 53.0 + floor(L * 4.0)) < 0.5 && g != 5 && g != 7 && !in_garage_zone;
			if (in_garage_zone) {
				in_cell = 0.0;
			}
			vec2 p = vec2(lu, lv);
			vec2 half_g = vec2(ww, wh) * 0.5;
			if (door) {
				half_g = vec2(0.48, 1.05);
				p = vec2(lu, v - 1.05);
				fits = step(2.3, eave);
			}
			float fwm = gb.z;
			bool arched = gc.y > 0.5 && !door;
			float outer = (arched ? arch2(p, half_g + fwm, fw) : box2(p, half_g + fwm, fw)) * in_cell * fits;
			float glass = (arched ? arch2(p, half_g, fw) : box2(p, half_g, fw)) * in_cell * fits;
			float mull = 0.0;
			if (!door) {
				mull = max(bars(p.x, ww, gb.x, 0.022, fw.x), bars(p.y, wh, gb.y, 0.022, fw.y));
			}
			// Sill: a light ledge under the window and its shadow.
			float sill_b = 0.0;
			float sill_s = 0.0;
			if (!door && !arched) {
				vec2 sp_c = vec2(lu, lv + half_g.y + fwm + 0.035);
				sill_b = box2(sp_c, vec2(half_g.x + fwm + 0.07, 0.035), fw) * in_cell * fits;
				sill_s = box2(sp_c - vec2(0.0, 0.07), vec2(half_g.x + fwm + 0.07, 0.035), fw) * in_cell * fits;
			}
			// Shutters on houses that have them (not on the door).
			float shut = 0.0;
			if (shutter >= 0 && !door && !arched && g != 9) {
				float sw = ww * 0.45;
				vec2 sp_l = vec2(abs(lu) - (half_g.x + fwm + 0.04 + sw * 0.5), lv);
				shut = box2(sp_l, vec2(sw * 0.5, half_g.y + fwm), fw) * in_cell * fits;
			}
			// Lit: correlated with the house's light chip (same hash).
			float house = float((hi * 7919 + 13) % 1000) / 1000.0;
			float lit_p = house < v_win.w ? 0.65 : 0.07;
			float wl = hash2(vec2(cell + row * 13.0 + seed * 311.0, floor(L * 7.0)));
			float on = door ? 0.0 : step(wl, lit_p);
			float night = clamp(npc_night, 0.0, 1.0) * clamp(grid_power, 0.0, 1.0)
				* city_lit(v_world_pos.xz - v_world_normal.xz);
			vec3 warm = mix(vec3(1.0, 0.66, 0.34), vec3(1.0, 0.82, 0.58), hash1(wl * 41.0));
			if (hash1(wl * 17.0) < 0.08) {
				warm = vec3(0.55, 0.70, 1.0) * 0.7;  // a television
			}
			// Curtains: darker at the sides of a lit window.
			float curtain = 1.0 - 0.45 * smoothstep(half_g.x * 0.45, half_g.x, abs(lu));
			float pane = glass * (1.0 - mull);
			vec3 door_rgb = mix(trim_color(int(hash1(seed * 7.0) * 8.0)), vec3(0.28, 0.18, 0.11), 0.5);
			vec3 glass_rgb = door ? door_rgb : vec3(0.055, 0.07, 0.085);
			vec3 far_glass = glass_rgb;
			float rl_shine = 1.0;
			if (rl_d.w > 0.5) {
				// Each opening its own fate: whole and dirty, broken to a dark hole
				// with teeth of glass at its rim, or boarded up (ground floor first).
				float rl_wk = rl_hash(vec2(cell + seed * 97.0, row * 7.0 + floor(L * 3.0)));
				float rl_wb = rl_hash(vec2(row + seed * 41.0, cell * 3.0 + 1.0));
				bool rl_broken = rl_wk < rl_b.y;
				bool rl_boarded = rl_broken && rl_wb < (row < 0.5 ? 0.42 : 0.10);
				float rl_in = in_cell * fits * detail;
				vec4 rl_wn = rl_tex(vec2(UV.x, v) + seed * 9.0, 1.0, max(fw.x, fw.y));
				frame_rgb = mix(frame_rgb, vec3(0.30, 0.28, 0.25), 0.8 * max(rl_a.y, rl_a.x * 0.5)) * rl_dim;
				door_rgb = mix(door_rgb, vec3(0.26, 0.23, 0.20), 0.7 * rl_a.x);
				glass_rgb = door ? door_rgb : mix(glass_rgb, vec3(0.14, 0.135, 0.12), 0.75 * rl_a.x);
				far_glass = mix(glass_rgb, RLK_VOID, rl_b.y * 0.8);
				rl_shine = 1.0 - 0.7 * rl_a.x;
				if (rl_boarded) {
					float rl_bd = fract(p.x / 0.31 + rl_wk);
					glass_rgb = vec3(0.36, 0.29, 0.20) * (0.72 + 0.4 * rl_wn.g)
						* (1.0 - 0.4 * step(0.93, rl_bd)) * (1.0 - 0.45 * rl_a.x);
					mull = 0.0;
					pane = glass;
					rl_shine = 0.0;
				} else if (rl_broken) {
					float rl_rim = min(half_g.x - abs(p.x), half_g.y - abs(p.y));
					float rl_tooth = rl_wn.r;
					float rl_left = door ? 0.0 : step(rl_rim, 0.28 * rl_tooth * rl_tooth * (0.4 + rl_wb));
					glass_rgb = mix(RLK_VOID, glass_rgb * 1.5 + 0.03, rl_left);
					mull *= rl_wb * rl_wb;
					pane = glass * (1.0 - mull);
					rl_shine *= rl_left;
				}
				// Dirt runs down from every sill; smoke stains rise from every opening.
				float rl_below = -(lv + half_g.y + fwm);
				float rl_sm = step(abs(lu), half_g.x + 0.12) * step(0.0, rl_below)
					* exp(-rl_below / (0.5 + 1.4 * rl_wk)) * (0.35 + 0.65 * rl_wn.b);
				wall_rgb *= 1.0 - 0.6 * rl_a.x * rl_sm * rl_in * (door ? 0.0 : 1.0);
				float rl_above = lv - half_g.y;
				float rl_smoke = (1.0 - smoothstep(half_g.x * 0.7, half_g.x * 1.6, abs(lu))) * step(0.0, rl_above)
					* exp(-rl_above / 1.3);
				wall_rgb = mix(wall_rgb, RLK_SOOT, 0.9 * rl_c.y * rl_smoke * rl_in);
				if (rl_c.y > 0.05 && !rl_boarded) {
					glass_rgb = mix(glass_rgb, RLK_VOID, rl_c.y);
				}
			}
			if (gb.w > 0.5) {
				float rev = box2(p, half_g + fwm, fw) - box2(p, half_g - 0.06, fw);
				wall_rgb = mix(wall_rgb, wall_rgb * 0.55, clamp(rev, 0.0, 1.0) * in_cell * fits * detail);
			}
			vec3 shut_rgb = trim_color(max(shutter, 0));
			vec3 near_rgb = mix(wall_rgb, wall_rgb * 0.7, sill_s);
			near_rgb = mix(near_rgb, trim * 1.03, sill_b);
			// Louvres on the shutters.
			float louv = 1.0 - 0.18 * step(0.5, fract(v / 0.06));
			near_rgb = mix(near_rgb, shut_rgb * mix(louv, 1.0, clamp(fw.y * 25.0, 0.0, 1.0)), shut);
			near_rgb = mix(near_rgb, frame_rgb, clamp(outer - glass, 0.0, 1.0));
			near_rgb = mix(near_rgb, frame_rgb, glass * mull);
			near_rgb = mix(near_rgb, glass_rgb, pane);
			// Door panels.
			if (door) {
				float pnl = box2(vec2(abs(p.x) - 0.2, abs(p.y + 0.15) - 0.42), vec2(0.13, 0.33), fw);
				near_rgb = mix(near_rgb, near_rgb * 0.82, pnl * glass);
			}
			// Garage door: sectional panels, trim surround.
			if (garage && row < 0.5) {
				vec2 gp = vec2(UV.x - (g0 + gw * 0.5), v - 1.05);
				float gfr = box2(gp, vec2(gw * 0.5 + 0.1, 1.15), fw);
				float gdr = box2(gp, vec2(gw * 0.5, 1.05), fw);
				float sec = 1.0 - 0.2 * (1.0 - smoothstep(0.0, 0.02 + fw.y, abs(fract(v / 0.53) - 0.5) - 0.47));
				vec3 gcol = mix(trim, wall_rgb, 0.15) * sec;
				near_rgb = mix(near_rgb, trim, clamp(gfr - gdr, 0.0, 1.0));
				near_rgb = mix(near_rgb, gcol, gdr);
			}
			float cover = (ww * wh) / (s_eff * STOREY_M) * step(sill + wh, eave - 0.2);
			vec3 far_rgb = mix(wall_rgb, far_glass, cover * 0.75);
			wall_rgb = mix(far_rgb, near_rgb, detail * window_strength);
			glass_m = mix(cover * 0.5, pane, detail) * (door ? 0.0 : 1.0) * window_strength * rl_shine;
			win_emit = warm * window_glow * night * pane * on * detail * curtain
				* (0.75 + 0.25 * smoothstep(wh * 0.5, 0.0, abs(lv)));
		}
	}

	// Foundation below the base line (the skirt's V is negative): concrete,
	// or the house's brick when it is a brick house.
	float fnd = smoothstep(0.0, -0.02, v);
	// Concrete block courses (0.2 m) with a per-house tone, from grey to warm
	// stone; brick houses stand on their own brick.
	vec3 fnd_tone = mix(foundation_color.rgb, vec3(0.62, 0.57, 0.50), hash1(seed * 5.3) * 0.8);
	float fc = fract(v / 0.2);
	float fb = fract(UV.x / 0.4 + mod(floor(v / 0.2), 2.0) * 0.5);
	float faa = fwidth(v / 0.2) * 1.5 + 1e-4;
	float fjoint = max(1.0 - smoothstep(0.04, 0.04 + faa, min(fc, 1.0 - fc)),
		1.0 - smoothstep(0.02, 0.02 + fwidth(UV.x / 0.4) * 1.5, min(fb, 1.0 - fb)));
	fjoint *= 1.0 - clamp(faa * 3.0, 0.0, 1.0);
	vec3 fnd_rgb = fnd_tone * (0.92 + 0.16 * vnoise(UV * 3.0)) * (1.0 - 0.18 * fjoint)
		* (1.0 + (hash2(floor(vec2(UV.x / 0.4, v / 0.2)) + seed) - 0.5) * 0.08);
	if (mode == 5) {
		float fm; float fr; float fwd; float fh;
		fnd_rgb = wall_material(5, UV.x, v, seed, tint, 0.0, fm, fr, fwd, fh) * 0.85;
	}
	// Basement windows: painted low in the foundation, so they only show
	// where the ground falls away (the terrain covers the rest).
	if (facade && v < -0.3 && g_has_windows(v_win.z)) {
		float bsp = 3.2;
		float bn = floor((L - 2.0 * FACADE_MARGIN_M) / bsp);
		if (bn >= 1.0) {
			float bs = (L - 2.0 * FACADE_MARGIN_M) / bn;
			float bu = UV.x - FACADE_MARGIN_M;
			float bc = floor(bu / bs);
			float blu = bu - (bc + 0.5) * bs;
			vec2 bp = vec2(blu, v + 0.72);
			float bin = step(0.0, bc) * step(bc, bn - 1.0);
			float bfr = box2(bp, vec2(0.52, 0.27), fw) * bin;
			float bgl = box2(bp, vec2(0.45, 0.20), fw) * bin;
			fnd_rgb = mix(fnd_rgb, trim * 0.9, clamp(bfr - bgl, 0.0, 1.0) * detail);
			fnd_rgb = mix(fnd_rgb, vec3(0.05, 0.06, 0.07), bgl * detail);
		}
	}

	// Relief: the height field tilts the normal (Mikkelsen 2010, bump mapping from screen derivatives),
	// so battens, laps and joints catch a low sun and lose it as it climbs.
	if (wall_relief > 0.001 && v >= 0.0 && !use_wall_tex) {
		float hh = hgt * wall_relief * (1.0 - glass_m);
		vec3 dpx = dFdx(VERTEX);
		vec3 dpy = dFdy(VERTEX);
		float dhx = dFdx(hh);
		float dhy = dFdy(hh);
		vec3 r1 = cross(dpy, NORMAL);
		vec3 r2 = cross(NORMAL, dpx);
		float det_b = dot(dpx, r1);
		vec3 grad = sign(det_b) * (dhx * r1 + dhy * r2);
		vec3 bn = abs(det_b) * NORMAL - grad;
		if (dot(bn, bn) > 1e-20) {
			NORMAL = normalize(mix(NORMAL, normalize(bn), 0.6));
		}
	}
	if (rl_d.w > 0.5) {
		fnd_rgb = mix(fnd_rgb * rl_dim, rl_veil.rgb, rl_veil.a);
		// Nobody is home.
		win_emit *= 1.0 - step(RL_DARK_YEARS, rl_d.z);
		if (rl_under > 0.5) {
			// Seen from inside the shell: bare, in the dark.
			wall_rgb = vec3(0.30, 0.28, 0.26) * RLK_INSIDE * (0.5 + rl_luma(wall_rgb));
			fnd_rgb = wall_rgb;
			win_emit = vec3(0.0);
			glass_m = 0.0;
			if (dot(NORMAL, VIEW) < 0.0) {
				NORMAL = -NORMAL;
			}
		}
	}
	ALBEDO = mix(wall_rgb, fnd_rgb, fnd);
	ROUGHNESS = mix(mix(rough, 0.08, glass_m), 0.9, fnd);
	METALLIC = metal * (1.0 - fnd) * (1.0 - glass_m);
	EMISSION = win_emit * (1.0 - fnd);
	// F-048 1b: a previewed blizzard's snow cover (look only; 0 = the real cover).
	float wxl_sa = wxl_snow_amount(snow_amount);
	float wxl_sd = wxl_snow_depth(snow_depth_m);
	// F-051: this height's snow, and the slope's (as before with no snow bands).
	snm_local(v_world_pos, v_world_normal, wxl_sa, wxl_sd);
	if (wxl_sa > 0.001 || wxl_sd > 0.001) {
		float depth_t = clamp(wxl_sd / 1.5, 0.0, 1.0);
		float up = clamp(v_world_normal.y, 0.0, 1.0);
		float ledge = smoothstep(0.72, 0.96, up);
		float cov = clamp(wxl_sa * 0.35 + depth_t * 0.7, 0.0, 1.0) * ledge;
		ALBEDO = mix(ALBEDO, snow_color, cov);
		ROUGHNESS = mix(ROUGHNESS, 0.92, cov);
	}
	// F-048 1b: hail patches, rime and glaze (look only; nothing at 0).
	float wxl_sp = mix(0.25, 0.55, glass_m);
	vec3 wxl_al = ALBEDO;
	float wxl_ro = ROUGHNESS;
	vec3 wxl_em;
	float wxl_cv;
	wxl_surface((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, clamp(v_world_normal.y, 0.0, 1.0), 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), length(VERTEX), 2.0, wxl_al, wxl_ro, wxl_sp, wxl_em, wxl_cv);
	ALBEDO = wxl_al;
	ROUGHNESS = wxl_ro;
	SPECULAR = wxl_sp;
	EMISSION += wxl_em;
	// Look pass 2026-12: the sky's own light on faces the sun does not reach (Main's veg_sky_fill, the
	// share of the ambient the player turned off), in the sky's colour. A shaded wall is blue-grey, not black.
	if (veg_sky_fill > 0.0005) {
		vec3 sf_c = water_sky_zenith.rgb;
		float sf_l = max(dot(sf_c, vec3(0.2126, 0.7152, 0.0722)), 0.02);
		vec3 sf_tint = mix(vec3(1.0), clamp(sf_c / sf_l, vec3(0.0), vec3(2.0)), 0.22);
		float sf_up = mix(0.55, 1.0, clamp(v_world_normal.y * 0.5 + 0.5, 0.0, 1.0));
		EMISSION += ALBEDO * sf_tint * (veg_sky_fill * sky_fill_gain * 1.6 * sf_up);
	}
	}  // rl_under
}
