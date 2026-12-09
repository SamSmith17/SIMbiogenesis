shader_type spatial;
// The pyrocumulus cap over a wildfire's smoke column (F-048 slice 8b): a real surface, not a march.
// A grid mesh (UV = angle round the axis, place along the profile from the top down to the foot) is
// shaped in the vertex stage into a rising cauliflower mass with a wide, smooth anvil on top, then
// pushed in and out by the sky's 3D noise (round heads). Opaque: it writes depth, so the smoke
// (wildfire_plume.gdshader, which stops at the depth buffer) wraps its foot and passes in front of
// it, and a ridge in front hides it. Lit here (unshaded to the engine): warm sun on the heads, the
// sky's grey-blue in the shade, dark creases, the anvil's shadow on the mass, the fire's glow from
// below and the moon by night. Its own haze, not the engine's fog. Look only.
// WildfireLook says the shape; WildfirePlumeView sets the uniforms.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled, skip_vertex_transform;

global uniform vec4 water_sky_zenith;   // rgb the sky overhead (linear), a daylight
global uniform vec4 water_sky_horizon;  // rgb the haze, a rain

uniform sampler3D noise_tex : filter_linear, repeat_enable;

uniform vec3 org = vec3(0.0);       // the plume's ground point (world)
uniform vec2 cc = vec2(0.0);        // the cap's middle, metres from org
uniform float h_c = 3000.0;         // the cap's base over the ground
uniform float h_top = 5000.0;
uniform float cap = 1.0;            // 0..1 how much of a cap there is
uniform float cap_r = 2000.0;       // the anvil's radius, metres
uniform float foot_r = 0.4;         // the column's radius at the base, in cap radii
uniform vec2 down = vec2(0.0, 1.0); // the way the wind blows
uniform float t_fx = 0.0;           // cosmetic seconds (still while paused)
uniform vec3 noff = vec3(0.0);      // the fire's own place in the noise
uniform float fine = 1.0;           // 1 = the small heads' relief in the light
uniform float glow = 0.5;           // 0..1 the flames' light from below
uniform float night = 0.0;
// Four lobes on the mass: (direction x, direction z, size, height as a share of the cap).
uniform vec4 turret[4];

uniform vec3 sun_dir = vec3(0.0, 1.0, 0.0);   // toward the sun
uniform vec3 sun_col = vec3(1.0);             // linear, with its energy
uniform float haze_density = 0.00006;
uniform vec3 haze_col = vec3(0.5, 0.55, 0.6);
uniform float haze_cap = 0.62;
uniform float exposure = 1.0;

const float UA = 0.56;     // the share of the profile that is the anvil
const float TILE = 2.1;    // the noise's period, cap radii

varying vec3 v_rel;        // metres from org
varying vec3 v_n;
varying vec3 v_q;          // the noise coordinate
varying vec2 v_k;          // (anvil 0..1, height in cap radii)

float cap_hs() {
	return max(h_top - h_c, 1.0) / cap_r;
}

float anvil_r() {
	return 0.6 + 0.5 * smoothstep(0.35, 1.0, cap);
}

// The profile of revolution, in cap radii: (radius, height over the cap's base); anv 1 on the anvil.
vec2 profile(float u, out float anv) {
	float hs = cap_hs();
	float ra = anvil_r();
	float rv = 0.23 * hs;
	float va = 0.77 * hs;
	float rm = min(0.6, ra * 0.92);
	float aj = PI - asin(rm / ra);
	if (u < UA) {
		float a = u / UA * aj;
		float r = ra * sin(a);
		anv = 1.0;
		// The overshooting top: a low dome over the updraught.
		float dome = a < PI * 0.5 ? 0.09 * hs * exp(-(r * r) / 0.2) : 0.0;
		return vec2(r, va + rv * cos(a) + dome);
	}
	float w = (u - UA) / (1.0 - UA);
	anv = 0.0;
	float vj = va + rv * cos(aj);
	return vec2(mix(rm, foot_r * 0.85, smoothstep(0.45, 1.0, w)) + 0.1 * sin(PI * min(w * 1.25, 1.0)), mix(vj, -0.38, w));
}

// The smooth shape: a point of it in cap radii from the cap's base middle.
vec3 base_pos(float th, float u, out float anv) {
	vec2 pr = profile(u, anv);
	vec2 dir = vec2(cos(th), sin(th));
	float r = pr.x;
	if (anv < 0.5) {
		float hs = cap_hs();
		for (int k = 0; k < 4; k++) {
			vec4 tk = turret[k];
			float dv = (pr.y - tk.w * hs) / 0.3;
			r += 0.62 * tk.z * exp(-(1.0 - dot(dir, normalize(tk.xy))) * 3.5) * exp(-dv * dv);
		}
	}
	vec3 p = vec3(dir.x * r, pr.y, dir.y * r);
	// The anvil is carried a little downwind and is longer that way.
	float al = dot(p.xz, down);
	p.xz += down * (0.12 + max(al, 0.0) * 0.16) * anv;
	return p;
}

vec3 noise_q(vec3 p) {
	return vec3(p.x, p.y - t_fx * 2.0 / cap_r, p.z) / TILE + noff;
}

// The shape with its billows.
vec3 surf(float th, float u, out float anv) {
	float e = 0.012;
	float uu = clamp(u, 0.004, 0.996);
	float a0;
	vec3 p = base_pos(th, uu, anv);
	vec3 pt = base_pos(th + e * 2.0, uu, a0);
	vec3 pu = base_pos(th, uu + e * 0.5, a0);
	vec3 n = cross(pt - p, pu - p);
	float nl = length(n);
	n = nl > 1e-7 ? n / nl : vec3(0.0, 1.0, 0.0);
	float hs = cap_hs();
	float ice = smoothstep(0.55 * hs, 0.75 * hs, p.y);
	vec2 nz = textureLod(noise_tex, noise_q(p), 0.0).rg;
	// Round heads on the mass; the frozen top is smooth, the foot (in the smoke) plain.
	float rough = (1.0 - 0.8 * ice) * smoothstep(0.999, 0.9, uu);
	float n2 = textureLod(noise_tex, noise_q(p) * 2.3 + vec3(0.37), 0.0).g;
	p += n * ((nz.g - 0.5) * 0.44 + (nz.r - 0.5) * 0.16 + (n2 - 0.5) * 0.2) * rough;
	return p;
}

void vertex() {
	float th = UV.x * TAU;
	float u = UV.y;
	float anv;
	vec3 p = surf(th, u, anv);
	float a1;
	vec3 pt = surf(th + 0.02, u, a1);
	vec3 pu = surf(th, min(u + 0.006, 1.0), a1);
	vec3 n = cross(pt - p, pu - p);
	float nl = length(n);
	n = nl > 1e-8 ? n / nl : vec3(0.0, 1.0, 0.0);
	// A forming cap is small.
	float grow = mix(0.25, 1.0, smoothstep(0.0, 0.6, cap));
	vec3 rel = vec3(cc.x, h_c, cc.y) + p * cap_r * grow;
	v_rel = rel;
	v_n = n;
	v_q = noise_q(p);
	v_k = vec2(anv, p.y);
	VERTEX = (VIEW_MATRIX * vec4(org + rel, 1.0)).xyz;
}

vec3 ambient(vec3 n) {
	vec3 zen = water_sky_zenith.rgb;
	vec3 hz = water_sky_horizon.rgb;
	float up = n.y * 0.5 + 0.5;
	return mix(hz * 0.35, mix(hz, zen, 0.45), up);
}

// The air between the eye and the cap (as wildfire_plume.gdshader's).
vec3 aerial(vec3 col, float t, float y0, float y) {
	const float HH = 1400.0;
	float e0 = exp(-max(y0, 0.0) / HH);
	float e1 = exp(-max(y, 0.0) / HH);
	float dy = (max(y, 0.0) - max(y0, 0.0)) / HH;
	float mean = abs(dy) > 0.01 ? (e0 - e1) / dy : e0;
	float hz = 1.0 - exp(-haze_density * t * mean);
	return mix(col, haze_col, min(hz, haze_cap));
}

// How far a ray from o along d runs inside an ellipsoid (centre c, radii r).
float ell_chord(vec3 o, vec3 d, vec3 c, vec3 r) {
	vec3 oo = (o - c) / r;
	vec3 dd = d / r;
	float a = dot(dd, dd);
	float b = dot(oo, dd);
	float disc = b * b - a * (dot(oo, oo) - 1.0);
	if (disc <= 0.0) {
		return 0.0;
	}
	float sq = sqrt(disc);
	return max((-b + sq) / a, 0.0) - max((-b - sq) / a, 0.0);
}

void fragment() {
	vec3 cam = CAMERA_POSITION_WORLD - org;
	vec3 rd = normalize(v_rel - cam);
	float dist = length(v_rel - cam);
	vec3 n = normalize(v_n);
	float hs = cap_hs();
	float ice = smoothstep(0.55 * hs, 0.75 * hs, v_k.y);
	float rough = 1.0 - 0.8 * ice;
	vec2 nz = texture(noise_tex, v_q).rg;
	// The small heads on the big ones: relief in the light only (the outline is the mesh's).
	float g0 = texture(noise_tex, v_q * 5.3 + vec3(0.11)).g;
	float g1 = texture(noise_tex, v_q * 2.3 + vec3(0.37)).g;
	if (fine > 0.5) {
		float e = 0.02;
		vec3 q2 = v_q * 5.3 + vec3(0.11);
		vec3 gr = vec3(texture(noise_tex, q2 + vec3(e, 0.0, 0.0)).g, texture(noise_tex, q2 + vec3(0.0, e, 0.0)).g,
			texture(noise_tex, q2 + vec3(0.0, 0.0, e)).g) - vec3(g0);
		gr -= n * dot(gr, n);
		n = normalize(n - gr * 2.2 * rough);
	}
	// At night the moon stands in for the sun.
	vec3 ldir = sun_dir.y > -0.05 ? sun_dir : normalize(vec3(-sun_dir.x, 0.55, -sun_dir.z));
	// Creases: the noise is high on a head and low between heads; a head toward the sun shades.
	float head = nz.g * 0.5 + g1 * 0.32 + g0 * 0.18;
	float crease = mix(1.0, smoothstep(0.26, 0.6, head), rough);
	float toward = texture(noise_tex, v_q + ldir * 0.05).g * 0.6 + texture(noise_tex, (v_q + ldir * 0.03) * 2.3 + vec3(0.37)).g * 0.4;
	float self_sh = 1.0 - 0.85 * smoothstep(0.02, 0.2, toward - (nz.g * 0.6 + g1 * 0.4)) * rough;
	// The anvil's shadow on the mass under it.
	vec3 pc = (v_rel - vec3(cc.x, h_c, cc.y)) / cap_r;
	float ra = anvil_r();
	float chord = v_k.x < 0.5 ? ell_chord(pc + ldir * 0.05, ldir, vec3(down.x * 0.15, 0.77 * hs, down.y * 0.15), vec3(ra, 0.23 * hs, ra)) : 0.0;
	float tr_sun = self_sh * exp(-chord * 3.5);
	float facing = smoothstep(-0.3, 0.6, dot(n, ldir));
	float direct = facing * tr_sun;
	// Cloud water stained by the smoke it grew from; the foot still carries the smoke itself, the
	// frozen top is paler and greyer.
	vec3 alb = mix(vec3(0.6, 0.47, 0.36), vec3(1.0, 0.96, 0.9), smoothstep(-0.1, 0.3 * hs, v_k.y));
	alb = mix(alb, vec3(0.93, 0.93, 0.95), ice * 0.7);
	float occ = mix(0.22, 1.0, crease);
	vec3 amb = ambient(n) * occ * mix(0.55, 1.0, smoothstep(-0.7, 0.4, n.y));
	// The sun's hue and a brightness that never burns the cream out to white; sunlight that came
	// through the smoke round the plume is warmer than the sun.
	float sun_e = max(max(sun_col.r, sun_col.g), max(sun_col.b, 1e-4));
	vec3 sun_l = sun_col / sun_e * (1.0 - exp(-sun_e * 3.0)) * vec3(1.0, 0.86, 0.62);
	// What the sunlit cloud round a shaded face bounces into it: warm, never black.
	vec3 bounce = sun_l * vec3(1.0, 0.9, 0.75) * 0.1 * (1.0 - direct) * crease;
	vec3 col = alb * (amb * 0.5 + bounce + sun_l * direct * (1.0 + 0.2 * crease));
	// By night: the moon and the sky's own light, and the fire from below.
	col += alb * vec3(0.045, 0.055, 0.08) * (0.35 + 0.65 * direct) * occ * night;
	float under = smoothstep(0.35, -0.7, n.y) * (1.0 - smoothstep(0.0, 0.75 * hs, v_k.y));
	col += alb * vec3(1.0, 0.42, 0.12) * glow * (0.05 + 0.5 * night) * (under * occ + 0.12 * (1.0 - smoothstep(0.0, 0.4 * hs, v_k.y)));
	// A silver edge where a thin crown is seen toward the sun.
	float graze = 1.0 - abs(dot(n, -rd));
	col += sun_l * pow(graze, 3.0) * max(dot(rd, sun_dir), 0.0) * tr_sun * 0.25;
	ALBEDO = aerial(col, dist, cam.y, v_rel.y) * exposure;
}
