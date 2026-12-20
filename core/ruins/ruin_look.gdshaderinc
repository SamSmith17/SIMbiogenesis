// Ruins and reclamation (F-045), the shader side of RuinModel: what one
// building looks like, worked out per VERTEX from the world's condition (three
// globals, zero = nothing) and the building's own record (CUSTOM1, all zero =
// none). Line-for-line mirror of RuinModel.effective and RuinModel.channels;
// edit both (ruins_selftest parses the RL_ constants).
//
// Only the ruined variants of building_wall / building_roof include this
// (BuildingBuilder.set_ruin_look); with nothing ruined the shipped shaders run.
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
			int rl_b = int(floor(own.b));
			dmg = max(dmg, vec4(float(rl_b % 32), float((rl_b / 32) % 32) * RL_FLOOD_MAX_M,
				float((rl_b / 1024) % 32), float((rl_b / 32768) % 32)) / 31.0);
		}
	}
	return when.x > 0.0 || dmg != vec4(0.0);
}

// Every channel of one building.
//   a = grime, peel, moss, rust        b = crack, glass, roof_loss, wall_loss
//   c = vine, soot, flood, flood line m    d = sag, lean deg, years, 1 = ruined
void rl_channels(vec4 own, float seed, int mat, int roof, out vec4 a, out vec4 b, out vec4 c, out vec4 d) {
	a = vec4(0.0);
	b = vec4(0.0);
	c = vec4(0.0);
	d = vec4(0.0);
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

// ---- Phase 2's plain look: the surface darkens and dulls, soot blackens it,
// a flood leaves mud up to its line, and green climbs from the foot. `height`
// is metres above the building's base; `n` a broad noise 0..1. `seen_up` 1 on
// a roof: there the green sits all over, not at a foot. ----
vec3 rl_plain(vec3 rgb, float height, float n, float seen_up, vec4 a, vec4 c, vec4 d) {
	if (d.w < 0.5) {
		return rgb;
	}
	float grey = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
	vec3 col = mix(rgb, vec3(grey) * vec3(0.96, 0.94, 0.88), 0.45 * a.x);
	col *= 1.0 - 0.45 * a.x * (0.7 + 0.6 * n);
	float wet_edge = 1.0 - smoothstep(-0.12, 0.12, height - c.w + (n - 0.5) * 0.3);
	col = mix(col, vec3(0.27, 0.22, 0.15) * (0.5 + grey), 0.6 * c.z * wet_edge * (1.0 - seen_up));
	float reach = 0.35 + 2.6 * max(a.z, c.x);
	float foot = 1.0 - smoothstep(0.15 * reach, reach, max(height, 0.0) + (n - 0.5) * 1.2);
	float green = clamp(max(a.z, c.x) * mix(foot * 1.15, 0.75 * n + 0.1, seen_up), 0.0, 0.92);
	col = mix(col, vec3(0.085, 0.125, 0.045) * (0.75 + 0.6 * n), green);
	return mix(col, vec3(0.035, 0.032, 0.03), 0.85 * c.y * (0.65 + 0.35 * n));
}
