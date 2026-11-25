shader_type spatial;

// The sea (SeaLevelService). Two meshes share this material:
//   - the far plane (ring_mode 0): one flat plane at the tide's level over the
//     whole map, with a hole where the wave ring is;
//   - the wave ring (ring_mode 1, F-005 Phase 2): a dense disc round the
//     camera whose vertices carry the sea state as Gerstner waves (up to 12,
//     from OceanSpectrum), shoaled and limited by the water depth under them.
// Where it may stand is decided by two masks:
//   - inside spill_rect, the reach mask (LakeSpill over the edited ground:
//     water only where a path from the ocean stays under the level, so the
//     town behind a dike or a jetty stays dry);
//   - outside it, the coarse ocean mask (the base grid's own sea, never
//     level-dependent: 235 m cells must not flood lowland 13 km away).
// Wave phases come from the CPU, wrapped (OceanSpectrum.phases), never TIME.
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_lambert, specular_schlick_ggx;

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/terrain/water_spill.gdshaderinc"

uniform vec4 deep_color : source_color = vec4(0.02, 0.09, 0.15, 1.0);
uniform vec4 shallow_color : source_color = vec4(0.10, 0.30, 0.33, 1.0);
uniform vec4 foam_color : source_color = vec4(0.86, 0.90, 0.90, 1.0);
uniform float water_alpha : hint_range(0.4, 1.0) = 0.94;
uniform float wave_speed = 0.35;
uniform float wave_scale = 0.022;
uniform float ripple_strength : hint_range(0.0, 0.6) = 0.16;
uniform float base_roughness : hint_range(0.0, 0.25) = 0.05;
uniform float gloss_roughness : hint_range(0.0, 0.15) = 0.02;
uniform float base_specular : hint_range(0.0, 1.0) = 0.45;
uniform float gloss_specular : hint_range(0.0, 1.0) = 0.9;
// Metres of water column over which the shallow tint fades to deep.
uniform float shallow_depth_m = 3.0;
// Metres of water column at the shoreline that carry foam.
uniform float foam_depth_m = 0.35;
uniform sampler2D depth_tex : hint_depth_texture, filter_linear, repeat_disable;

uniform bool use_coarse = false;
uniform sampler2D coarse_tex : filter_linear, repeat_disable;
uniform vec4 coarse_rect = vec4(0.0, 0.0, 1.0, 1.0);

// --- waves (Phase 2) ---
instance uniform float ring_mode = 0.0;
// The ring's centre (world x, z) and radius; the far plane is cut inside it.
uniform vec2 ring_center = vec2(0.0);
uniform float ring_r = 0.0;
uniform int wave_n = 0;
// Per component: (travel dir x, travel dir z, deep-water k0, amplitude).
uniform vec4 w_a[12];
// Per component: (phase now, steepness Q, ω, unused).
uniform vec4 w_b[12];
// Ground (world Y) under the sea, the reach mask's own samples: water depth
// for dispersion, shoaling and breaking. Off: deep water everywhere.
uniform bool use_ground = false;
uniform sampler2D ground_tex : filter_linear, repeat_disable;
// Ripple time (the wave clock, wrapped on the CPU).
uniform float ripple_time = 0.0;

varying vec3 v_world_pos;
varying vec3 v_wave_n;
varying float v_break;
varying float v_wave;

// Value noise and three octaves of it: irregular foam, never a grid.
// Hash of an integer cell (Dave Hoskins' hash12, sine-free): a corner shared
// by two cells must get the same value from both, and a sin(x)·43758 hash
// does not once the compiler rewrites dot(i + offset): hard-edged cells.
float cell_hash(vec2 c) {
	vec2 w = mod(c, 289.0);
	vec3 p3 = fract(vec3(w.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = cell_hash(i);
	float b = cell_hash(i + vec2(1.0, 0.0));
	float c = cell_hash(i + vec2(0.0, 1.0));
	float d = cell_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float foam_noise(vec2 p0) {
	// Each octave turned a different way, so no cell edges line up.
	vec2 p = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80)) * p0;
	vec2 q = mat2(vec2(0.28, 0.96), vec2(-0.96, 0.28)) * p0;
	vec2 r = mat2(vec2(-0.47, 0.88), vec2(-0.88, -0.47)) * p0;
	float n = 0.5 * vnoise(p) + 0.3 * vnoise(q * 2.13 + 17.3) + 0.2 * vnoise(r * 4.71 - 5.1);
	return smoothstep(0.22, 0.88, n);
}

vec3 wave_normal(vec2 p0, float t) {
	// Turned off the world axes so the pattern never lines up with the grid.
	vec2 p = mat2(vec2(0.825, 0.565), vec2(-0.565, 0.825)) * p0;
	vec2 a = p * wave_scale + vec2(0.021, 0.013) * t;
	vec2 b = p * wave_scale * 2.31 + vec2(-0.017, 0.026) * t;
	vec2 c = p * wave_scale * 5.7 + vec2(0.031, -0.011) * t;
	float dx = (cos(a.x * 6.2831 + a.y * 2.0) + 0.6 * cos(b.x * 6.2831) + 0.3 * cos(c.x * 6.2831)) * ripple_strength;
	float dz = (cos(a.y * 6.2831 + a.x * 1.3) + 0.6 * cos(b.y * 6.2831) + 0.3 * cos(c.y * 6.2831)) * ripple_strength;
	return normalize(vec3(dx, 1.0, dz));
}

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wave_n = vec3(0.0, 1.0, 0.0);
	v_break = 0.0;
	v_wave = 0.0;
	if (ring_mode > 0.5 && wave_n > 0) {
		// Water depth under the vertex (deep where the ground is unknown).
		float h = 200.0;
		if (use_ground) {
			vec2 guv = (wp.xz - spill_rect.xy) * spill_rect.zw;
			if (guv.x >= 0.0 && guv.y >= 0.0 && guv.x <= 1.0 && guv.y <= 1.0) {
				h = max(spill_level - textureLod(ground_tex, guv, 0.0).r, 0.0);
			}
		}
		float dist = length(wp.xz - ring_center);
		float fade = 1.0 - smoothstep(ring_r * 0.55, ring_r * 0.95, dist);
		// Shoaled amplitudes (linear theory, Ks = sqrt(cg0 / cg)) and their sum.
		float amp[12];
		float kk[12];
		float sum_a = 0.0;
		for (int i = 0; i < 12; i++) {
			if (i >= wave_n) { break; }
			float k0 = w_a[i].z;
			float kh0 = min(k0 * h, 20.0);
			// Eckart (1952): k ≈ k0 / sqrt(tanh(k0 h)).
			float k = k0 / sqrt(max(tanh(kh0), 1e-4));
			float kh = min(k * h, 20.0);
			float n = kh > 19.0 ? 0.5 : 0.5 * (1.0 + 2.0 * kh / sinh(2.0 * kh));
			float ks = sqrt(0.5 * k / (n * k0));
			ks = clamp(ks, 0.0, 2.2);
			// The ring's vertices are ~6.5 % of the distance apart (radially);
			// a wave shorter than 4–8 of those would be sampled into facets,
			// so it fades out there and the ripples carry the fine detail.
			float sp = max(0.065 * dist, 0.4);
			float att = smoothstep(4.0 * sp, 8.0 * sp, 6.2831853 / k);
			amp[i] = w_a[i].w * ks * att;
			kk[i] = k;
			sum_a += amp[i];
		}
		// Depth-limited: no wave higher than 0.78 h (McCowan 1894), H ≈ 2 Σa.
		float cap = clamp(0.39 * h / max(sum_a, 1e-4), 0.0, 1.0);
		float scale = cap * fade;
		v_break = smoothstep(0.55, 0.95, 2.0 * sum_a / max(h, 0.05)) * fade * step(0.02, h);
		vec3 disp = vec3(0.0);
		vec3 nrm = vec3(0.0, 1.0, 0.0);
		for (int i = 0; i < 12; i++) {
			if (i >= wave_n) { break; }
			vec2 d = w_a[i].xy;
			float a = amp[i] * scale;
			float k = kk[i];
			float th = k * dot(d, wp.xz) - w_b[i].x;
			float q = w_b[i].y;
			float c = cos(th);
			float s = sin(th);
			disp.x -= q * a * d.x * s;
			disp.z -= q * a * d.y * s;
			disp.y += a * c;
			// Gerstner normal (Tessendorf 2001 / GPU Gems 1 ch. 1).
			nrm.x += d.x * k * a * s;
			nrm.z += d.y * k * a * s;
			nrm.y -= q * k * a * c;
		}
		// The ring is only ever translated, so world and local offsets agree.
		VERTEX += disp;
		wp += disp;
		v_wave_n = normalize(nrm);
		v_wave = disp.y;
	}
	v_world_pos = wp;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	vec2 xz = v_world_pos.xz;
	if (ring_mode < 0.5 && ring_r > 0.0 && length(xz - ring_center) < ring_r) {
		discard;
	}
	if (spill_inside(xz)) {
		if (spill_dry(xz)) {
			discard;
		}
	} else if (use_coarse) {
		vec2 cuv = (xz - coarse_rect.xy) * coarse_rect.zw;
		if (cuv.x < 0.0 || cuv.y < 0.0 || cuv.x > 1.0 || cuv.y > 1.0 || texture(coarse_tex, cuv).r < 0.5) {
			discard;
		}
	}
	float t = ripple_time * wave_speed;
	vec3 rip = wave_normal(xz, t);
	// The ripple pattern is regular: far away it would read as a grid
	// (moiré), so it fades with distance and the waves carry the far sea.
	float cam_d = length(v_world_pos - CAMERA_POSITION_WORLD);
	float rip_k = mix(0.6, 0.12, smoothstep(250.0, 1400.0, cam_d));
	// On the wave ring the swell carries the shape: the ripples are detail.
	if (ring_mode > 0.5 && wave_n > 0) {
		rip_k *= 0.35;
	}
	vec3 n_world = normalize(v_wave_n + vec3(rip.x, 0.0, rip.z) * rip_k);
	NORMAL = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);

	// Water column under this pixel from the depth buffer.
	float raw = texture(depth_tex, SCREEN_UV).r;
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, raw, 1.0);
	vec4 vpos = INV_PROJECTION_MATRIX * ndc;
	vpos.xyz /= vpos.w;
	vec3 behind = (INV_VIEW_MATRIX * vec4(vpos.xyz, 1.0)).xyz;
	float column = max(0.0, v_world_pos.y - behind.y);
	float shallow = 1.0 - smoothstep(0.0, shallow_depth_m, column);
	float foam = 1.0 - smoothstep(0.0, foam_depth_m, column);
	foam *= 0.45 + 0.55 * foam_noise(xz * 0.35 + vec2(0.0, ripple_time * 0.05));
	// Breaking water and wind-blown crests.
	float crest = smoothstep(0.35, 0.95, v_wave) * 0.35;
	// Foam drifts slowly; near the camera it is broken up, far away smoother.
	vec2 fq = xz * 0.22 + vec2(ripple_time * 0.031, -ripple_time * 0.017);
	float streak = foam_noise(fq);
	foam = max(foam, v_break * (0.55 + 0.45 * streak));
	foam = max(foam, crest * streak);

	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 3.5);
	float horizon_fade = smoothstep(0.0, 0.12, ndv);
	vec3 col = mix(deep_color.rgb, shallow_color.rgb, max(shallow * 0.8, fres * 0.35));
	col = mix(col, foam_color.rgb, clamp(foam, 0.0, 1.0) * 0.8);
	ALBEDO = col;
	ROUGHNESS = mix(base_roughness, gloss_roughness, fres) + foam * 0.4;
	SPECULAR = mix(base_specular, gloss_specular, fres) * horizon_fade * (1.0 - foam * 0.7);
	METALLIC = 0.0;
	ALPHA = clamp(water_alpha * mix(1.0, 0.55, shallow * (1.0 - foam)), 0.0, 1.0);
}
