shader_type spatial;
// A tornado you can see (F-048 slice 6b): the condensation funnel, the lowered wall cloud above it and
// the debris and dust cloud at the ground, each drawn inside its own box (`part` picks which). The
// box's BACK faces are drawn with the depth test off, and every ray stops at the depth buffer, so a
// hill in front of the funnel hides it and the debris cloud sinks softly into the ground.
//   funnel   a dense volume marched from its surface inward (bands that wind round it)
//   wall     the cloud's UNDERSIDE as a height field (lobes, hanging scud, a ragged rim): the first
//            hit of the ray, found in a few steps, shaded as a surface. One noise fetch a step.
//   debris   a thin dust volume with spiral sheets (TornadoView adds whirling bits as a MultiMesh)
// Look only: nothing reads it. TornadoLook says the shapes; TornadoVfx sets the uniforms.
// Its own haze, not the engine's fog: the engine fogs the box face, not the cloud. The haze is
// capped (`haze_cap`): a tornado a few km off stays a dark column in the murk.
// Seen from above, everything turns counter-clockwise (the angle atan(z, x) falls with time).
render_mode unshaded, blend_mix, cull_front, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;

global uniform vec4 water_sky_zenith;   // rgb the sky overhead (linear), a daylight
global uniform vec4 water_sky_horizon;  // rgb the haze, a rain

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler3D noise_tex : filter_linear, repeat_enable;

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
uniform float haze_cap = 0.62;
uniform float exposure = 1.0;


// How dark each part is against the light of the sky round it (albedo-like; estimates).
const vec3 FUNNEL_ALB = vec3(0.20, 0.21, 0.23);
const vec3 WALL_ALB = vec3(0.40, 0.41, 0.445);
const vec3 DUST_ALB = vec3(0.40, 0.34, 0.27);
const vec3 DUST_CORE_ALB = vec3(0.15, 0.135, 0.12);
const float WALL_SPIN = 0.03;    // rad / s the wall cloud turns
const float WALL_LOBE_AMP = 30.0;
const float WALL_BULK_AMP = 100.0;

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
	return r * mix(mix(0.5, 0.12, smoothstep(0.0, 0.05, tip)), 1.0, smoothstep(tip, tip + span, h));
}

vec2 rot(vec2 v, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * v.x - s * v.y, s * v.x + c * v.y);
}

// Sky light a surface facing n gets, under the storm. `side_k`: how much brighter the side toward
// the sun's part of the sky is.
vec3 ambient(vec3 n, float shade, float side_k) {
	vec3 zen = water_sky_zenith.rgb;
	vec3 hz = water_sky_horizon.rgb;
	vec3 ground = hz * 0.28;
	float up = n.y * 0.5 + 0.5;
	vec3 a = mix(mix(ground, hz, 0.62), mix(hz, zen, 0.4), up) * shade;
	vec2 sxz = normalize(sun_dir.xz + vec2(1e-4, 0.0));
	float side = 1.0 - 0.14 * side_k + side_k * dot(normalize(n.xz + vec2(1e-5)), sxz) * (1.0 - abs(n.y));
	a = mix(vec3(dot(a, vec3(0.2126, 0.7152, 0.0722))), a, 0.45);
	return a * side;
}

vec3 sunlit(vec3 n, float shade) {
	float d = max(dot(n, sun_dir) * 0.6 + 0.4, 0.0);
	return sun_col * sun_vis * d * shade;
}

// ---- the funnel -----------------------------------------------------------------
// Density (per metre) at p; n the outward normal, rr its radius there, tex the bands (0..1).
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
	// Bands that wind round the funnel and turn with it: slow lumps in its outline, and close
	// rings (a shallow helix) on its skin.
	float ang = atan(q.y, q.x);
	float u = (ang + spin * t_fx) / 6.2831853;
	vec2 nb = texture(noise_tex, vec3(u, p.y / (r * 1.5 + 22.0) + u * 2.0, 0.71)).rg;
	float lump = 0.5 + 0.3 * sin(u * 12.566371 + h * 9.0) + 0.2 * sin(u * 18.849556 - h * 23.0 + 1.7);
	tex = clamp(0.5 + 1.5 * (nb.r - 0.5) + 0.7 * (nb.g - 0.5), 0.0, 1.0);
	// Rougher where it widens into the cloud; a smooth tube lower down.
	float rough = mix(0.6, 1.5, smoothstep(0.55, 1.0, h));
	float edge = d + r * rough * (0.13 * (lump - 0.5) + 0.10 * (nb.g - 0.55) + 0.05 * (tex - 0.5));
	float k = smoothstep(r, r * 0.9, edge);
	// The bottom thins into the debris; the top melts into the wall cloud.
	k *= mix(0.4, 1.0, smoothstep(tip, tip + 0.07, h)) * (1.0 - smoothstep(0.8, 0.9, h));
	n = normalize(n + vec3(0.0, (tex - 0.5) * 0.5, 0.0));
	return k * funnel_amt * 14.0 / max(r, 2.0);
}

vec4 march_funnel(vec3 ro, vec3 rd, float t0, float t1, float dith, out float t_first) {
	vec3 acc = vec3(0.0);
	float tr = 1.0;
	float t = t0;
	t_first = t1;
	int n_max = int(26.0 * quality);
	for (int i = 0; i < 72; i++) {
		if (i >= n_max || t > t1 || tr < 0.04) {
			break;
		}
		vec3 p = ro + rd * t;
		vec2 c = axis_at(p.y);
		float r = rad_at(p.y);
		float r_eff = max(r, t * min_px_r);
		float d = length(p.xz - c);
		float sdf = d - r_eff * 1.14;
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
			dens = max(dens, smoothstep(r_eff, r_eff * 0.4, d) * funnel_amt * 5.0 / r_eff * (rr / r_eff) * 1.6);
		}
		float dt = max(r_eff * 0.2, 0.3) * (0.6 + 0.8 * dith);
		if (dens > 0.0) {
			float h = clamp(p.y / h_top, 0.0, 1.0);
			// Darker up under the wall cloud and toward its far side; the bands in the condensation.
			float bands = 0.76 + 0.48 * smoothstep(0.2, 0.8, tex);
			float shade = mix(1.0, 0.7, smoothstep(0.45, 1.0, h)) * bands;
			vec3 albedo = FUNNEL_ALB * mix(1.0, 0.6, smoothstep(80.0, 300.0, r0));
			vec3 col = albedo * (ambient(nrm, shade, 0.55) + sunlit(nrm, shade));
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
// The height (m over org) of the cloud's underside over p.xz. nz the noise there (r bulk, g
// billows), e how far out toward the rim (0 the middle, 1 the rim; ragged).
float wall_h(vec3 p, vec2 cs, out vec2 nz, out float e) {
	vec2 q = p.xz - bend.xy;
	float dq = length(q);
	vec2 qr = vec2(cs.x * q.x - cs.y * q.y, cs.y * q.x + cs.x * q.y);
	float lobe = clamp(wall_r * 0.45, 650.0, 1200.0);
	nz = texture(noise_tex, vec3(qr / lobe, 0.37 + t_fx * 0.0012)).rg;
	float ang = atan(qr.y, qr.x);
	float rg = clamp(0.5 + 0.22 * sin(ang * 3.0 + 1.3) + 0.16 * sin(ang * 7.0 + 4.1) + 0.1 * sin(ang * 13.0 + 0.7)
		+ 1.1 * (nz.r - 0.5), 0.0, 1.0);
	e = (dq / wall_r) / (0.74 + 0.26 * rg);
	// Lowest round the funnel (a bell it hangs from), a little higher toward the rim; billows and
	// tatters hang under it; at the rim it climbs steeply into the storm's base.
	float bell = min(r1 * 1.1, h_top * 0.14);
	float b = wall_bot + (wall_top - wall_bot) * 0.25 * smoothstep(0.3, 1.0, e);
	b -= bell * exp(-pow(dq / max(r1 * 2.4, 1.0), 2.0));
	float hang = 1.0 - 0.5 * smoothstep(0.45, 1.0, e);
	b -= ((smoothstep(0.2, 0.85, nz.g) - 0.5) * WALL_LOBE_AMP + (nz.r - 0.5) * WALL_BULK_AMP) * hang;
	// Scud: tatters that hang lower still.
	b -= 70.0 * smoothstep(0.55, 0.85, nz.r) * hang;
	float rim = smoothstep(0.7, 1.0, e);
	return b + 260.0 * rim * rim;
}

vec4 march_wall(vec3 ro, vec3 rd, float t0, float t1, float dith, out float t_first) {
	t_first = t1;
	vec2 cs = vec2(cos(WALL_SPIN * t_fx), sin(WALL_SPIN * t_fx));
	int n = clamp(int((t1 - t0) / 110.0), 3, int(20.0 * quality));
	float dt = (t1 - t0) / float(n);
	float ta = t0;
	float tb = -1.0;
	float t = t0 + dt * (0.85 + 0.15 * dith);
	vec2 nz;
	float e;
	vec2 nzt;
	float et;
	float b = 0.0;
	for (int i = 0; i < 24; i++) {
		if (i >= n) {
			break;
		}
		vec3 p = ro + rd * t;
		float bt = wall_h(p, cs, nzt, et);
		if (p.y > bt) {
			tb = t;
			b = bt;
			nz = nzt;
			e = et;
			break;
		}
		ta = t;
		t += dt;
	}
	if (tb < 0.0) {
		return vec4(0.0);
	}
	for (int i = 0; i < 3; i++) {
		float tm = 0.5 * (ta + tb);
		vec3 p = ro + rd * tm;
		float bt = wall_h(p, cs, nzt, et);
		if (p.y > bt) {
			tb = tm;
			b = bt;
			nz = nzt;
			e = et;
		} else {
			ta = tm;
		}
	}
	// The last sample inside the cloud stands for the surface.
	vec3 p = ro + rd * tb;
	// The slope toward the brighter side of the sky: faces that look that way are lighter.
	vec2 l2 = normalize(sun_dir.xz + vec2(1e-4, 0.0));
	vec2 nz2;
	float e2;
	float b2 = wall_h(p + vec3(l2.x, 0.0, l2.y) * 45.0, cs, nz2, e2);
	float lit = clamp(0.5 + (b2 - b) / 45.0 * 0.9, 0.0, 1.0);
	vec2 qf = p.xz - bend.xy;
	vec2 qr = vec2(cs.x * qf.x - cs.y * qf.y, cs.y * qf.x + cs.x * qf.y);
	float fine = texture(noise_tex, vec3(qr / 110.0, p.y / 140.0)).r;
	float bell = min(r1 * 1.1, h_top * 0.14);
	// Hanging parts catch the light from the horizon; the creases between billows are darkest.
	float low = clamp((wall_bot + 50.0 - p.y) / (bell + 150.0), 0.0, 1.0);
	float shade = mix(0.032, 0.125, lit) * mix(0.85, 1.8, low) * (0.8 + 0.4 * fine);
	shade *= mix(0.62, 1.0, smoothstep(0.3, 0.6, nz.g));
	vec3 col = WALL_ALB * (ambient(vec3(-l2.x * (lit - 0.5), -1.0, -l2.y * (lit - 0.5)), shade, 0.2)
		+ sunlit(vec3(0.0, -0.3, 0.0), shade * 0.2));
	// The rim frays; the top fades into the storm's base (the sky draws that).
	float a = 1.0 - smoothstep(0.66, 1.0, e + 0.3 * (0.55 - nz.g) + 0.12 * (fine - 0.5));
	a *= 1.0 - smoothstep(bmax.y - 120.0, bmax.y - 10.0, p.y);
	a *= wall_amt;
	t_first = tb;
	return vec4(col * a, a);
}

// ---- the debris and dust cloud -----------------------------------------------------
// Density (per metre): thin dust in spiral sheets that turn with the vortex, thicker near the ground
// and round the funnel's foot. core 0..1 near the foot, sheet 0..1 in a sheet.
float debris(vec3 p, vec2 cs, out float core, out float sheet) {
	vec2 q = p.xz - axis_at(0.0);
	float d = length(q);
	float hh = p.y / deb_h;
	core = 0.0;
	sheet = 0.0;
	// Wider as it rises; the top all lumps.
	float rad = deb_r * (0.55 + 0.5 * clamp(hh, 0.0, 1.3));
	float rr = d / rad;
	if (rr > 1.25 || hh > 1.5 || hh < -0.02) {
		return 0.0;
	}
	// One rigid turn (a turn that grows with the radius would wind the noise up without end).
	vec2 qr = vec2(cs.x * q.x - cs.y * q.y, cs.y * q.x + cs.x * q.y);
	vec2 nn = texture(noise_tex, vec3(qr / (deb_r * 0.6), p.y / (deb_h * 0.8) - t_fx * 0.02)).rg;
	float n = nn.r * 0.55 + nn.g * 0.45;
	float s = sin(2.0 * atan(qr.y, qr.x) - 3.6 * log(max(d, 1.0) / max(r0, 1.0)) - hh * 2.5 + 6.0 * (nn.r - 0.5));
	sheet = smoothstep(-0.25, 0.75, s);
	float body = 1.0 - smoothstep(0.4, 1.0, rr + 0.5 * (n - 0.5));
	body *= 1.0 - smoothstep(0.4, 1.0, hh + 0.7 * (n - 0.5) - 0.2 * sheet);
	body *= smoothstep(-0.02, 0.05, hh) * (1.0 - smoothstep(1.1, 1.5, hh));
	float cq = max(1.0 - d / max(r0 * 4.0, 6.0), 0.0);
	core = cq * cq * cq * (1.0 - clamp(hh, 0.0, 1.0));
	float k = body * (0.10 + 0.90 * sheet * smoothstep(0.3, 0.62, n));
	float lowq = max(1.0 - hh * 0.9, 0.0);
	k *= 0.45 + 1.3 * lowq * lowq * lowq + 2.5 * core;
	return k * deb_amt * 12.0 / deb_r;
}

vec4 march_debris(vec3 ro, vec3 rd, float t0, float t1, float dith, out float t_first) {
	vec3 acc = vec3(0.0);
	float tr = 1.0;
	int n = clamp(int((t1 - t0) / (deb_r * 0.12)), 3, int(5.0 * quality));
	float dt = (t1 - t0) / float(n);
	float t = t0 + dt * dith;
	t_first = t1;
	vec2 cs = vec2(cos(spin * 0.6 * t_fx), sin(spin * 0.6 * t_fx));
	vec3 light = ambient(normalize(vec3(-rd.x * 0.6, 1.2, -rd.z * 0.6)), 1.0, 0.2) + sunlit(vec3(0.0, 1.0, 0.0), 0.6);
	for (int i = 0; i < 32; i++) {
		if (i >= n || tr < 0.06) {
			break;
		}
		vec3 p = ro + rd * t;
		float core;
		float sheet;
		float dens = debris(p, cs, core, sheet);
		if (dens > 0.0) {
			float hh = clamp(p.y / deb_h, 0.0, 1.0);
			// Sheets are lit dust; between them and round the foot it is dark.
			float shade = mix(0.5, 0.9, hh) * mix(0.55, 1.1, sheet);
			vec3 albedo = mix(DUST_ALB, DUST_CORE_ALB, clamp(core * 1.3, 0.0, 1.0));
			vec3 col = albedo * light * shade;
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
	// Haze thins with height (the sky draws the base behind with its own).
	vec3 ph = ro + rd * tf;
	float hz = 1.0 - exp(-haze_density * tf * exp(-max(ph.y, 0.0) / 1200.0));
	col = mix(col, haze_col, min(hz, haze_cap));
	ALBEDO = col;
	ALPHA = r.a;
}
