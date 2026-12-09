shader_type spatial;
// A tornado you can see (F-048 slice 6b): the condensation funnel, the lowered wall cloud above it and
// the debris and dust cloud at the ground, each a soft volume ray-marched inside its own box (`part`
// picks which). The box's BACK faces are drawn with the depth test off, and the march stops at the
// depth buffer, so a hill in front of the funnel hides it and the debris cloud sinks softly into the
// ground. Look only: nothing reads it. TornadoLook says the shapes; TornadoVfx sets the uniforms.
// Its own haze, not the engine's fog: the engine fogs the box face, not the cloud.
render_mode unshaded, blend_mix, cull_front, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;

global uniform vec4 water_sky_zenith;   // rgb the sky overhead (linear), a daylight
global uniform vec4 water_sky_horizon;  // rgb the haze, a rain

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler3D noise_tex : filter_linear, repeat_enable;
// The wall cloud's upper part darkens what is behind it (the sky's own storm base) instead of
// painting a grey of its own: no silhouette where it rises into the base.

uniform int part = 0;            // 0 funnel, 1 wall cloud, 2 debris
uniform vec3 org = vec3(0.0);    // the vortex's ground point (world)
uniform vec3 bmin = vec3(-1.0);  // this part's box, metres from org
uniform vec3 bmax = vec3(1.0);
uniform float t_fx = 0.0;        // cosmetic seconds (still while paused)
uniform float quality = 1.0;     // 0.5 .. 1.5: steps

uniform float h_top = 750.0;     // where the funnel meets the wall cloud
uniform float r0 = 40.0;         // funnel radius at the ground
uniform float r1 = 160.0;        // ... where it joins the wall cloud
uniform float tip = 0.0;         // the funnel's lowest point as a share of h_top
uniform vec4 bend = vec4(0.0);   // xy the top's offset from the bottom, zw the bulge (metres)
uniform float spin = 1.0;        // rad / s of the visible swirl
uniform float funnel_amt = 1.0;
uniform float min_px_r = 0.0;    // metres a pixel spans per metre of distance (keeps a far rope >= ~1 px)

uniform float wall_r = 900.0;
uniform float wall_bot = 700.0;
uniform float wall_top = 1050.0;
uniform float wall_amt = 1.0;

uniform float deb_r = 150.0;
uniform float deb_h = 150.0;
uniform float deb_amt = 1.0;

uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);   // toward the sun
uniform vec3 sun_col = vec3(1.0);             // linear, with its energy
uniform float sun_vis = 0.25;                 // how much of the sun gets under the storm
uniform float haze_density = 0.00006;
uniform vec3 haze_col = vec3(0.5, 0.55, 0.6);
uniform float exposure = 1.0;

float ign(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

vec2 axis_at(float y) {
	float h = clamp(y / h_top, 0.0, 1.0);
	return bend.xy * h + bend.zw * (4.0 * h * (1.0 - h));
}

float rad_at(float y) {
	float h = clamp(y / h_top, 0.0, 1.0);
	float r = r0 * (1.0 + 1.6 * h) + max(r1 - 2.6 * r0, 0.0) * pow(h, 2.5);
	// The tip: pointed while it lowers or lifts.
	float span = 0.1 * (1.0 - tip) + 0.03;
	return r * mix(0.12, 1.0, smoothstep(tip, tip + span, h));
}

vec2 rot(vec2 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

// Sky light a surface facing n gets, under the storm.
vec3 ambient(vec3 n, float shade) {
	vec3 zen = water_sky_zenith.rgb;
	vec3 hz = water_sky_horizon.rgb;
	vec3 ground = hz * 0.28;
	float up = n.y * 0.5 + 0.5;
	vec3 a = mix(mix(ground, hz, 0.62), mix(hz, zen, 0.4), up) * shade;
	// The brighter side of the sky is the sun's side, even under cloud.
	vec2 sxz = normalize(sun_dir.xz + vec2(1e-4, 0.0));
	float side = 0.86 + 0.24 * dot(normalize(n.xz + vec2(1e-5)), sxz) * (1.0 - abs(n.y));
	a = mix(vec3(dot(a, vec3(0.2126, 0.7152, 0.0722))), a, 0.45);
	return a * side;
}

vec3 sunlit(vec3 n, float shade) {
	float d = max(dot(n, sun_dir) * 0.6 + 0.4, 0.0);
	return sun_col * sun_vis * d * shade;
}

// ---- the funnel -----------------------------------------------------------------
// Density (per metre) at p, and the light on it.
float funnel(vec3 p, out vec3 n, out float rr, out float tex) {
	vec2 c = axis_at(p.y);
	vec2 q = p.xz - c;
	float d = length(q);
	float r = rad_at(p.y);
	rr = r;
	float h = p.y / h_top;
	n = vec3(q.x, 0.0, q.y) / max(d, 1e-3);
	tex = 0.5;
	if (h < tip || h > 1.02) {
		return 0.0;
	}
	// The swirl: bands that wind up the funnel and turn with it.
	float ang = atan(q.y, q.x);
	float u = (ang + spin * t_fx) / 6.2831853;
	float n1 = texture(noise_tex, vec3(u * 2.0 + h * 0.8, p.y / (h_top * 0.45), 0.37)).r;
	float n2 = texture(noise_tex, vec3(u * 4.0 + h * 2.5, p.y / (r * 2.2 + 25.0), 0.71)).g;
	tex = n2;
	float edge = d + r * (0.16 * (n1 - 0.5) + 0.06 * (n2 - 0.5));
	float k = smoothstep(r, r * 0.78, edge);
	// The bottom thins into the debris; the top melts into the wall cloud.
	k *= mix(0.4, 1.0, smoothstep(tip, tip + 0.07, h)) * (1.0 - smoothstep(0.9, 1.02, h));
	return k * funnel_amt * 9.0 / max(r, 2.0);
}

vec4 march_funnel(vec3 ro, vec3 rd, float t0, float t1, float dith, out float t_first) {
	vec3 acc = vec3(0.0);
	float tr = 1.0;
	float t = t0;
	t_first = t1;
	int n_max = int(40.0 * quality);
	for (int i = 0; i < 72; i++) {
		if (i >= n_max || t > t1 || tr < 0.01) {
			break;
		}
		vec3 p = ro + rd * t;
		vec2 c = axis_at(p.y);
		float r = rad_at(p.y);
		float r_eff = max(r, t * min_px_r);
		float d = length(p.xz - c);
		float sdf = d - r_eff * 1.12;
		if (sdf > 0.0) {
			// Empty space: skip toward the surface (the shape changes slowly with height).
			t += max(sdf * 0.85, 0.4 + 0.002 * t);
			continue;
		}
		vec3 nrm;
		float rr;
		float tex;
		float dens = funnel(p, nrm, rr, tex);
		// A far rope is drawn a pixel wide and thinner instead of vanishing.
		dens *= clamp(rr / r_eff, 0.0, 1.0);
		if (r_eff > rr) {
			float d2 = length(p.xz - c);
			dens = max(dens, smoothstep(r_eff, r_eff * 0.4, d2) * funnel_amt * 5.0 / r_eff * (rr / r_eff) * 1.6);
		}
		float dt = max(r_eff * 0.16, 0.3) * (0.6 + 0.8 * dith);
		if (dens > 0.0) {
			float h = clamp(p.y / h_top, 0.0, 1.0);
			// Darker up under the wall cloud; the bands in the condensation.
			float shade = mix(1.0, 0.72, smoothstep(0.5, 1.0, h)) * (0.85 + 0.3 * tex);
			vec3 albedo = vec3(0.21, 0.215, 0.225) * mix(1.0, 0.65, smoothstep(80.0, 300.0, r0));
			vec3 col = albedo * (ambient(nrm, shade) + sunlit(nrm, shade));
			float a = 1.0 - exp(-dens * dt);
			if (tr > 0.98 && a > 0.02) {
				t_first = t;
			}
			acc += tr * a * col;
			tr *= 1.0 - a;
		}
		t += dt;
	}
	return vec4(acc, 1.0 - tr);
}

// ---- the wall cloud ---------------------------------------------------------------
float wall(vec3 p, out float under, out float wall_tex) {
	vec2 q = p.xz - bend.xy;
	float dq = length(q);
	float rr = dq / wall_r;
	vec2 qr = rot(q, -0.03 * t_fx);
	// Smooth noise only: a cell noise here read as a tree's crown.
	float n1 = texture(noise_tex, vec3(qr / (wall_r * 1.3), 0.21 + p.y / 3000.0)).r;
	under = 0.0;
	wall_tex = 0.5;
	// Out of reach of the lowest the underside gets, or past the edge: empty (one fetch).
	float bell = min(r1 * 1.1, h_top * 0.14);
	if (p.y < wall_bot - bell - 120.0 || rr + 0.6 * (n1 - 0.5) > 1.0) {
		return 0.0;
	}
	vec4 nn = texture(noise_tex, vec3(qr / (wall_r * 0.17), 0.63 + p.y / 500.0));
	float n2 = nn.r;
	float n3 = nn.g;
	float n = n1 * 0.55 + n2 * 0.3 + n3 * 0.15;
	wall_tex = n2 * 0.4 + n3 * 0.6;
	// A lowered, lumpy underside under the storm's base, lowest round the funnel; its top and edge
	// fade into the base (the sky draws the base itself). A bell where the funnel hangs from it.
	float bot = wall_bot + (wall_top - wall_bot) * 0.3 * smoothstep(0.2, 1.0, rr + 0.4 * (n1 - 0.5));
	bot -= bell * exp(-pow(dq / max(r1 * 2.4, 1.0), 2.0));
	bot -= (n - 0.5) * 120.0;
	under = p.y - bot;
	float k = smoothstep(bot - 20.0, bot + 35.0, p.y) * exp(-max(p.y - bot, 0.0) / 170.0);
	// Ragged scud hanging under it.
	float scud = smoothstep(0.62, 0.8, n2 * 0.5 + n3 * 0.5) * smoothstep(bot - 180.0, bot - 30.0, p.y) * (1.0 - smoothstep(0.3, 0.8, rr));
	k = max(k, scud * 0.4);
	k *= 1.0 - smoothstep(0.2, 1.0, rr + 0.6 * (n1 - 0.5));
	return k * wall_amt * 0.011;
}

// Returns (own colour, alpha) for blend_mix such that the result is own + what is behind x (its
// darkening + what passes through): the cloud's upper part darkens the sky behind it without
// reading the screen (a screen copy costs ~0.8 ms at 1080p).
vec4 march_wall(vec3 ro, vec3 rd, float t0, float t1, float dith, out float t_first) {
	vec3 acc = vec3(0.0);
	float bgw = 0.0;
	float tr = 1.0;
	int n = clamp(int((t1 - t0) / 35.0), 4, int(16.0 * quality));
	float dt = (t1 - t0) / float(n);
	float t = t0 + dt * dith;
	t_first = t1;
	for (int i = 0; i < 48; i++) {
		if (i >= n || tr < 0.01) {
			break;
		}
		vec3 p = ro + rd * t;
		float under;
		float wall_tex;
		float dens = wall(p, under, wall_tex);
		if (dens > 0.0) {
			float rr = length(p.xz - bend.xy) / wall_r;
			// Lit from below and the sides: dark, darkest inside.
			float shade = mix(0.45, 0.2, clamp(under / 80.0, 0.0, 1.0)) * (0.55 + 0.9 * wall_tex);
			vec3 col = vec3(0.42, 0.43, 0.46) * (ambient(vec3(0.0, -1.0, 0.0), shade) + sunlit(vec3(0.0, -0.3, 0.0), shade * 0.2));
			col = mix(col, haze_col, 1.0 - exp(-haze_density * t * exp(-max(p.y, 0.0) / 1200.0)));
			float m = smoothstep(30.0, 220.0, under);
			float g = mix(0.2 + 0.35 * wall_tex, 1.0, smoothstep(120.0, 520.0, under) * smoothstep(0.1, 0.9, rr));
			float a = 1.0 - exp(-dens * dt);
			if (tr > 0.98 && a > 0.02) {
				t_first = t;
			}
			acc += tr * a * (1.0 - m) * col;
			bgw += tr * a * m * g;
			tr *= 1.0 - a;
		}
		t += dt;
	}
	float alpha = 1.0 - tr - bgw;
	return vec4(acc / max(alpha, 1e-4) * alpha, alpha);
}

// ---- the debris and dust cloud -----------------------------------------------------
float debris(vec3 p, out float core) {
	vec2 c = axis_at(0.0);
	vec2 q = p.xz - c;
	float d = length(q);
	float hh = p.y / deb_h;
	// Faster round the middle, and turning slower higher up.
	float sw = spin * (0.5 + 1.2 * exp(-d / max(r0 * 2.0, 1.0)));
	vec2 qr = rot(q, -sw * t_fx + hh * 0.8);
	core = 0.0;
	// Wider as it rises; the top all lumps.
	float rad = deb_r * (0.5 + 0.55 * clamp(hh, 0.0, 1.3));
	float rr = d / rad;
	if (rr > 1.3 || hh > 1.5 || hh < -0.02) {
		return 0.0;
	}
	vec4 na = texture(noise_tex, vec3(qr / (deb_r * 1.8), 0.4 + p.y / (deb_h * 2.5) - t_fx * 0.01));
	vec4 nb = texture(noise_tex, vec3(qr / (deb_r * 0.4), 0.1 + p.y / (deb_h * 0.5)));
	float n1 = na.r;
	float n2 = nb.g;
	float n3 = nb.r;
	float n = n1 * 0.5 + n2 * 0.35 + n3 * 0.15;
	float body = 1.0 - smoothstep(0.35, 1.0, rr + 0.5 * (n - 0.5));
	body *= 1.0 - smoothstep(0.45, 1.0, hh + 0.6 * (n - 0.5));
	body *= 1.0 - smoothstep(1.1, 1.5, hh);
	body *= smoothstep(-0.02, 0.05, hh);
	core = exp(-d / max(r0 * 1.4, 2.0)) * (1.0 - clamp(hh, 0.0, 1.0));
	float k = body * smoothstep(0.32, 0.72, n + 0.18 * (1.0 - hh));
	return k * deb_amt * 8.0 / deb_r;
}

vec4 march_debris(vec3 ro, vec3 rd, float t0, float t1, float dith, out float t_first) {
	vec3 acc = vec3(0.0);
	float tr = 1.0;
	int n = clamp(int((t1 - t0) / (deb_r * 0.06)), 4, int(11.0 * quality));
	float dt = (t1 - t0) / float(n);
	float t = t0 + dt * dith;
	t_first = t1;
	for (int i = 0; i < 40; i++) {
		if (i >= n || tr < 0.01) {
			break;
		}
		vec3 p = ro + rd * t;
		float core;
		float dens = debris(p, core);
		if (dens > 0.0) {
			float hh = clamp(p.y / deb_h, 0.0, 1.0);
			float shade = mix(0.5, 0.8, hh);
			vec3 albedo = mix(vec3(0.33, 0.30, 0.27), vec3(0.17, 0.16, 0.15), core);
			vec3 col = albedo * (ambient(normalize(vec3(rd.x, 0.6, rd.z) * -1.0 + vec3(0.0, 1.2, 0.0)), shade) + sunlit(vec3(0.0, 1.0, 0.0), shade * 0.6));
			float a = 1.0 - exp(-dens * dt);
			if (tr > 0.98 && a > 0.02) {
				t_first = t;
			}
			acc += tr * a * col;
			tr *= 1.0 - a;
		}
		t += dt;
	}
	return vec4(acc, 1.0 - tr);
}

void fragment() {
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 rd = normalize(wp - cam);
	vec3 ro = cam - org;
	// The box.
	vec3 inv = 1.0 / (rd + vec3(1e-7));
	vec3 ta = (bmin - ro) * inv;
	vec3 tb = (bmax - ro) * inv;
	vec3 tmn = min(ta, tb);
	vec3 tmx = max(ta, tb);
	float t0 = max(max(max(tmn.x, tmn.y), tmn.z), 0.0);
	float t1 = min(min(tmx.x, tmx.y), tmx.z);
	// The wall and the debris are round: clip to their cylinder.
	if (part != 0) {
		vec2 cc = part == 1 ? bend.xy : axis_at(0.0);
		float cr = part == 1 ? wall_r : deb_r * 1.35;
		vec2 o2 = ro.xz - cc;
		vec2 d2 = rd.xz;
		float a = dot(d2, d2);
		float b = dot(o2, d2);
		float c = dot(o2, o2) - cr * cr;
		float disc = b * b - a * c;
		if (disc <= 0.0 || a < 1e-8) {
			discard;
		}
		float sq = sqrt(disc);
		t0 = max(t0, (-b - sq) / a);
		t1 = min(t1, (-b + sq) / a);
	}
	// What stands in front.
	float dz = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, dz, 1.0);
	float scene = dz <= 0.0 ? 1e9 : length(v.xyz / v.w);
	t1 = min(t1, scene);
	if (t1 <= t0) {
		discard;
	}
	float dith = ign(FRAGCOORD.xy);
	vec4 r;
	float tf;
	if (part == 0) {
		r = march_funnel(ro, rd, t0, t1, dith, tf);
	} else if (part == 1) {
		r = march_wall(ro, rd, t0, t1, dith, tf);
	} else {
		r = march_debris(ro, rd, t0, t1, dith, tf);
	}
	if (r.a < 0.003) {
		discard;
	}
	vec3 col = r.rgb / r.a * exposure;
	if (part != 1) {
		// Haze thins with height (the sky draws the base behind with its own). The wall's is per sample.
		vec3 ph = ro + rd * tf;
		float hz = 1.0 - exp(-haze_density * tf * exp(-max(ph.y, 0.0) / 1200.0));
		col = mix(col, haze_col, hz);
	}
	ALBEDO = col;
	ALPHA = r.a;
}
