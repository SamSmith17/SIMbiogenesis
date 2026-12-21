// Ruins and reclamation (F-045 Phase 4a): the ground of a ruined street, drawn
// BY THE TERRAIN near the camera: cracks and weeds on the roads, broken patches
// where the paving is gone and soil shows, rubble in the ring round a house
// (and on its floor once the roof has gone), silt after a flood, ash after a
// fire. Fades back to the aerial photo with distance.
//
// What it reads (RuinGroundRuntime keeps them; RuinGround builds the pictures):
//   ruin_ground_tex   RGBA8: R paved, G apron, B id (a column of the table)
//   ruin_table_tex    RGBAF 256 x 2: row 0 = that id's record as the four
//                     CUSTOM1 floats of RuinModel.pack
//   ruin_ground_rect  min x, min z, 1 / side m, 1 = a mask exists
// and the three world globals the building shaders use (ruin_look.gdshaderinc).
// The YEARS are those globals, never in a texture, so the slider needs no rebuild.
//
// Identity: with no mask, nothing ruined (ruin_world.w), or a material's
// ruin_ground_receive at 0, rg_apply returns its input untouched.
// Does not include ruin_look.gdshaderinc (that holds per-material uniforms);
// the few rules it needs are mirrored here with RG_ names, and ruins_selftest
// compares the shared constants. Every name here starts rg_ / RG_ / ruin_ground.

// years since it was left, plant growth 0..1, the clock's year - 2000, 1 = on
global uniform vec4 ruin_world;
// fire 0..1, flood depth m, quake 0..1, wind 0..1
global uniform vec4 ruin_damage;
// pace, how damp the place is 0..1, quality tier, 1 = missing parts allowed
global uniform vec4 ruin_look;
global uniform sampler2D ruin_ground_tex : filter_linear, repeat_disable;
global uniform sampler2D ruin_table_tex : filter_nearest, repeat_disable;
global uniform vec4 ruin_ground_rect;

// A private studio that draws terrain sets 0.
uniform float ruin_ground_receive = 1.0;

const float RG_YEARS_MAX = 500.0;
const float RG_PACE_MIN = 0.25;
const float RG_PACE_MAX = 3.0;
const float RG_FLOOD_MAX_M = 6.2;
const float RG_UNDATED = -9999.0;
const vec2 RG_GRIME = vec2(0.0, 12.0);
const vec2 RG_MOSS = vec2(4.0, 40.0);
const vec2 RG_VINE = vec2(3.0, 45.0);
const float RG_SOOT_TAU_Y = 40.0;
const float RG_SOOT_MIN = 0.4;
const float RG_FLOOD_TAU_Y = 15.0;
const float RG_FLOOD_MIN = 0.25;
// The ground's own windows (estimates, like the buildings').
const vec2 RG_CRACK = vec2(3.0, 70.0);       // cracks open in paving
const vec2 RG_WEED = vec2(2.0, 40.0);        // weeds in the cracks
const vec2 RG_BROKEN = vec2(25.0, 150.0);    // paving breaks up and goes
const vec2 RG_LOSS_ROOF = vec2(25.0, 100.0); // a roof's worth of rubble comes down
const vec2 RG_LOSS_WALL = vec2(70.0, 260.0); // and then the walls'
const vec2 RG_FADE = vec2(55.0, 140.0);      // full to x m, the photo from y m
const float RG_PX_FINE = 0.035;              // a pixel this big on the ground: cracks and tufts are gone
const vec3 RG_SOIL = vec3(0.19, 0.145, 0.095);
const vec3 RG_RUBBLE = vec3(0.30, 0.275, 0.25);
const vec3 RG_GRASS = vec3(0.075, 0.125, 0.03);
const vec3 RG_GRASS_DRY = vec3(0.17, 0.15, 0.07);
const vec3 RG_MUD = vec3(0.27, 0.22, 0.15);
const vec3 RG_ASH = vec3(0.035, 0.034, 0.033);

float rg_s(float a, float b, float x) {
	float t = clamp((x - a) / (b - a), 0.0, 1.0);
	return t * t * (3.0 - 2.0 * t);
}

float rg_join(float a, float b) {
	return 1.0 - (1.0 - clamp(a, 0.0, 1.0)) * (1.0 - clamp(b, 0.0, 1.0));
}

// Value noise on a hash with no sine (Hoskins); same as rl_noise.
float rg_hash(vec2 cell) {
	vec3 q = fract(cell.xyx * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float rg_noise(vec2 at) {
	vec2 i = floor(at);
	vec2 f = at - i;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(rg_hash(i), rg_hash(i + vec2(1.0, 0.0)), f.x),
		mix(rg_hash(i + vec2(0.0, 1.0)), rg_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// Mirror of rl_effective without the per-material switch.
//   when = (years, plant growth, pace, years since the damage)
bool rg_effective(vec4 own, out vec4 when, out vec4 dmg) {
	when = vec4(0.0, 0.5, 1.0, 0.0);
	dmg = vec4(0.0);
	if (ruin_world.w < 0.5) {
		return false;
	}
	int g = int(floor(own.g));
	if ((g & 8) != 0) {
		return false;
	}
	when = vec4(ruin_world.x, ruin_world.y, ruin_look.x, 0.0);
	dmg = ruin_damage;
	if ((g & 1) != 0) {
		when.x = clamp((g & 2) != 0 ? own.r : ruin_world.z - own.r, 0.0, RG_YEARS_MAX);
	}
	if ((g & 4) != 0) {
		when.y = float((g / 64) % 32) / 31.0;
	}
	if ((g & 16) != 0) {
		when.z = RG_PACE_MIN + float((g / 2048) % 32) / 31.0 * (RG_PACE_MAX - RG_PACE_MIN);
	}
	bool dated = g != 0 && own.a > RG_UNDATED + 1.0;
	if (g != 0 || own.b > 0.5) {
		if (!dated || ruin_world.z >= own.a) {
			if (dated && dmg == vec4(0.0)) {
				when.w = ruin_world.z - own.a;
			}
			int bits = int(floor(own.b));
			dmg = max(dmg, vec4(float(bits % 32), float((bits / 32) % 32) * RG_FLOOD_MAX_M,
				float((bits / 1024) % 32), float((bits / 32768) % 32)) / 31.0);
		}
	}
	return when.x > 0.0 || dmg != vec4(0.0);
}

// Lays the ruin on the ground colour `col`. `px` = the size of a pixel on the
// ground in metres (taken by the caller outside every branch).
void rg_apply(inout vec3 col, inout float rough, vec3 wpos, vec3 cam_pos, float px) {
	if (ruin_ground_rect.w < 0.5 || ruin_ground_receive < 0.5 || ruin_world.w < 0.5) {
		return;
	}
	float dist = distance(wpos, cam_pos);
	float fade = 1.0 - smoothstep(RG_FADE.x, RG_FADE.y, dist);
	if (fade < 0.002) {
		return;
	}
	vec2 uv = (wpos.xz - ruin_ground_rect.xy) * ruin_ground_rect.z;
	if (uv.x < 0.003 || uv.y < 0.003 || uv.x > 0.997 || uv.y > 0.997) {
		return;
	}
	vec4 m = textureLod(ruin_ground_tex, uv, 0.0);
	float paved = m.r;
	float apron = m.g;
	float on_ground = max(paved, apron);
	if (on_ground < 0.015) {
		return;
	}
	ivec2 ts = textureSize(ruin_ground_tex, 0);
	// The record's edge is a texel staircase: wobble where it is read from by a few
	// metres so a painted region's border runs like a real one.
	vec2 jit = (vec2(rg_noise(wpos.xz * 0.35), rg_noise(wpos.xz * 0.35 + 9.7)) - 0.5) * 4.0 * ruin_ground_rect.z;
	ivec2 ti = clamp(ivec2((uv + jit) * vec2(ts)), ivec2(0), ts - 1);
	int id = int(texelFetch(ruin_ground_tex, ti, 0).b * 255.0 + 0.5);
	vec4 own = id > 0 ? texelFetch(ruin_table_tex, ivec2(id, 0), 0) : vec4(0.0);
	vec4 when;
	vec4 dmg;
	if (!rg_effective(own, when, dmg)) {
		return;
	}
	vec3 col0 = col;
	float rough0 = rough;
	vec2 wp = wpos.xz;
	// One slow field gives each stretch its own pace (0.75 .. 1.25).
	float seed = rg_noise(wp * 0.021 + 5.0);
	float y = when.x * when.z * (0.75 + 0.5 * seed);
	float v = clamp(when.y, 0.0, 1.0);
	float fine = 1.0 - smoothstep(RG_PX_FINE, RG_PX_FINE * 4.0, px);

	float grime = rg_s(RG_GRIME.x, RG_GRIME.y, y);
	float crack_a = rg_join(rg_s(RG_CRACK.x, RG_CRACK.y, y), rg_s(0.1, 0.6, dmg.z));
	float weed_a = v * rg_s(RG_WEED.x, RG_WEED.y, y);
	float broken = rg_s(RG_BROKEN.x, RG_BROKEN.y, y);
	float loss = max(rg_s(RG_LOSS_ROOF.x, RG_LOSS_ROOF.y, y), rg_s(RG_LOSS_WALL.x, RG_LOSS_WALL.y, y));
	float rubble_a = max(0.12 * rg_s(5.0, 40.0, y), loss);
	float green_a = v * rg_s(RG_VINE.x, RG_VINE.y, y);
	float since = when.w;

	// Broad fields shared by everything below.
	float broad = rg_noise(wp * 0.37) * 0.6 + rg_noise(wp * 1.3 + 9.1) * 0.4;
	float mid = rg_noise(wp * 3.1 + 2.7);

	// ----- paving
	if (paved > 0.015) {
		float w = smoothstep(0.1, 0.6, paved);
		// Stains and wear.
		col = mix(col, col * vec3(0.78, 0.8, 0.76), grime * w * 0.8);
		float moss = ruin_look.y * (0.25 + 0.75 * v) * rg_s(RG_MOSS.x, RG_MOSS.y, y);
		col = mix(col, col * vec3(0.8, 1.05, 0.72), moss * w * (0.35 + 0.65 * mid) * 0.55);
		// Cracks: the thin line where two noise fields cross their middle.
		float line = 0.0;
		float wide = 0.0;
		if (crack_a > 0.01) {
			// Slab joints and cracks: the edges of a wobbly ~4.5 m grid, each edge
			// kept or left out by its own hash, so they run in short straight pieces.
			vec2 q = wp + (vec2(rg_noise(wp * 0.3), rg_noise(wp * 0.3 + 7.0)) - 0.5) * 2.4;
			vec2 g = q * 0.22;
			vec2 cid = floor(g);
			vec2 f = g - cid;
			float keep = crack_a * 0.85;
			float hx = rg_hash(cid) < keep ? 1.0 : 0.0;
			float hy = rg_hash(cid + 37.1) < keep ? 1.0 : 0.0;
			float t1 = (0.018 + 0.05 * crack_a) * 0.22;
			float dx = min(f.x, 1.0 - f.x);
			float dy = min(f.y, 1.0 - f.y);
			float lx = (1.0 - smoothstep(0.0, t1, dx)) * hy;
			float ly = (1.0 - smoothstep(0.0, t1, dy)) * hx;
			line = max(lx, ly) * min(1.0, crack_a * 1.5);
			float wx = (1.0 - smoothstep(0.0, t1 * 4.0, dx)) * hy;
			float wy = (1.0 - smoothstep(0.0, t1 * 4.0, dy)) * hx;
			wide = max(wx, wy);
		}
		float line_f = line * fine;
		col = mix(col, col * 0.28, line_f * w);
		// Where the paving has gone: soil and rubble in patches.
		// (the costly noise below is only taken where it can show)
		float hole_n = broad * 0.75 + mid * 0.25;
		float hole = broken > 0.01 ? smoothstep(hole_n - 0.04, hole_n + 0.04, broken * 1.05 - 0.05 + (1.0 - paved) * 0.1) * w : 0.0;
		if (hole > 0.01) {
			vec3 soil = RG_SOIL * (0.8 + 0.4 * mid);
			if (fine > 0.01) {
				float stone = step(0.7, rg_noise(wp * 9.0)) * fine;
				soil = mix(soil, RG_RUBBLE * (0.8 + 0.5 * rg_noise(wp * 23.0)), stone * 0.7);
			}
			col = mix(col, soil, hole);
			rough = mix(rough, 1.0, hole * 0.8);
		}
		// Weeds: in the cracks first, then over the broken ground.
		if (weed_a > 0.01 && (hole > 0.01 || wide > 0.01)) {
			float tuft = smoothstep(0.58 - 0.18 * weed_a, 0.82 - 0.1 * weed_a, rg_noise(wp * 6.0 + 3.0) * 0.6 + rg_noise(wp * 17.0) * 0.4);
			float weeds = weed_a * (wide * 0.8 * tuft * fine + hole * (0.35 + 0.65 * tuft) + wide * 0.15) * w;
			weeds = clamp(weeds + hole * green_a * 0.5, 0.0, 1.0);
			if (weeds > 0.01) {
				vec3 gc = mix(RG_GRASS_DRY, RG_GRASS, v) * (0.7 + 0.7 * rg_noise(wp * 11.0));
				col = mix(col, gc, weeds * 0.85);
			}
		}
	}

	// ----- the ring round a house, and its floor
	if (apron > 0.015 && (y > 4.0 || rubble_a > 0.01)) {
		float a = smoothstep(0.05, 0.8, apron);
		float inside = smoothstep(0.7, 0.98, apron);
		// Worn, trodden-bare earth first, then rubble as the roof and walls come down.
		vec3 soil = RG_SOIL * (0.85 + 0.3 * mid);
		col = mix(col, soil, a * rg_s(4.0, 50.0, y) * 0.5);
		if (rubble_a > 0.01) {
			float edge_n = rg_noise(wp * 4.0) * 0.6 + rg_noise(wp * 11.0) * 0.4;
			float r_amt = rubble_a * smoothstep(0.1, 0.9, a + (edge_n - 0.5) * 0.5) * (0.4 + 0.6 * inside);
			float chunk = step(0.55, rg_noise(wp * 5.5 + 1.3));
			vec3 rub = RG_RUBBLE * (0.65 + 0.5 * rg_noise(wp * 2.3)) * (0.8 + 0.4 * chunk);
			if (fine > 0.01) {
				float speck = step(0.7, rg_noise(wp * 21.0)) * fine;
				rub = mix(rub, rub * 1.5 + 0.03, speck * 0.6);
			}
			col = mix(col, rub, r_amt * 0.9);
			rough = mix(rough, 0.97, r_amt);
		}
		// Plants take it back.
		if (green_a > 0.01 && y > 10.0) {
			float tuft = smoothstep(0.5 - 0.2 * green_a, 0.78, rg_noise(wp * 4.4 + 8.0) * 0.55 + rg_noise(wp * 14.0) * 0.45);
			float grown = green_a * rg_s(10.0, 70.0, y) * (0.25 + 0.75 * tuft) * a * (0.55 + 0.45 * inside);
			vec3 gc = mix(RG_GRASS_DRY, RG_GRASS, v) * (0.7 + 0.7 * rg_noise(wp * 9.0));
			col = mix(col, gc, grown * 0.85);
		}
	}

	// ----- what a flood and a fire left, on the paving and the ground round houses
	float mark = smoothstep(0.015, 0.4, on_ground);
	if (dmg.y > 0.05) {
		float silt = max(RG_FLOOD_MIN, exp(-since / RG_FLOOD_TAU_Y)) * rg_s(0.05, 1.0, dmg.y);
		col = mix(col, RG_MUD * (0.8 + 0.4 * mid), silt * mark * (0.45 + 0.4 * broad));
		rough = mix(rough, 1.0, silt * mark * 0.7);
	}
	if (dmg.x > 0.01) {
		float soot = rg_s(0.0, 0.5, dmg.x) * max(RG_SOOT_MIN, exp(-since / RG_SOOT_TAU_Y));
		float burn = soot * (paved * 0.35 + apron * 0.8) * (0.6 + 0.4 * broad);
		col = mix(col, RG_ASH * (0.7 + 0.8 * mid), burn * mark);
	}
	// Everything above is for a spot close enough to read; the rest is the photo.
	// (Mixed in once so each piece above can be written plainly.)
	col = mix(col0, col, fade);
	rough = mix(rough0, rough, fade);
}
