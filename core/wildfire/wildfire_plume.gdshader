shader_type spatial;
// A wildfire you can see from far off (F-048 slice 8b): the smoke column rising from the burning
// front and the smoke layer that drifts downwind. `part` 0 is the column (one box), 1 the downwind
// layer (its own box). The pyrocumulus cap over the column is a surface of its own
// (wildfire_cap.gdshader), drawn first and into the depth buffer.
//
// Both are ray-marched volumes (brown smoke, lit on its sun side, its billows by a second read of
// the noise toward the sun, and from below by the flames). As the tornado's volumes: the box's back
// faces are drawn with the depth test off and every march stops at the depth buffer, so a ridge in
// front hides the plume and the cap cuts the smoke behind it. Its own haze, not the engine's fog.
// Look only. WildfireLook says the shapes; WildfireVfx sets the uniforms.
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
uniform float haze_cap = 0.62;      // the most the air between may hide of the plume
uniform int debug = 0;            // 5 no column, 6 nothing (the look studio's timing)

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
float column(vec3 p, out float edge, out float tex, out float lit, out vec2 rel, out float r) {
	edge = 1.0;
	tex = 0.5;
	lit = 0.5;
	rel = vec2(0.0);
	r = 1.0;
	float top = cap > 0.0 ? h_c + 0.25 * (h_top - h_c) : h_top;
	if (p.y < -5.0 || p.y > top * 1.05) {
		return 0.0;
	}
	float d = col_dist(p, rel);
	r = col_rad(p.y);
	if (d > r * 1.45) {
		return 0.0;
	}
	float tile = clamp(r * 2.4, 250.0, 6000.0);
	vec3 q = vec3(rel.x, p.y - t_fx * 7.0, rel.y) / tile + noff;
	vec2 n1 = texture(noise_tex, q).rg;
	float k0 = (r - d) / r + (n1.g - 0.45) * 0.6 + (n1.r - 0.5) * 0.4;
	edge = clamp(d / r, 0.0, 1.0);
	if (k0 < -0.15) {
		return 0.0;
	}
	// The billows' own light and shade: thinner smoke toward the sun is a lit face. The same read,
	// at a finer grain, is the small detail.
	float nc = texture(noise_tex, q * 2.3 + vec3(0.31)).g;
	tex = n1.g * 0.6 + nc * 0.4;
	float dens = smoothstep(0.0, 0.2, k0 + (nc - 0.5) * 0.3);
	// (Only where the smoke is thick enough to have a face: the thin fringe is lit evenly.)
	if (dens > 0.25) {
		vec3 sd = sun_dir.y > -0.05 ? sun_dir : vec3(-sun_dir.x, 0.5, -sun_dir.z);
		float ns = texture(noise_tex, q * 2.3 + sd * 0.07 + vec3(0.31)).g;
		lit = clamp(0.5 + (nc - ns) * 2.6 + (n1.g - 0.5) * 0.5, 0.0, 1.0);
	}
	// Thick at the fire, thinning as it rises and spreads; the top melts into the cap or the layer.
	float hh = p.y / max(top, 1.0);
	dens *= mix(1.0, 0.5, smoothstep(0.0, 0.7, hh)) * (1.0 - smoothstep(0.82, 1.04, hh));
	// Near the ground the smoke is drawn into the fire and lifted: thin at eye height, thick above.
	dens *= mix(0.12, 1.0, smoothstep(20.0, 350.0, p.y));
	return dens * amt * 0.011 * (r0 + 300.0) / (r + 300.0);
}

// How much sunlight reaches p inside the column: the chord to the column's sunward edge, analytic.
float col_sun(vec3 p, vec2 off, float r) {
	vec2 s2 = sun_dir.xz;
	float sl = length(s2);
	float path = 0.0;
	if (sl > 1e-3) {
		vec2 u = s2 / sl;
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
	float gh = 220.0 + 0.1 * h_c;
	float k = exp(-max(y, 0.0) / gh);
	return vec3(1.0, 0.36, 0.08) * glow * k * (0.22 + 1.4 * night) * dens_w;
}

// ---- the cap --------------------------------------------------------------------
vec2 cap_c() {
	return down * lean * 1.1;
}

// ---- the downwind layer -----------------------------------------------------------
float haze(vec3 p, out float tex) {
	vec2 rel = p.xz - cap_c();
	float along = dot(rel, down);
	float across = dot(rel, vec2(-down.y, down.x));
	tex = 0.5;
	float r = col_rad(min(haze_h, h_c));
	if (along < -r * 2.2) {
		return 0.0;
	}
	float wide = r * 1.5 + max(along, 0.0) * 0.42;
	if (abs(p.y - haze_h) > haze_th * 1.9 || abs(across) > wide * 1.35 || along > haze_len) {
		return 0.0;
	}
	vec3 q = vec3(along / 9000.0, p.y / 2500.0, across / 6000.0) + noff + vec3(-t_fx * 0.0004, 0.0, 0.0);
	vec2 nz = texture(noise_tex, q).rg;
	tex = nz.r;
	float w = 1.0 - smoothstep(0.35, 1.0, abs(across) / wide + (nz.g - 0.5) * 0.5);
	// Thicker and more ragged as it drifts; its middle wanders up and down.
	float wave = sin(along / 2600.0 + noff.x * 40.0) * 0.5 + sin(across / 1700.0 + noff.y * 40.0) * 0.5;
	float th = haze_th * (0.55 + 0.45 * smoothstep(0.0, r * 4.0, along)) * (0.8 + 0.4 * nz.r);
	float dy = (p.y - haze_h - wave * haze_th * 0.3) / th;
	float v = exp(-dy * dy * 2.2);
	if (w * v < 0.01) {
		return 0.0;
	}
	float fade = smoothstep(-r * 2.2, r * 0.3, along) * (1.0 - smoothstep(0.15 * haze_len, haze_len, along));
	float k = w * v * fade * smoothstep(0.3, 0.75, nz.r * 0.6 + nz.g * 0.4 + 0.1);
	return k * haze_amt * 0.0005 * (1.0 + 2.5 * exp(-max(along, 0.0) / max(r * 3.0, 1.0)));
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

// The air between the eye (height y0) and a point of the plume (height y, t metres off): the optical
// depth through a haze that thins with height. Thick smoke near the ground never hides the whole
// plume (haze_cap): a column that tall is seen from far off, lit on one side and dark on the other.
vec3 aerial(vec3 col, float t, float y0, float y) {
	const float HH = 1400.0;
	float e0 = exp(-max(y0, 0.0) / HH);
	float e1 = exp(-max(y, 0.0) / HH);
	float dy = (max(y, 0.0) - max(y0, 0.0)) / HH;
	float mean = abs(dy) > 0.01 ? (e0 - e1) / dy : e0;
	float hz = 1.0 - exp(-haze_density * t * mean);
	return mix(col, haze_col, min(hz, haze_cap));
}

// The smoke column between ta and tb along the ray, in n steps, onto acc / tr.
void smoke(vec3 ro, vec3 rd, float ta, float tb, int n, float dith, inout vec3 acc, inout float tr) {
	float dt = (tb - ta) / float(n);
	float t = ta + dt * dith;
	bool entered = false;
	for (int i = 0; i < 40; i++) {
		if (i >= n || tr < 0.03) {
			break;
		}
		vec3 p = ro + rd * t;
		float edge;
		float tex;
		float lit;
		vec2 rel;
		float r;
		float dens = column(p, edge, tex, lit, rel, r);
		// The first smoke the ray meets: find where it begins (the column's face is then a clean
		// outline, not a speckle of step-sized jumps) and go on from there.
		if (dens > 0.0 && !entered && i > 0) {
			float ta0 = t - dt;
			float tb0 = t;
			for (int b = 0; b < 3; b++) {
				float tm = 0.5 * (ta0 + tb0);
				if (column(ro + rd * tm, edge, tex, lit, rel, r) > 0.0) {
					tb0 = tm;
				} else {
					ta0 = tm;
				}
			}
			t = tb0 + dt * 0.5 * dith;
			p = ro + rd * t;
			dens = column(p, edge, tex, lit, rel, r);
		}
		if (dens > 0.0) {
			entered = true;
			float sun_t = col_sun(p, rel, r);
			vec3 nrm = normalize(vec3(rel.x, 0.35 * r, rel.y) + vec3(1e-4));
			float hh = clamp(p.y / max(h_c, 1.0), 0.0, 1.0);
			// Brown at the fire, greyer as it rises and the ash falls out.
			vec3 alb = mix(vec3(0.42, 0.29, 0.19), vec3(0.58, 0.49, 0.4), smoothstep(0.1, 0.95, hh));
			float tt = 0.5 + 0.8 * tex;
			vec3 amb_c = ambient(nrm);
			amb_c = mix(vec3(dot(amb_c, vec3(0.2126, 0.7152, 0.0722))), amb_c, 0.5);
			vec3 sun_w = sun_col * vec3(1.0, 0.88, 0.7);
			vec3 col = alb * (amb_c * (0.4 + 0.35 * edge) * tt + sun_w * sun_t * (0.25 + 1.45 * lit) * tt);
			col += alb * vec3(0.04, 0.05, 0.075) * night * (0.4 + 0.6 * lit);
			col += fire_glow(p.y, 1.0) * (0.6 + 0.4 * (1.0 - edge));
			col = aerial(col, t, ro.y, p.y);
			float a = 1.0 - exp(-dens * dt);
			acc += tr * a * col;
			tr *= 1.0 - a;
		}
		t += dt;
	}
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
	if (t1 <= t0 || debug == 6) {
		discard;
	}
	float dith = ign(FRAGCOORD.xy);
	// The angle one pixel subtends.
	float pix = 2.0 / (VIEWPORT_SIZE.y * abs(PROJECTION_MATRIX[1][1]));
	vec3 acc = vec3(0.0);
	float tr = 1.0;
	if (part == 1) {
		int n = int(6.0 * quality) + 3;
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
				vec3 col = vec3(0.56, 0.44, 0.33) * (amb_h * 0.7 + sun_col * vec3(1.0, 0.88, 0.7) * 0.75 * max(sun_dir.y, 0.12) * (0.55 + 0.9 * tex) + vec3(0.03, 0.035, 0.05) * night);
				col = aerial(col, t, ro.y, p.y);
				float a = 1.0 - exp(-dens * dt);
				acc += tr * a * col;
				tr *= 1.0 - a;
			}
			t += dt;
		}
	} else {
		// The smoke stays under the cap's base: march only the part of the ray below it. The cap itself
		// is a surface of its own (wildfire_cap.gdshader) and is in the depth buffer: the march stops
		// at it, so the smoke wraps its foot and passes in front of it.
		vec3 khi = bmax;
		khi.y = min(bmax.y, min(h_c, h_top) + cap_r * 0.3);
		vec2 ks = box_span(ro, rd, bmin, khi);
		float s0 = max(t0, ks.x);
		float s1 = min(t1, ks.y);
		int n = debug == 5 ? 0 : int(10.0 * quality) + 3;
		if (s1 > s0 && n > 0) {
			smoke(ro, rd, s0, s1, n, dith, acc, tr);
		}
	}
	float alpha = 1.0 - tr;
	if (alpha < 0.003) {
		discard;
	}
	ALBEDO = acc / alpha * exposure;
	ALPHA = alpha;
}
