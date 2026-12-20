// Ruins and reclamation (F-045), the shader side of RuinModel: what one
// building looks like, worked out per VERTEX from the world's condition (three
// globals, zero = nothing) and the building's own record (CUSTOM1, all zero =
// none). Line-for-line mirror of RuinModel.effective and RuinModel.channels;
// edit both (ruins_selftest parses the RL_ constants).
//
// building_wall / building_roof include this. With nothing ruined (the master
// in ruin_world.w, or a material's ruin_receive, at 0) the vertex stage returns
// at once and every fragment block is skipped by one flat branch.
// RL_ constants mirror RuinModel; RLK_ ones are the look's own (shader only).
// Every name here starts rl_ / RL_: a name shared with a uniform of the shader
// that includes it does not compile. No instance uniforms.

// years since it was left, plant growth 0..1, the clock's year - 2000, 1 = on
global uniform vec4 ruin_world;
// fire 0..1, flood depth m, quake 0..1, wind 0..1
global uniform vec4 ruin_damage;
// pace, how damp the place is 0..1, quality tier, 1 = missing parts allowed
global uniform vec4 ruin_look;
// 0 in studios and for houses the player placed; 1 on the mapped street.
uniform float ruin_receive : hint_range(0.0, 1.0) = 0.0;
// RuinModel.noise_image(): four unrelated smooth fields, seamless, mean 0.5.
// One read gives four numbers, and its mipmaps fade a pattern to its average
// as it gets finer than a pixel. BuildingBuilder.set_ruin_look binds it.
uniform sampler2D ruin_noise : filter_linear_mipmap, repeat_enable;

const float RL_YEARS_MAX = 500.0;
const float RL_PACE_MIN = 0.25;
const float RL_PACE_MAX = 3.0;
const float RL_FLOOD_MAX_M = 6.2;
const float RL_UNDATED = -9999.0;
const vec2 RL_GRIME = vec2(0.0, 12.0);
const float RL_PEEL_K[4] = { 1.0, 1.0, 0.0, 0.6 };
const float RL_PEEL_A[4] = { 3.0, 6.0, 6.0, 8.0 };
const float RL_PEEL_B[4] = { 25.0, 40.0, 40.0, 50.0 };
const vec2 RL_MOSS = vec2(4.0, 40.0);
const float RL_MOSS_METAL = 0.3;
const vec2 RL_RUST = vec2(5.0, 45.0);
const float RL_RUST_OTHER = 0.25;
const vec2 RL_CRACK = vec2(10.0, 120.0);
const float RL_CRACK_K[4] = { 0.3, 1.0, 1.0, 0.0 };
const vec2 RL_GLASS = vec2(2.0, 30.0);
const float RL_GLASS_MAX = 0.95;
const float RL_ROOF_A[5] = { 15.0, 20.0, 40.0, 30.0, 20.0 };
const float RL_ROOF_B[5] = { 80.0, 90.0, 200.0, 140.0, 90.0 };
const vec2 RL_SAG = vec2(15.0, 80.0);
const float RL_SAG_OTHER = 0.4;
const float RL_WALL_A[4] = { 60.0, 60.0, 150.0, 80.0 };
const float RL_WALL_B[4] = { 200.0, 200.0, 600.0, 250.0 };
const vec2 RL_VINE = vec2(3.0, 45.0);
const float RL_LEAN_MAX_DEG = 3.0;
const float RL_SOOT_TAU_Y = 40.0;
const float RL_SOOT_MIN = 0.4;
const float RL_FLOOD_TAU_Y = 15.0;
const float RL_FLOOD_MIN = 0.25;
const float RL_DARK_YEARS = 2.0;

float rl_s(float a, float b, float x) {
	float t = clamp((x - a) / (b - a), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

float rl_join(float a, float b) {
	return 1.0 - (1.0 - clamp(a, 0.0, 1.0)) * (1.0 - clamp(b, 0.0, 1.0));
}

// BuildingBuilder.WallMode -> 0 wood, 1 stucco, 2 masonry, 3 metal.
int rl_wall_mat(int mode) {
	return mode == 4 ? 1 : ((mode == 5 || mode == 8) ? 2 : (mode == 2 ? 3 : 0));
}

// What this building is, now. True when there is anything to draw.
//   when = (years, plant growth, pace, years since the damage)
bool rl_effective(vec4 own, out vec4 when, out vec4 dmg) {
	when = vec4(0.0, 0.5, 1.0, 0.0);
	dmg = vec4(0.0);
	if (ruin_receive < 0.5 || ruin_world.w < 0.5) {
		return false;
	}
	int rl_g = int(floor(own.g));
	if ((rl_g & 8) != 0) {
		return false;
	}
	when = vec4(ruin_world.x, ruin_world.y, ruin_look.x, 0.0);
	dmg = ruin_damage;
	if ((rl_g & 1) != 0) {
		when.x = clamp((rl_g & 2) != 0 ? own.r : ruin_world.z - own.r, 0.0, RL_YEARS_MAX);
	}
	if ((rl_g & 4) != 0) {
		when.y = float((rl_g / 64) % 32) / 31.0;
	}
	if ((rl_g & 16) != 0) {
		when.z = RL_PACE_MIN + float((rl_g / 2048) % 32) / 31.0 * (RL_PACE_MAX - RL_PACE_MIN);
	}
	bool rl_dated = rl_g != 0 && own.a > RL_UNDATED + 1.0;
	if (rl_g != 0 || own.b > 0.5) {
		if (!rl_dated || ruin_world.z >= own.a) {
			if (rl_dated && dmg == vec4(0.0)) {
				when.w = ruin_world.z - own.a;
			}
			int rl_bits = int(floor(own.b));
			dmg = max(dmg, vec4(float(rl_bits % 32), float((rl_bits / 32) % 32) * RL_FLOOD_MAX_M,
				float((rl_bits / 1024) % 32), float((rl_bits / 32768) % 32)) / 31.0);
		}
	}
	return when.x > 0.0 || dmg != vec4(0.0);
}

// Every channel of one building.
//   a = grime, peel, moss, rust        b = crack, glass, roof_loss, wall_loss
//   c = vine, soot, flood, flood line m    d = sag, lean deg, years, 1 = ruined
//   e = plant growth, the house's own years of neglect (pace and seed in),
//       how far plants could have come 0..1 (vine / growth), seed
void rl_channels(vec4 own, float seed, int mat, int roof, out vec4 a, out vec4 b, out vec4 c, out vec4 d, out vec4 e) {
	a = vec4(0.0);
	b = vec4(0.0);
	c = vec4(0.0);
	d = vec4(0.0);
	e = vec4(0.0);
	vec4 when;
	vec4 dmg;
	if (!rl_effective(own, when, dmg)) {
		return;
	}
	float y = when.x * when.z * (0.75 + 0.5 * seed);
	float v = clamp(when.y, 0.0, 1.0);
	bool wood = mat == 0;
	a.x = rl_s(RL_GRIME.x, RL_GRIME.y, y);
	a.y = rl_join(rl_join(RL_PEEL_K[mat] * rl_s(RL_PEEL_A[mat], RL_PEEL_B[mat], y), RL_PEEL_K[mat] * dmg.x),
		RL_PEEL_K[mat] * 0.4 * dmg.w);
	a.z = ruin_look.y * (0.25 + 0.75 * v) * rl_s(RL_MOSS.x, RL_MOSS.y, y) * (mat == 3 ? RL_MOSS_METAL : 1.0);
	a.w = rl_s(RL_RUST.x, RL_RUST.y, y) * (mat == 3 ? 1.0 : RL_RUST_OTHER);
	b.x = rl_join(RL_CRACK_K[mat] * rl_s(RL_CRACK.x, RL_CRACK.y, y), rl_s(0.1, 0.6, dmg.z) * (mat == 2 ? 1.0 : 0.5));
	b.y = rl_join(rl_join(RL_GLASS_MAX * rl_s(RL_GLASS.x, RL_GLASS.y, y), rl_s(0.1, 0.5, dmg.x)),
		0.7 * rl_s(0.4, 0.9, dmg.w));
	b.z = rl_join(rl_join(rl_join(rl_s(RL_ROOF_A[roof], RL_ROOF_B[roof], y),
		rl_s(0.4, 1.0, dmg.x) * (wood ? 1.0 : 0.8)),
		0.5 * rl_s(0.6, 1.0, dmg.z)), 0.8 * rl_s(0.3, 0.9, dmg.w));
	b.w = rl_join(rl_s(RL_WALL_A[mat], RL_WALL_B[mat], y), wood ? 0.6 * rl_s(0.7, 1.0, dmg.x) : 0.0);
	c.x = v * rl_s(RL_VINE.x, RL_VINE.y, y);
	c.y = rl_s(0.0, 0.5, dmg.x) * max(RL_SOOT_MIN, exp(-when.w / RL_SOOT_TAU_Y));
	c.z = dmg.y > 0.05 ? max(RL_FLOOD_MIN, exp(-when.w / RL_FLOOD_TAU_Y)) : 0.0;
	c.w = dmg.y;
	d.x = rl_s(RL_SAG.x, RL_SAG.y, y) * (wood ? 1.0 : RL_SAG_OTHER);
	d.y = RL_LEAN_MAX_DEG * rl_s(0.5, 1.0, dmg.z);
	d.z = when.x;
	d.w = 1.0;
	e = vec4(v, y, rl_s(RL_VINE.x, RL_VINE.y, y), seed);
}

// Value noise on a hash with no sine (Hoskins): the building shaders' own
// sin(dot()) * 43758 gives one corner two values a kilometre from the origin,
// which drew square patches on the roofs.
float rl_hash(vec2 cell) {
	vec3 q = fract(cell.xyx * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float rl_noise(vec2 at) {
	vec2 i = floor(at);
	vec2 f = at - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(rl_hash(i), rl_hash(i + vec2(1.0, 0.0)), f.x),
		mix(rl_hash(i + vec2(0.0, 1.0)), rl_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}


// =====================================================================
// The look (Phase 3). Everything below is drawn from the channels above.
// Rules: one broad field says where a house has fallen in, and walls, roofs
// and chimneys all read it, so a chimney goes with its roof and a wall only
// breaks down under a roof that is already gone. Missing parts are a matter
// of ruin_look.w (0 while a sun and shade study measures the street). The
// quality tier (ruin_look.z) only takes fine detail away, never a hole.
// `px` is the size of a pixel on the surface in metres: every pattern is
// read at the mip level that fades it to its average before it is finer.
// Cost: within about 120 m a wall reads the noise 4 times (5 within 30 m) and
// a roof 3 (4); further off, and at tier 0, once. What decides a hole also
// runs for the depth and shadow passes, on every layer of a street, so it
// reads nothing: the collapse field is plain arithmetic, and only a wall
// that is really breaking reads one line of noise for its ragged top.
// =====================================================================

const float RLK_TEX_PX = 128.0;     // RuinModel.NOISE_PX
const float RLK_NEAR_PX = 0.12;     // a pixel this big on the surface (about 120 m off): the full look ends
const float RLK_CLOSE_PX = 0.03;    // and the single leaves (about 30 m)
const float RLK_INSIDE = 0.06;      // how dark the inside of a shell reads
const float RLK_FALL_FROM = -0.1;   // rl_fall below this + RLK_FALL_GAIN x loss is gone
const float RLK_FALL_GAIN = 1.25;   // (the field's ragged front reaches a tenth past 0 and 1)
const float RLK_FALL_M = 30.0;      // one sweep of the collapse field, from first to last to fall
const float RLK_RAFTER_M = 0.6;     // rafter spacing along the eave
const vec3 RLK_VOID = vec3(0.012, 0.012, 0.014);
const vec3 RLK_SOOT = vec3(0.03, 0.028, 0.027);
const vec3 RLK_MUD = vec3(0.27, 0.22, 0.15);
const vec3 RLK_RUST = vec3(0.36, 0.17, 0.07);
const vec3 RLK_LEAF_DARK = vec3(0.018, 0.04, 0.014);
const vec3 RLK_LEAF_LIGHT = vec3(0.075, 0.135, 0.035);
const vec3 RLK_STEM = vec3(0.17, 0.13, 0.09);
const vec3 RLK_MOSS_DRY = vec3(0.11, 0.10, 0.065);
const vec3 RLK_MOSS_WET = vec3(0.055, 0.085, 0.028);
const vec3 RLK_GRASS = vec3(0.085, 0.135, 0.04);
const vec3 RLK_STRAW = vec3(0.33, 0.28, 0.15);

float rl_luma(vec3 rgb) {
	return dot(rgb, vec3(0.2126, 0.7152, 0.0722));
}

// Four smooth numbers 0..1 at a spot; the pattern repeats every `period` metres
// (its lumps are about an eighth of that).
vec4 rl_tex(vec2 at, float period, float px) {
	return textureLod(ruin_noise, at / period, log2(max(px * RLK_TEX_PX / period, 1.0)));
}

// Where a house falls in first (low) and last (high), over the ground: a
// sweep across the house in its own direction, so a roof goes from one end,
// with a ragged front. Even between 0 and 1, so `loss` is the share gone.
float rl_fall(vec2 xz, float seed) {
	vec2 d = normalize(vec2(fract(seed * 7.31) - 0.5, fract(seed * 3.77) - 0.5) + 0.001);
	float along = dot(xz, d);
	float across = dot(xz, vec2(-d.y, d.x));
	return abs(fract(along / (2.0 * RLK_FALL_M) + seed * 5.0) * 2.0 - 1.0)
		+ (abs(fract(across / 4.3 + seed * 3.0) * 2.0 - 1.0) - 0.5) * 0.06
		+ (abs(fract((along * 0.6 + across) / 1.7) * 2.0 - 1.0) - 0.5) * 0.025;
}

// How far a spot is from falling: below 0 it is gone. `loss` 0 = nothing goes.
float rl_fall_edge(float fall, float loss) {
	return loss < 0.002 ? 1.0 : fall - (RLK_FALL_FROM + RLK_FALL_GAIN * loss);
}

// The height a wall is broken down to, in metres above the base; far above
// the wall where it still stands whole. `u` = metres along the facade.
// Nothing breaks below rl_wall_low: ask that first, it costs nothing.
float rl_wall_low(float eave, vec4 b) {
	return b.w < 0.002 ? 1000.0 : (eave + 3.0) * (1.0 - b.w * 1.98) - 2.6 * min(1.0, b.w * 6.0);
}

float rl_wall_top(float fall, float u, float eave, float seed, int mat, vec4 b) {
	// Only well inside a hole in the roof: the rafters at its edge keep their wall.
	if (b.w < 0.002 || rl_fall_edge(fall, b.z) > -0.06) {
		return 1000.0;
	}
	float ref = eave + 3.0;
	// The weakest spots come down furthest: a notch, not a level cut.
	float deep = b.w * ref * (0.3 + 1.3 * clamp(0.75 - fall, 0.0, 1.0));
	// A ragged line: broad bites a metre or two wide, then the material's own
	// break (boards splinter, masonry steps down by courses).
	float amt = min(1.0, b.w * 6.0);
	vec4 tj = textureLod(ruin_noise, vec2(u / 9.0, seed * 5.3), 0.0);
	float bite = (tj.r - 0.5) * 2.4 + (tj.g - 0.5) * 1.0;
	float jag;
	if (mat == 0 || mat == 3) {
		float sp = rl_hash(vec2(floor(u / 0.14), seed * 91.0));
		jag = sp * sp * 0.55;
	} else {
		jag = floor(rl_hash(vec2(floor(u / 0.47), seed * 91.0)) * 3.0) * 0.15;
		bite = floor(bite / 0.3) * 0.3;
	}
	return ref - deep - (bite * amt + jag * amt * ruin_look.z * 0.5);
}

// Leaves from two noise reads (`mid` lumps of 0.4 m, `fine` of 7 cm):
// x = 0 bare .. 1 covered, ragged at the edge of the growth,
// y = 0 a dark gap between leaves .. 1 a leaf catching the light.
vec2 rl_leaves(vec4 mid, vec4 fine, float dens) {
	float cut = 1.0 - dens * 1.05;
	float cov = smoothstep(cut - 0.05, cut + 0.12, mid.g * 0.6 + fine.g * 0.25 + fine.r * 0.15);
	return vec2(cov, clamp(fine.r * 0.9 + fine.g * 0.5 - 0.2, 0.0, 1.0));
}

vec3 rl_leaf_color(vec2 lf, float broad) {
	return mix(RLK_LEAF_DARK, RLK_LEAF_LIGHT, lf.y * lf.y) * (0.88 + 0.24 * broad);
}

// A wall. `at` = (metres along the facade, metres above the base), `wq` a
// plane over the wall in world metres (the same at a corner), `top_h` where
// the wall ends now (its eave, or lower where it is broken, then `torn` 1).
// Returns the colour; `veil` = (a green or dead cover's colour, how much) and
// `dim` = what the dirt leaves of the light, for the foundation under it;
// `lift` = relief in metres; `rough` = how much rougher 0..1.
vec3 rl_wall(vec3 rgb, vec2 at, vec2 wq, float top_h, float torn, float px, int mat, float north,
		vec4 a, vec4 b, vec4 c, vec4 e, out vec4 veil, out float dim, out float lift, out float rough) {
	float tier = ruin_look.z;
	float near = 1.0 - smoothstep(0.03, 0.12, px);
	float h = max(at.y, 0.0);
	float from_top = max(top_h - at.y, 0.0);
	float seed = e.w;
	vec4 t0 = rl_tex(wq + seed * vec2(13.0, 7.0), 14.0, px);
	vec4 t1 = t0.argb;
	vec4 t2 = vec4(0.5);
	vec4 tu = t0.gbar;
	vec4 t3 = vec4(0.5);
	if (px < RLK_NEAR_PX && tier > 0.5) {
		t1 = rl_tex(wq + seed * vec2(3.0, 5.0), 3.5, px);
		// Runs down the wall: streaks, stems, hanging strings.
		t2 = rl_tex(vec2(at.x + seed * 29.0, at.y * 0.045), 1.6, px);
		// Along the wall only: how far growth and damp have come at this place.
		tu = textureLod(ruin_noise, vec2(at.x / 11.0, seed * 3.7), 0.0);
		if (px < RLK_CLOSE_PX && tier > 1.5) {
			t3 = rl_tex(wq, 0.55, px);
		}
	}
	float n0 = t0.r;
	float n1 = t1.r;
	float run = t2.r;
	float along = tu.r;
	vec3 col = rgb;
	lift = 0.0;
	float grey = rl_luma(col);

	// ---- paint and render coming away ----
	if (a.y > 0.01) {
		float pm = n0 * 0.62 + n1 * 0.38 - 0.16 * exp(-h / 0.9) - 0.14 * (1.0 - smoothstep(0.0, 1.4, from_top));
		float edge = a.y * 0.95 + 0.06 - pm;
		float w = 0.025 + px * 0.6;
		float bare = tier > 0.5 ? smoothstep(0.0, w, edge) : a.y * 0.5;
		vec3 under;
		if (mat == 1) {
			// Render over brick.
			under = vec3(0.36, 0.20, 0.16);
			if (near > 0.01) {
				float row = at.y / 0.075;
				float bu = at.x / 0.225 + 0.5 * mod(floor(row), 2.0);
				float joint = max(step(0.85, fract(row)), step(0.95, fract(bu)));
				vec3 brick = vec3(0.40, 0.19, 0.14) * (0.75 + 0.5 * rl_hash(floor(vec2(bu, row))));
				under = mix(under, mix(brick, vec3(0.50, 0.48, 0.45), joint), near);
			}
		} else if (mat == 3) {
			under = RLK_RUST * (0.7 + 0.7 * n1);
		} else {
			// Bare wood, silvered, darker where the rain runs.
			under = vec3(0.36, 0.34, 0.31) * (0.62 + 0.45 * n1 + 0.25 * run);
		}
		col = mix(col, under, bare);
		// The lifted edge of what is left throws a thin shadow.
		float lip = smoothstep(-w * 2.0, 0.0, edge) * (1.0 - smoothstep(0.0, w, edge));
		col *= 1.0 - 0.3 * lip * near * step(0.5, tier);
		lift -= 0.004 * bare * step(1.5, tier);
	}

	// ---- cracks: wandering lines where the wall is under strain ----
	if (b.x > 0.02 && tier > 0.5 && near > 0.01) {
		float cn = t0.b + (t1.b - 0.5) * 0.22;
		float line = 1.0 - smoothstep(0.0, 0.006 + px * 0.25, abs(cn - 0.5));
		float where = smoothstep(1.0 - b.x * 1.1, 1.12 - b.x * 1.1, t0.g + 0.22);
		col *= 1.0 - 0.8 * line * where * near;
		lift -= 0.008 * line * where * near;
	}

	// ---- dirt: grey all over, streaks from the top, damp at the foot ----
	float streak = smoothstep(0.45, 0.8, run) * exp(-from_top / (1.2 + 3.5 * n0));
	float foot = 1.0 - smoothstep(0.08, 0.45 + 1.0 * along, h);
	col = mix(col, vec3(grey) * vec3(0.96, 0.94, 0.88), 0.4 * a.x);
	dim = 1.0 - clamp(a.x * (0.22 + 0.22 * n0 + 0.42 * streak + 0.36 * foot), 0.0, 0.8);
	col *= dim;
	// Rust: all over sheet metal, as thin runs under fixings elsewhere.
	if (a.w > 0.01) {
		float r_all = mat == 3 ? smoothstep(1.0 - a.w * 1.05, 1.15 - a.w * 1.05, n0 * 0.6 + n1 * 0.4 + 0.25 * foot) : 0.0;
		float r_run = (1.0 - smoothstep(0.1, 0.24, t2.b)) * exp(-from_top / 2.5) * step(0.5, tier);
		col = mix(col, RLK_RUST * (0.6 + 0.8 * n1), clamp(r_all + r_run * a.w * 1.3, 0.0, 0.9));
	}

	// ---- a flood's line: mud below, a dark rim on it ----
	if (c.z > 0.001) {
		float line_h = at.y - c.w + (tu.g - 0.5) * 0.10;
		float below = 1.0 - smoothstep(-0.015 - px, 0.015 + px, line_h);
		float rim = 1.0 - smoothstep(0.0, 0.07 + px, abs(line_h + 0.03));
		col = mix(col, RLK_MUD * (0.45 + grey) * (0.8 + 0.4 * n1), min(1.0, c.z * 1.6) * below * (0.62 + 0.3 * foot));
		col *= 1.0 - 0.5 * min(1.0, c.z * 1.6) * rim;
	}

	// ---- fire ----
	col = mix(col, RLK_SOOT, c.y * (0.45 + 0.35 * n0) * (0.5 + 0.5 * smoothstep(0.0, max(top_h, 1.0), at.y)));

	// ---- green: moss where water sits, vines up from the foot and down from the top ----
	float grow = e.x;
	float alive = smoothstep(0.08, 0.5, grow);
	vec3 over = vec3(0.0);
	float cover = 0.0;
	if (a.z > 0.004) {
		float zone = foot * 1.2 + (1.0 - smoothstep(0.0, 0.5 + 0.8 * along, from_top)) * (0.5 + 0.5 * torn)
			+ 0.45 * north * n0;
		float moss = smoothstep(0.55, 0.95, n0 * 0.3 + n1 * 0.4 + a.z * zone * 0.9 - 0.12) * min(1.0, a.z * 3.0);
		over = mix(RLK_MOSS_DRY, RLK_MOSS_WET, alive) * (0.7 + 0.6 * n1);
		cover = moss * 0.9;
	}
	if (e.z > 0.02) {
		// How far the growth has come here, in metres past this point.
		float tall = e.z * max(top_h, 2.5);
		float up = tall * (0.1 + 1.25 * (0.5 * n0 + 0.5 * along) * (0.4 + 0.6 * along));
		float down = tall * (0.1 + 0.9 * torn) * 1.1 * t2.g * t2.g * (0.4 + 1.2 * tu.b);
		float inside = max(up - at.y, down - from_top);
		if (inside > 0.0) {
			float dens = smoothstep(0.0, 1.6, inside) * (0.35 + 0.65 * e.z);
			// Dead or alive, the stems are there, and the wall behind them stays damp and dark.
			float stem = 1.0 - smoothstep(0.0, 0.04, abs(run - 0.5));
			col *= 1.0 - 0.28 * dens * a.x;
			col = mix(col, RLK_STEM * (0.7 + 0.6 * n1), stem * dens * 0.85 * (1.0 - 0.6 * alive));
			vec2 lf = rl_leaves(t1, t3, dens * (0.25 + 0.75 * grow));
			float leaf = lf.x * alive;
			over = mix(over, rl_leaf_color(lf, n0), leaf);
			cover = max(cover * (1.0 - leaf), leaf);
			lift += 0.03 * leaf * near * step(1.5, tier);
		}
	}
	// Tufts along a broken top.
	if (torn > 0.5 && e.z * grow > 0.02) {
		float tuft = (1.0 - smoothstep(0.0, 0.08 + 0.3 * n1, from_top)) * smoothstep(0.02, 0.2, e.z * grow);
		over = mix(over, mix(RLK_STRAW, RLK_GRASS, alive) * (0.7 + 0.6 * n1), tuft);
		cover = max(cover, tuft);
	} else if (torn > 0.5) {
		// A fresh break shows the wall's core, darker.
		col *= 1.0 - 0.3 * (1.0 - smoothstep(0.0, 0.3, from_top));
	}
	col = mix(col, over, cover);
	veil = vec4(over, cover);
	rough = clamp(a.x * 0.7 + cover, 0.0, 1.0);
	return col;
}

// A roof. `at` = (metres along the eave, metres up the slope), `xz` the spot
// over the ground, `h_eave` metres above the eave, `edge` = rl_fall_edge there
// (small = next to a hole), `pitch` 1 on a pitched roof, `kind` its
// RuinModel.RoofClass. `bare` out = 1 where the covering is off and the
// boards show.
vec3 rl_roof(vec3 rgb, vec2 at, vec2 xz, float h_eave, float edge, float px, int kind, float pitch,
		float north, vec4 a, vec4 b, vec4 c, vec4 e, out float bare, out float rough, out float lift) {
	float tier = ruin_look.z;
	float near = 1.0 - smoothstep(0.03, 0.12, px);
	float seed = e.w;
	vec4 t0 = rl_tex(xz + seed * vec2(13.0, 7.0), 14.0, px);
	vec4 t1 = t0.argb;
	vec4 t2 = vec4(0.5);
	if (px < RLK_NEAR_PX && tier > 0.5) {
		t1 = rl_tex(xz + seed * vec2(3.0, 5.0), 3.5, px);
		// Rain carries the dirt down the slope.
		t2 = rl_tex(vec2(at.x + seed * 19.0, at.y * 0.05), 1.6, px);
	}
	float n0 = t0.r;
	float n1 = t1.r;
	float run = t2.r;
	float grey = rl_luma(rgb);
	vec3 col = mix(rgb, vec3(grey) * vec3(0.96, 0.94, 0.88), 0.45 * a.x);
	col *= 1.0 - a.x * (0.25 + 0.25 * n0 + 0.22 * smoothstep(0.5, 0.85, run) * pitch);
	lift = 0.0;

	// ---- the covering slips off before the roof falls in ----
	bare = 0.0;
	if (b.z > 0.002 && kind != 1) {
		float slip = 1.0 - smoothstep(0.03, 0.16, edge + (n1 - 0.5) * 0.10);
		if (tier > 0.5) {
			slip = max(slip, smoothstep(1.0 - b.z * 0.55, 1.06 - b.z * 0.55, n1 * 0.6 + t0.g * 0.4));
		}
		bare = slip;
		vec3 deck;
		if (pitch > 0.5) {
			// Boards along the eave, gaps between them.
			float brd = fract(at.y / 0.14);
			deck = vec3(0.23, 0.19, 0.15) * (0.7 + 0.5 * rl_hash(vec2(floor(at.y / 0.14), seed * 7.0)))
				* (1.0 - 0.5 * step(0.9, brd) * near);
		} else {
			deck = vec3(0.30, 0.29, 0.27) * (0.7 + 0.5 * n1);
		}
		col = mix(col, deck, bare);
		lift -= 0.02 * bare * step(1.5, tier);
	}

	// ---- rust on sheet roofs ----
	if (kind == 3) {
		float r = rl_s(RL_RUST.x, RL_RUST.y, e.y);
		float blot = smoothstep(1.0 - r * 1.05, 1.18 - r * 1.05, n0 * 0.55 + n1 * 0.45 + 0.2 * smoothstep(0.35, 0.8, run));
		col = mix(col, RLK_RUST * (0.6 + 0.8 * n1), blot * 0.92);
	} else if (a.w > 0.01 && tier > 0.5) {
		col = mix(col, RLK_RUST * (0.8 + 0.4 * n1), (1.0 - smoothstep(0.1, 0.22, t2.b)) * a.w * 1.6 * pitch);
	}

	// ---- fire ----
	col = mix(col, RLK_SOOT, c.y * (0.55 + 0.4 * n0) * (0.6 + 0.4 * (1.0 - smoothstep(0.0, 0.25, edge))));

	// ---- moss in cushions, thickest where the sun is weakest and low on the slope; grass in the old ones ----
	float grow = e.x;
	float alive = smoothstep(0.08, 0.5, grow);
	float cover = 0.0;
	if (a.z > 0.004) {
		float low = 1.0 - smoothstep(0.0, 2.5, h_eave);
		float want = a.z * (0.55 + 0.45 * north + 0.3 * low + 0.35 * (1.0 - pitch));
		float cush = smoothstep(0.74 - want * 0.62, 0.98 - want * 0.62, n0 * 0.4 + n1 * 0.6);
		vec3 moss_c = mix(RLK_MOSS_DRY, RLK_MOSS_WET, alive) * (0.65 + 0.7 * n1);
		float thick = smoothstep(0.55, 0.9, cush * (0.5 + 0.5 * n0)) * smoothstep(0.35, 0.9, e.z);
		moss_c = mix(moss_c, mix(RLK_STRAW, RLK_GRASS, alive) * (0.6 + 0.5 * t1.a), thick * 0.7);
		col = mix(col, moss_c, cush * 0.92);
		cover = cush;
		lift += 0.025 * cush * near * step(1.5, tier);
	}
	// Vines come over the eaves.
	if (e.z > 0.05 && pitch > 0.5) {
		float reach = e.z * (0.2 + 2.6 * t0.b) - max(h_eave * 2.0, at.y * 0.8);
		if (reach > 0.0) {
			float dens = smoothstep(0.0, 1.4, reach) * (0.3 + 0.7 * e.z);
			vec4 t3 = vec4(0.5);
			if (px < RLK_CLOSE_PX && tier > 1.5) {
				t3 = rl_tex(xz, 0.55, px);
			}
			vec2 lf = rl_leaves(t1, t3, dens * (0.25 + 0.75 * grow));
			float leaf = lf.x * alive;
			col = mix(col, RLK_STEM, dens * 0.25 * (1.0 - alive));
			col = mix(col, rl_leaf_color(lf, n0), leaf);
			cover = max(cover, leaf);
		}
	}
	rough = clamp(a.x * 0.7 + cover + bare, 0.0, 1.0);
	return col;
}
