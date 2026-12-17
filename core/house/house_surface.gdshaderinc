// The inside of a house with a plan (F-043 Phase 4): the cut rule and the look
// of walls, ceilings and floors, shared by house_surface.gdshader (opaque) and
// house_ghost.gdshader (the x-ray).
//
// Per-triangle data from HouseMesh:
//   CUSTOM0 = (wall normal x, wall normal z, kind, role)
//       kind 0 none, 1 partition, 2 outer wall (the normal points OUT)
//       role 0 wall geometry, 1 goes with its wall, 2 ceiling, 3 a wall joint
//       (inside the walls: nothing as built, wall geometry once a storey is opened)
//   CUSTOM1 = (storey floor y, storey ceiling y, floor pattern, 1 on a doorway's jambs: no skirting)
//       pattern 0 none, 1 wood, 2 tile, 3 carpet, 4 concrete, 5 stone
// HouseCut (core/house/house_cut.gd) MIRRORS the rule and the two constants:
// edit both (house_cut_selftest parses them).

const float HOUSE_KNEE_M = 0.9;
const float HOUSE_COS_CUT = 0.5;

// 0 as built, 1 ceiling off, 2 cutaway, 3 walls down.
uniform int cut_mode = 0;
// The way the camera looks, in the house's plan frame, snapped to 8 sectors.
uniform vec2 cut_view = vec2(0.0, -1.0);
// Self-light so a room reads when the world's ambient is near nothing.
uniform float fill = 0.16;
uniform vec3 tint : source_color = vec3(1.0);
uniform vec3 trim_color : source_color = vec3(0.93, 0.92, 0.89);
uniform float baseboard_m = 0.09;

varying vec3 v_local;
varying vec3 v_nlocal;
varying flat vec4 v_c0;
varying flat vec4 v_c1;

bool house_wall_is_cut(vec4 c0) {
	if (c0.z < 0.5) {
		return false;
	}
	if (cut_mode == 3) {
		return true;
	}
	if (cut_mode != 2) {
		return false;
	}
	float d = dot(c0.xy, cut_view);
	if (c0.z > 1.5) {
		return d < -HOUSE_COS_CUT;
	}
	return abs(d) > HOUSE_COS_CUT;
}

// The vertex after the cut: a cut wall's top comes down to the knee, what goes
// with it (and an opened storey's ceiling) collapses to a point.
vec3 house_cut_vertex(vec3 v, vec4 c0, vec4 c1) {
	int role = int(c0.w + 0.5);
	if (cut_mode == 0) {
		return role == 3 ? vec3(0.0, c1.x, 0.0) : v;
	}
	if (role == 2) {
		return vec3(0.0, c1.x, 0.0);
	}
	if (house_wall_is_cut(c0)) {
		if (role == 1) {
			return vec3(0.0, c1.x, 0.0);
		}
		v.y = min(v.y, c1.x + HOUSE_KNEE_M);
	}
	return v;
}

float house_hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float house_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(house_hash(i), house_hash(i + vec2(1.0, 0.0)), f.x),
		mix(house_hash(i + vec2(0.0, 1.0)), house_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

// A line of half-width w at 0 on a repeating coordinate, filtered by its footprint.
float house_line(float x, float period, float w, float fw) {
	float d = abs(fract(x / period + 0.5) - 0.5) * period;
	float a = 1.0 - smoothstep(w, w + max(fw, 0.0005), d);
	return a * clamp(period / max(fw * 6.0, 0.0001), 0.0, 1.0);
}

// The surface colour (linear) at a point of the house's own frame.
vec3 house_albedo(vec3 base, vec3 p, vec3 n_local, vec4 c0, vec4 c1, vec2 fw) {
	vec3 col = base;
	int pat = int(c1.z + 0.5);
	bool up = n_local.y > 0.7;
	if (up && pat > 0) {
		if (pat == 1) {
			// boards along x, 13 cm wide, butt joints staggered row by row
			float row = floor(p.z / 0.13);
			float off = house_hash(vec2(row, 3.0)) * 1.8;
			float board = floor((p.x + off) / 1.8);
			float tone = house_hash(vec2(row, board));
			col *= 0.86 + 0.26 * tone;
			col = mix(col, col * vec3(1.06, 0.97, 0.9), house_hash(vec2(board, row * 1.7)) * 0.5);
			float grain = house_noise(vec2(p.x * 3.0 + tone * 20.0, p.z * 55.0));
			col *= 0.95 + 0.08 * grain;
			float seam = max(house_line(p.z, 0.13, 0.0025, fw.y), house_line(p.x + off, 1.8, 0.0025, fw.x));
			col *= 1.0 - 0.45 * seam;
		} else if (pat == 2) {
			vec2 cell = floor(p.xz / 0.3);
			col *= 0.95 + 0.07 * house_hash(cell);
			float grout = max(house_line(p.x, 0.3, 0.004, fw.x), house_line(p.z, 0.3, 0.004, fw.y));
			col = mix(col, col * 0.62, grout);
		} else if (pat == 3) {
			col *= 0.9 + 0.16 * house_noise(p.xz * 90.0) * clamp(0.02 / max(fw.x + fw.y, 0.0001), 0.0, 1.0);
		} else {
			col *= 0.93 + 0.1 * house_noise(p.xz * 2.3) + 0.04 * house_noise(p.xz * 17.0);
		}
		return col;
	}
	int wall_role = int(c0.w + 0.5);
	if (c0.z > 0.5 && (wall_role == 0 || wall_role == 3) && abs(n_local.y) < 0.3) {
		// a wall face: skirting board at its foot, and a soft shade into the corners
		float h = p.y - c1.x;
		float room = max(c1.y - c1.x, 1.0);
		if (h < baseboard_m && h > -0.001 && c1.w < 0.5) {
			col = trim_color * (0.9 + 0.1 * smoothstep(0.0, baseboard_m, h));
		} else {
			col *= 1.0 - 0.10 * (1.0 - smoothstep(baseboard_m, baseboard_m + 0.02, h));
		}
		col *= mix(0.86, 1.0, smoothstep(0.0, 0.7, h)) * mix(0.9, 1.0, smoothstep(0.0, 0.5, room - h));
	}
	return col;
}
