shader_type spatial;
// A wildfire you can see from far off (F-048 slice 8b): the smoke column rising from the burning
// front, the pyrocumulus cap over it when the fire is strong enough, and the smoke layer that drifts
// downwind. `part` 0 is the column and its cap (one box), 1 the downwind layer (its own box).
//
// The column is a ray-marched volume (brown smoke, lit on its sun side and from below by the
// flames). The cap is a SOLID SURFACE found by sphere tracing a signed field (a dome with turrets
// and cauliflower billows), then lit from its slope, its creases and a short march toward the sun,
// so its edges are hard and its sunlit side bright, as a real cumulus is. As the tornado's volumes:
// the box's back faces are drawn with the depth test off and every march stops at the depth buffer,
// so a ridge in front hides the plume. Its own haze, not the engine's fog. Look only.
// WildfireLook says the shapes; WildfireVfx sets the uniforms.
render_mode unshaded, blend_mix, cull_front, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;

global uniform vec4 water_sky_zenith;   // rgb the sky overhead (linear), a daylight
global uniform vec4 water_sky_horizon;  // rgb the haze, a rain

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler3D noise_tex : filter_linear, repeat_enable;

uniform int part = 0;            // 0 column + cap, 1 the downwind layer
uniform vec3 org = vec3(0.0);    // the plume's ground point (world)
uniform vec3 bmin = vec3(-1.0);  // this part's box, metres from org
uniform vec3 bmax = vec3(1.0);
uniform float t_fx = 0.0;        // cosmetic seconds (still while paused)
uniform float quality = 1.0;     // 0.5 .. 1.4
uniform float fine = 1.0;        // 1 = the small billows on the big ones
uniform vec3 noff = vec3(0.0);   // the fire's own place in the noise

uniform vec2 ax = vec2(1.0, 0.0);   // along the front
uniform float half_len = 0.0;       // the front's half length at the ground
uniform float r0 = 300.0;           // the column's half width at the ground
uniform vec2 down = vec2(0.0, 1.0); // the way the wind blows
uniform float lean = 0.0;           // the column's offset downwind at the condensation level
uniform float h_c = 3000.0;         // the cap's base (or the column's top with no cap)
uniform float h_top = 5000.0;
uniform float cap = 0.0;            // 0..1 how much of a cap there is
uniform float cap_r = 2000.0;
uniform float amt = 1.0;
uniform float glow = 0.5;           // 0..1 the flames' light on the smoke
uniform float night = 0.0;          // 0 day .. 1 night

uniform float haze_h = 1800.0;
uniform float haze_th = 700.0;
uniform float haze_len = 8000.0;
uniform float haze_amt = 1.0;

uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);   // toward the sun
uniform vec3 sun_col = vec3(1.0);             // linear, with its energy
uniform float haze_density = 0.00006;
uniform vec3 haze_col = vec3(0.5, 0.55, 0.6);
uniform float exposure = 1.0;
// Four turrets of the cap: (offset x, offset z in cap radii, width, height share); set per plume.
uniform vec4 turret[4];
uniform int debug = 0;            // 1 sun reaching the cap, 2 facing, 3 open (the look studio)

const float SPREAD = 0.3;          // mirror of WildfireLook.SPREAD

float ign(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

// ---- the column -----------------------------------------------------------------
vec2 col_axis(float y) {
	float h = clamp(y / max(h_c, 1.0), 0.0, 1.25);
	return down * lean * pow(h, 1.3);
}

float seg_half(float y) {
	return half_len * (1.0 - smoothstep(0.0, 0.55 * h_c, y));
}

float col_rad(float y) {
	return r0 + SPREAD * y + half_len * 0.35 * smoothstep(0.0, 0.55 * h_c, y);
}

// Distance in plan from the column's core line (the front, shrinking to a point as it rises).
float col_dist(vec3 p, out vec2 rel) {
	rel = p.xz - col_axis(p.y);
	float a = clamp(dot(rel, ax), -seg_half(p.y), seg_half(p.y));
	return length(rel - ax * a);
}

// Smoke per metre at p; `edge` 0 at the core .. 1 at the rim.
float column(vec3 p, out float edge, out float tex) {
	edge = 1.0;
	tex = 0.5;
	float top = cap > 0.0 ? h_c + 0.25 * (h_top - h_c) : h_top;
	if (p.y < -5.0 || p.y > top * 1.05) {
		return 0.0;
	}
	vec2 rel;
	float d = col_dist(p, rel);
	float r = col_rad(p.y);
	if (d > r * 1.45) {
		return 0.0;
	}
	float tile = clamp(r * 2.4, 250.0, 6000.0);
	vec3 q = vec3(rel.x, p.y - t_fx * 7.0, rel.y) / tile + noff;
	vec2 n1 = texture(noise_tex, q).rg;
	vec2 n2 = texture(noise_tex, q * 2.7 + vec3(0.31)).rg;
	tex = n1.g * 0.6 + n2.g * 0.4;
	float k = (r - d) / r + (n1.g - 0.45) * 0.55 + (n1.r - 0.5) * 0.4 + (n2.g - 0.5) * 0.25;
	edge = clamp(d / r, 0.0, 1.0);
	float dens = smoothstep(0.0, 0.32, k);
	// Thick at the fire, thinning as it rises and spreads; the top melts into the cap or the layer.
	float hh = p.y / max(top, 1.0);
	dens *= mix(1.0, 0.5, smoothstep(0.0, 0.7, hh)) * (1.0 - smoothstep(0.82, 1.04, hh));
	// Near the ground the smoke is drawn into the fire and lifted: thin at eye height, thick above.
	dens *= mix(0.12, 1.0, smoothstep(20.0, 350.0, p.y));
	return dens * amt * 0.006 * (r0 + 300.0) / (r + 300.0);
}

// How much sunlight reaches p inside the column: the chord to the column's sunward edge, analytic.
float col_sun(vec3 p) {
	vec2 rel;
	float d = col_dist(p, rel);
	float r = col_rad(p.y);
	vec2 s2 = sun_dir.xz;
	float sl = length(s2);
	float path = 0.0;
	if (sl > 1e-3) {
		vec2 u = s2 / sl;
		vec2 off = p.xz - col_axis(p.y);
		float along = dot(off, u);
		float perp2 = max(dot(off, off) - along * along, 0.0);
		float chord = sqrt(max(r * r - perp2, 0.0)) - along;
		path = max(chord, 0.0) / max(sl, 0.12);
	}
	float up = max(sun_dir.y, 0.05);
	float top = cap > 0.0 ? h_c : h_top;
	path = min(path, max(top - p.y, 0.0) / up);
	return exp(-path * 0.0021 * amt);
}

// Sky light on smoke facing n.
vec3 ambient(vec3 n) {
	vec3 zen = water_sky_zenith.rgb;
	vec3 hz = water_sky_horizon.rgb;
	float up = n.y * 0.5 + 0.5;
	return mix(hz * 0.35, mix(hz, zen, 0.45), up);
}

vec3 fire_glow(float y, float dens_w) {
	float gh = 180.0 + 0.06 * h_c;
	float k = exp(-max(y, 0.0) / gh);
	return vec3(1.0, 0.36, 0.08) * glow * k * (0.35 + 1.1 * night) * dens_w;
}

// ---- the cap --------------------------------------------------------------------
vec2 cap_c() {
	return down * lean * 1.1;
}

float turret_r(float hk) {
	float r = mix(1.15, 0.9, smoothstep(0.0, 0.45, hk));
	float t = clamp((hk - 0.6) / 0.4, 0.0, 1.0);
	return r * sqrt(1.0 - t * t);
}

// The cap's shape without billows, in cap radii: over 0 inside.
float cap_body(vec3 p) {
	float span = max(h_top - h_c, 1.0);
	float hn = (p.y - h_c) / span;
	if (hn < -0.15 || hn > 1.05) {
		return -1.0;
	}
	vec2 q = (p.xz - cap_c()) / cap_r;
	float rc0 = clamp(col_rad(min(h_c, h_top)) / cap_r, 0.2, 0.9);
	// A trunk out of the column, a body of turrets, and a top that spreads and flattens.
	float body = mix(rc0, 0.62, smoothstep(-0.05, 0.4, hn)) + 0.5 * smoothstep(0.55, 0.85, hn);
	float t = clamp((hn - 0.84) / 0.16, 0.0, 1.0);
	body *= sqrt(1.0 - t * t);
	float d = body - length(q);
	float soft = 0.16;
	for (int k = 0; k < 4; k++) {
		vec4 tk = turret[k];
		float hk = hn / tk.w;
		if (hk >= 1.0 || hk < -0.15) {
			continue;
		}
		float dk = tk.z * 0.5 * turret_r(clamp(hk, 0.0, 1.0)) - length(q - tk.xy * (1.0 - 0.25 * hk));
		float m = clamp(0.5 + 0.5 * (dk - d) / soft, 0.0, 1.0);
		d = mix(d, dk, m) + soft * m * (1.0 - m);
	}
	// A forming cap grows out of the column top.
	d -= (1.0 - cap) * 1.1;
	return d;
}

float cap_field(vec3 p, float fin) {
	float s = cap_body(p);
	if (s <= -1.0) {
		return -1.0;
	}
	float tile = cap_r * 2.1;
	vec3 q = vec3(p.x, p.y - t_fx * 2.0, p.z) / tile + noff;
	vec2 nz = texture(noise_tex, q).rg;
	// Billows: the inverted cells are round heads; only near the surface (no crumbs adrift). Toward
	// the top the water freezes and the heads melt into the smooth spreading top.
	float hn = (p.y - h_c) / max(h_top - h_c, 1.0);
	float ice = smoothstep(0.7, 0.95, hn);
	float rough = smoothstep(-0.32, -0.02, s) * (1.0 - 0.65 * ice);
	s += ((nz.g - 0.5) * 0.55 + (nz.r - 0.5) * 0.25) * rough;
	if (fin > 0.5) {
		s += (texture(noise_tex, q * 2.7 + vec3(0.37)).g - 0.5) * 0.2 * rough;
	}
	// A flat-ish, ragged base where the smoke meets the condensation level.
	float base = (p.y - h_c) / cap_r * 2.2 - 0.45 * (nz.r - 0.5) + 0.12;
	return min(s, base);
}

float cap_hit(vec3 ro, vec3 rd, float a0, float a1, int steps, float pix) {
	float tile = cap_r * 2.1;
	// The field's typical slope (the billows' steepest bits are rarer): a longer step, more of them.
	float slope = (1.0 + (fine > 0.5 ? 4.5 : 3.0) * cap_r / tile) / cap_r;
	float safe = 1.0 / slope;
	float t = a0;
	float t_prev = a0;
	for (int k = 0; k < 128; k++) {
		if (k >= steps) {
			break;
		}
		float f = cap_field(ro + rd * t, fine);
		if (f > 0.0) {
			float t_out = t_prev;
			float t_in = t;
			for (int r = 0; r < 5; r++) {
				float tm = 0.5 * (t_out + t_in);
				if (cap_field(ro + rd * tm, fine) > 0.0) {
					t_in = tm;
				} else {
					t_out = tm;
				}
			}
			return t_in;
		}
		t_prev = t;
		// Never finer than about two pixels at this distance (a far cap is cheap).
		t += max(max(-f, 0.02) * safe, 2.0 * pix * t);
		if (t > a1) {
			break;
		}
	}
	return -1.0;
}

vec3 cap_colour(vec3 p, vec3 rd) {
	float e = cap_r * 0.025;
	float f0 = cap_field(p, fine);
	vec3 g = vec3(cap_field(p + vec3(e, 0.0, 0.0), fine) - f0,
		cap_field(p + vec3(0.0, e, 0.0), fine) - f0,
		cap_field(p + vec3(0.0, 0.0, e), fine) - f0);
	float gl = length(g);
	vec3 n = gl > 1e-6 ? -g / gl : -rd;
	// A point out along the normal: well outside a crown, still near cloud in a crease.
	float open = 1.0;
	if (gl > 1e-6) {
		float fo = cap_field(p + n * e * 3.0, fine);
		open = clamp(-fo / (3.0 * gl), 0.0, 1.0);
	}
	// The light marched toward the sun through the cap (the coarse field: the same billows, so a
	// head the noise pushed out is not in its own body's shadow).
	float shade = 0.0;
	vec3 lp = p + n * e * 2.0;
	float ls = cap_r * 0.06;
	int ln = int(2.0 + 2.0 * quality);
	for (int j = 0; j < 6; j++) {
		if (j >= ln) {
			break;
		}
		lp += sun_dir * ls;
		shade += clamp(cap_field(lp, 0.0) * 4.0 + 0.3, 0.0, 1.0) * ls / cap_r;
		ls *= 1.7;
	}
	float tr_sun = exp(-shade * 6.0);
	float facing = smoothstep(-0.35, 0.55, dot(n, sun_dir));
	float direct = facing * tr_sun;
	float hn = clamp((p.y - h_c) / max(h_top - h_c, 1.0), 0.0, 1.0);
	// Cloud water is white; the base still carries the smoke it was made from.
	vec3 alb = mix(vec3(0.66, 0.56, 0.46), vec3(1.0, 0.97, 0.93), smoothstep(0.02, 0.3, hn));
	vec3 amb = ambient(n) * mix(0.45, 1.0, open) * mix(0.5, 1.0, smoothstep(-0.6, 0.4, n.y));
	// The shaded side is a cool grey from the sky; the sunlit side near white. A low sun reddens the
	// light; the sun's own colour carries that.
	// What the sunlit cloud round a shaded face bounces into it: warm, never black.
	vec3 bounce = sun_col * 0.16 * (1.0 - direct) * open;
	// At night the sky and the town light keep it from going black.
	vec3 col = alb * (amb * 0.8 + bounce + sun_col * direct * 1.9 + vec3(0.02, 0.022, 0.03) * night);
	if (debug == 1) { return vec3(tr_sun); }
	if (debug == 2) { return vec3(facing); }
	if (debug == 3) { return vec3(open); }
	// A silver edge where a thin crown is seen toward the sun.
	float rim = pow(1.0 - abs(dot(n, -rd)), 3.0) * max(dot(rd, sun_dir), 0.0) * tr_sun;
	col += sun_col * rim * 0.35;
	// The fire's light on the underside, mostly at night.
	col += vec3(1.0, 0.4, 0.12) * glow * night * 0.1 * (1.0 - smoothstep(0.0, 0.25, hn)) * smoothstep(0.2, -0.6, n.y);
	return col;
}

// ---- the downwind layer -----------------------------------------------------------
float haze(vec3 p, out float tex) {
	vec2 rel = p.xz - cap_c();
	float along = dot(rel, down);
	float across = dot(rel, vec2(-down.y, down.x));
	tex = 0.5;
	float r = col_rad(min(haze_h, h_c));
	if (along < -r) {
		return 0.0;
	}
	float wide = r + max(along, 0.0) * 0.42;
	vec2 nb = texture(noise_tex, vec3(along / 14000.0, 0.13, across / 9000.0) + noff).rg;
	float w = 1.0 - smoothstep(0.35, 1.0, abs(across) / wide + (nb.r - 0.5) * 0.6);
	// Thicker and more ragged as it drifts; its middle wanders up and down.
	float th = haze_th * (0.55 + 0.45 * smoothstep(0.0, r * 4.0, along)) * (0.7 + 0.6 * nb.g);
	float dy = (p.y - haze_h - (nb.r - 0.5) * haze_th * 0.8) / th;
	float v = exp(-dy * dy * 2.2);
	if (w * v < 0.01) {
		return 0.0;
	}
	vec3 q = vec3(along / 9000.0, p.y / 2500.0, across / 6000.0) + noff + vec3(-t_fx * 0.0004, 0.0, 0.0);
	vec2 nz = texture(noise_tex, q).rg;
	tex = nz.r;
	float fade = smoothstep(-r, r * 0.5, along) * (1.0 - smoothstep(0.15 * haze_len, haze_len, along));
	float k = w * v * fade * smoothstep(0.3, 0.75, nz.r * 0.6 + nz.g * 0.4 + 0.1);
	return k * haze_amt * 0.00022 * (1.0 + 2.5 * exp(-max(along, 0.0) / max(r * 3.0, 1.0)));
}

// ----------------------------------------------------------------------------------
vec2 box_span(vec3 ro, vec3 rd, vec3 lo, vec3 hi) {
	vec3 inv = 1.0 / (rd + vec3(1e-7));
	vec3 ta = (lo - ro) * inv;
	vec3 tb = (hi - ro) * inv;
	vec3 tmn = min(ta, tb);
	vec3 tmx = max(ta, tb);
	return vec2(max(max(max(tmn.x, tmn.y), tmn.z), 0.0), min(min(tmx.x, tmx.y), tmx.z));
}

vec3 aerial(vec3 col, float t, float y) {
	float hz = 1.0 - exp(-haze_density * t * exp(-max(y, 0.0) / 1400.0));
	return mix(col, haze_col, hz);
}

void fragment() {
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 rd = normalize(wp - cam);
	vec3 ro = cam - org;
	vec2 sp = box_span(ro, rd, bmin, bmax);
	float t0 = sp.x;
	float t1 = sp.y;
	float dz = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, dz, 1.0);
	float scene = dz <= 0.0 ? 1e9 : length(v.xyz / v.w);
	t1 = min(t1, scene);
	if (t1 <= t0) {
		discard;
	}
	float dith = ign(FRAGCOORD.xy);
	// The angle one pixel subtends.
	float pix = 2.0 / (VIEWPORT_SIZE.y * abs(PROJECTION_MATRIX[1][1]));
	vec3 acc = vec3(0.0);
	float tr = 1.0;
	if (part == 1) {
		int n = int(10.0 * quality) + 4;
		float dt = (t1 - t0) / float(n);
		float t = t0 + dt * dith;
		for (int i = 0; i < 24; i++) {
			if (i >= n || tr < 0.02) {
				break;
			}
			vec3 p = ro + rd * t;
			float tex;
			float dens = haze(p, tex);
			if (dens > 0.0) {
				vec3 amb_h = ambient(vec3(0.0, 1.0, 0.0));
				amb_h = mix(vec3(dot(amb_h, vec3(0.2126, 0.7152, 0.0722))), amb_h, 0.4);
				vec3 col = vec3(0.52, 0.42, 0.33) * (amb_h * 0.75 + sun_col * 0.55 * max(sun_dir.y, 0.1) * (0.7 + 0.6 * tex));
				col = aerial(col, t, p.y);
				float a = 1.0 - exp(-dens * dt);
				acc += tr * a * col;
				tr *= 1.0 - a;
			}
			t += dt;
		}
	} else {
		// The cap: a surface first, so the smoke in front of it is marched only up to it.
		float t_cap = -1.0;
		vec3 cap_col = vec3(0.0);
		if (cap > 0.001 && debug != 4) {
			vec2 cc = cap_c();
			vec3 clo = vec3(cc.x - cap_r * 1.75, h_c - cap_r * 0.35, cc.y - cap_r * 1.75);
			vec3 chi = vec3(cc.x + cap_r * 1.75, h_top * 1.04, cc.y + cap_r * 1.75);
			vec2 cs = box_span(ro, rd, clo, chi);
			cs.y = min(cs.y, t1);
			if (cs.y > cs.x) {
				t_cap = cap_hit(ro, rd, cs.x, cs.y, int(56.0 * quality) + 16, pix);
				if (t_cap > 0.0) {
					vec3 ph = ro + rd * t_cap;
					cap_col = aerial(cap_colour(ph, rd), t_cap, ph.y);
				}
			}
		}
		float t_end = t_cap > 0.0 ? t_cap : t1;
		// The smoke stays under the cap's base: march only the part of the ray below it.
		vec3 khi = bmax;
		khi.y = min(bmax.y, min(h_c, h_top) + cap_r * 0.3);
		vec2 ks = box_span(ro, rd, bmin, khi);
		t0 = max(t0, ks.x);
		t_end = min(t_end, ks.y);
		int n = debug == 5 ? 0 : int(20.0 * quality) + 6;
		float span = max(t_end - t0, 1.0);
		float dt = span / float(n);
		float t = t0 + dt * dith;
		for (int i = 0; i < 48; i++) {
			if (i >= n || tr < 0.01 || t_end <= t0) {
				break;
			}
			vec3 p = ro + rd * t;
			float edge;
			float tex;
			float dens = column(p, edge, tex);
			if (dens > 0.0) {
				float sun_t = col_sun(p);
				vec2 rel;
				col_dist(p, rel);
				vec3 nrm = normalize(vec3(rel.x, 0.35 * col_rad(p.y), rel.y) + vec3(1e-4));
				float hh = clamp(p.y / max(h_c, 1.0), 0.0, 1.0);
				// Brown at the fire, greyer as it rises and the ash falls out.
				vec3 alb = mix(vec3(0.42, 0.32, 0.23), vec3(0.56, 0.49, 0.42), smoothstep(0.15, 0.95, hh));
				float tt = 0.55 + 0.75 * tex;
				vec3 amb_c = ambient(nrm);
				amb_c = mix(vec3(dot(amb_c, vec3(0.2126, 0.7152, 0.0722))), amb_c, 0.5);
				vec3 col = alb * (amb_c * (0.45 + 0.4 * edge) * tt + sun_col * sun_t * 1.05 * tt);
				col += fire_glow(p.y, 1.0) * (0.6 + 0.4 * (1.0 - edge));
				col = aerial(col, t, p.y);
				float a = 1.0 - exp(-dens * dt);
				acc += tr * a * col;
				tr *= 1.0 - a;
			}
			t += dt;
		}
		if (t_cap > 0.0) {
			acc += tr * cap_col;
			tr = 0.0;
		}
	}
	float alpha = 1.0 - tr;
	if (alpha < 0.003) {
		discard;
	}
	ALBEDO = acc / alpha * exposure;
	ALPHA = alpha;
}
