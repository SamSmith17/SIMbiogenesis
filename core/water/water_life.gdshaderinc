// Algae and water plants as a property of the water (core/aquatic/AquaticLife
// is the CPU mirror; AquaticRuntime publishes the globals). Included by
// water_look.gdshaderinc, so every inland water surface reads it.
//
//   water_life_tex      RGBA8 map over water_life_rect: R algae, G cover,
//                       B (kind + 8 tint + 16 fixed + 0.5) / 32, A painted.
//   water_life_rect     (x0, z0, 1 / width m, 1 / depth m); z = 0: no map.
//   water_life_still    default for still water (algae, cover, B, on).
//   water_life_flowing  default for rivers and streams.
//   water_life_season   season multipliers (algae, floating, lilies, filamentous).
//
// With every global at zero nothing here changes a pixel: the water is as
// before (algae 0 adds no absorption and leaves body_color, cover 0 draws
// no mat). Every name here starts with wlf_ / WLF_ / water_life_ so it can
// never clash with a uniform of the shader that includes it.

global uniform sampler2D water_life_tex;
global uniform vec4 water_life_rect;
global uniform vec4 water_life_still;
global uniform vec4 water_life_flowing;
global uniform vec4 water_life_season;

// Kinds (AquaticLife.KINDS order).
const int WLF_NONE = 0;
const int WLF_DUCKWEED = 1;
const int WLF_AZOLLA = 2;
const int WLF_LETTUCE = 3;
const int WLF_LILY = 4;
const int WLF_FILAMENT = 5;
const float WLF_KIND_SLOTS = 8.0;
const float WLF_B_SLOTS = 32.0;

// Chlorophyll scale and Carlson 1977 / Poole & Atkins 1929 (AquaticLife).
const float WLF_CHL_MIN = 2.0;
const float WLF_CHL_SPAN = 100.0;
const float WLF_TSI_CHL_A = 9.81;
const float WLF_TSI_CHL_B = 30.6;
const float WLF_TSI_SD_A = 14.41;
const float WLF_TSI_SD_B = 60.0;
const float WLF_POOLE = 1.7;

struct WlLife {
	float algae;  // 0..1, the season applied
	float cover;  // 0..1 share of the surface under the mat, the season applied
	int kind;
	int tint;     // 0 green algae, 1 blue-green (cyanobacteria, spirulina)
};

WlLife wlf_none() {
	WlLife l;
	l.algae = 0.0;
	l.cover = 0.0;
	l.kind = WLF_NONE;
	l.tint = 0;
	return l;
}

// The life at a world point. `flowing` picks the default; `speed_ms` washes
// a floating mat off running water (filamentous algae hold on longer).
WlLife wlf_life_at(vec2 xz, bool flowing, float speed_ms) {
	vec4 d = flowing ? water_life_flowing : water_life_still;
	float da = d.w > 0.5 ? d.x : 0.0;
	float dc = d.w > 0.5 ? d.y : 0.0;
	float b = d.z;
	float painted = 0.0;
	vec4 t = vec4(0.0);
	if (water_life_rect.z > 0.0) {
		vec2 uv = (xz - water_life_rect.xy) * water_life_rect.zw;
		if (uv.x > 0.0 && uv.y > 0.0 && uv.x < 1.0 && uv.y < 1.0) {
			t = textureLod(water_life_tex, uv, 0.0);
			painted = t.a;
			if (painted > 0.5) {
				ivec2 sz = textureSize(water_life_tex, 0);
				b = texelFetch(water_life_tex, ivec2(uv * vec2(sz)), 0).b;
			}
		}
	}
	WlLife l;
	l.algae = mix(da, t.r, painted);
	l.cover = mix(dc, t.g, painted);
	int v = int(floor(clamp(b, 0.0, 0.9999) * WLF_B_SLOTS));
	l.kind = v % 8;
	l.tint = (v / 8) % 2;
	bool fixed_amounts = v >= 16;
	if (!fixed_amounts) {
		l.algae *= water_life_season.x;
		float sk = l.kind == WLF_LILY ? water_life_season.z
			: (l.kind == WLF_FILAMENT ? water_life_season.w : water_life_season.y);
		l.cover *= sk;
	}
	if (flowing) {
		float hold = l.kind == WLF_FILAMENT ? (1.0 - smoothstep(0.4, 1.4, speed_ms))
			: (1.0 - smoothstep(0.06, 0.30, speed_ms));
		l.cover *= hold;
	}
	if (l.kind == WLF_NONE) {
		l.cover = 0.0;
	}
	return l;
}

// --- optics -----------------------------------------------------------------

// Extra attenuation (1/m, r g b) the algae add over the clearest water.
vec3 wlf_algae_absorb(WlLife l) {
	if (l.algae <= 0.0005) {
		return vec3(0.0);
	}
	float chl = WLF_CHL_MIN * pow(WLF_CHL_SPAN, clamp(l.algae, 0.0, 1.0));
	float tsi = WLF_TSI_CHL_A * log(chl) + WLF_TSI_CHL_B;
	float sd = exp((WLF_TSI_SD_B - tsi) / WLF_TSI_SD_A);
	float tsi0 = WLF_TSI_CHL_A * log(WLF_CHL_MIN) + WLF_TSI_CHL_B;
	float sd0 = exp((WLF_TSI_SD_B - tsi0) / WLF_TSI_SD_A);
	float k = max(WLF_POOLE / sd - WLF_POOLE / sd0, 0.0);
	// Chlorophyll absorbs blue and red and passes green; phycocyanin in
	// blue-green algae takes the orange-red too.
	vec3 w = l.tint == 1 ? vec3(1.55, 0.75, 0.85) : vec3(1.35, 0.55, 1.55);
	return k * w;
}

// The water's own back-scatter colour (linear) with algae in it: grey-green
// clear water toward pea green (or turquoise for blue-green algae).
vec3 wlf_body(vec3 base, WlLife l) {
	if (l.algae <= 0.0005) {
		return base;
	}
	vec3 green = l.tint == 1 ? vec3(0.045, 0.19, 0.15) : vec3(0.085, 0.215, 0.035);
	float k = smoothstep(0.0, 0.85, l.algae);
	return mix(base, green * (0.85 + 0.5 * l.algae), k);
}

// --- the floating mat --------------------------------------------------------

// Hash of an integer cell (as wl_cell_hash; repeated so this file stands alone).
float wlf_hash(vec2 c) {
	vec2 w = mod(c, 289.0);
	vec3 p3 = fract(vec3(w.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float wlf_vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = wlf_hash(i);
	float b = wlf_hash(i + vec2(1.0, 0.0));
	float c = wlf_hash(i + vec2(0.0, 1.0));
	float e = wlf_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, e, u.x), u.y);
}

float wlf_keep(float foot, float freq) {
	return 1.0 - smoothstep(0.22, 0.60, foot * freq);
}

// Share of the open sky a floating leaf sees: a pond is ringed by banks and
// trees (an estimate; the full sky made a shaded mat glow).
const float WLF_MAT_SKY = 0.55;

// Where the mat lies: patches tens of metres across that drift slowly with
// the wind, more of it along the banks (`wlf_bank`, metres from the bank; a
// large number when unknown). Returns 0..1 presence; its mean over the water
// is about `cover` (a logistic stand-in for the noise's normal quantile).
float wlf_presence(vec2 xz, float cover, float wlf_bank, float foot) {
	if (cover <= 0.002) {
		return 0.0;
	}
	if (cover >= 0.985) {
		return 1.0;
	}
	vec2 drift = water_wind.xy * 0.05;
	float n = 0.55 * wlf_vnoise((xz + drift) * 0.045)
		+ 0.30 * wlf_vnoise((xz + drift) * 0.13 + 3.7);
	float fine_k = wlf_keep(foot, 0.6);
	n += 0.15 * mix(0.5, wlf_vnoise(xz * 0.6 + 9.1), fine_k);
	// Shallow water by the bank holds more (wind piles duckweed there, lilies
	// root there).
	n += 0.14 * (1.0 - smoothstep(0.0, 10.0, wlf_bank)) - 0.05;
	float sd = 0.15;
	float th = 0.5 + sd * log((1.0 - cover) / cover) / 1.702;
	float edge = mix(0.012, 0.05, smoothstep(0.0, 2.0, foot));
	return smoothstep(th - edge, th + edge, n);
}

struct WlMat {
	vec3 albedo;
	float alpha;
	vec2 slope;      // its own surface relief
	float roughness;
	float specular;
};

// One kind's look inside the presence mask. `season_y` reddens azolla as
// it gets cold; `t` the water clock.
WlMat wlf_mat(vec2 xz, float foot, WlLife l, float presence) {
	WlMat m;
	m.albedo = vec3(0.0);
	m.alpha = 0.0;
	m.slope = vec2(0.0);
	m.roughness = 0.6;
	m.specular = 0.25;
	if (presence <= 0.001 || l.kind == WLF_NONE) {
		return m;
	}
	float mottle = wlf_vnoise(xz * 0.8) * 0.6 + wlf_vnoise(xz * 3.1 + 5.0) * 0.4;
	if (l.kind == WLF_DUCKWEED) {
		// Fronds 2-4 mm: a lime carpet; up close a net of tiny ovals.
		vec3 lime = vec3(0.23, 0.42, 0.035);
		vec3 deep = vec3(0.12, 0.27, 0.025);
		m.albedo = mix(deep, lime, 0.55 + 0.45 * mottle);
		float kf = wlf_keep(foot, 260.0);
		if (kf > 0.0) {
			vec2 q = xz * 260.0;
			vec2 c = floor(q);
			vec2 f = fract(q) - 0.5 - (vec2(wlf_hash(c), wlf_hash(c + 7.0)) - 0.5) * 0.4;
			float frond = smoothstep(0.52, 0.32, length(f * vec2(1.0, 1.35)));
			m.albedo *= mix(1.0, 0.55 + 0.6 * frond, kf);
		}
		// The ragged edge of the mat breaks into single fronds.
		m.alpha = smoothstep(0.0, 0.35, presence);
		m.roughness = 0.42;
		m.specular = 0.32;
	} else if (l.kind == WLF_AZOLLA) {
		// A dense fern mat: green in warm weather, rust red in the cold.
		float red = clamp((1.0 - water_life_season.y) * 1.1, 0.0, 1.0);
		vec3 green = vec3(0.10, 0.22, 0.045);
		vec3 rust = vec3(0.26, 0.085, 0.04);
		vec3 base = mix(green, rust, red);
		m.albedo = base * (0.7 + 0.6 * mottle);
		float kf = wlf_keep(foot, 60.0);
		if (kf > 0.0) {
			float fine = wlf_vnoise(xz * 60.0) * 0.6 + wlf_vnoise(xz * 140.0 + 2.0) * 0.4;
			m.albedo *= mix(1.0, 0.6 + 0.8 * fine, kf);
			m.slope += (vec2(wlf_vnoise(xz * 60.0 + 1.3), wlf_vnoise(xz * 60.0 + 8.1)) - 0.5) * 0.25 * kf;
		}
		m.alpha = smoothstep(0.0, 0.3, presence);
		m.roughness = 0.75;
		m.specular = 0.15;
	} else if (l.kind == WLF_LETTUCE) {
		// Rosettes 15-25 cm across, pale grey-green, velvety and ridged.
		float kc = wlf_keep(foot, 4.0);
		vec3 pale = vec3(0.20, 0.33, 0.12);
		vec3 core = vec3(0.10, 0.19, 0.06);
		if (kc > 0.0) {
			vec2 q = xz * 4.0;
			vec2 c = floor(q);
			float best = 9.0;
			vec2 bv = vec2(0.0);
			float bh = 0.0;
			for (int j = -1; j <= 1; j++) {
				for (int i = -1; i <= 1; i++) {
					vec2 cc = c + vec2(float(i), float(j));
					float h = wlf_hash(cc);
					vec2 o = cc + 0.5 + (vec2(h, wlf_hash(cc + 3.0)) - 0.5) * 0.7;
					vec2 dv = q - o;
					float dd = length(dv);
					if (dd < best) {
						best = dd;
						bv = dv;
						bh = h;
					}
				}
			}
			float rad = (0.40 + 0.22 * bh) * (0.75 + 0.35 * presence);
			float ang = atan(bv.y, bv.x) + bh * 6.28;
			float leaves = 6.0 + floor(bh * 3.0);
			float lobe = 0.80 + 0.20 * cos(ang * leaves);
			float rr = best / max(rad * lobe, 1e-3);
			float disc = 1.0 - smoothstep(0.85, 1.0, rr);
			float ridge = 0.75 + 0.25 * cos(ang * leaves * 2.0 + rr * 6.0);
			vec3 col = mix(core, pale, smoothstep(0.0, 0.6, rr)) * ridge;
			m.albedo = mix(pale * 0.9, col, kc);
			m.alpha = mix(0.7, disc, kc) * smoothstep(0.0, 0.25, presence);
			m.slope = bv / max(best, 1e-3) * (0.35 * rr * disc) * kc;
		} else {
			m.albedo = pale * 0.85;
			m.alpha = 0.7 * smoothstep(0.0, 0.25, presence);
		}
		m.roughness = 0.85;
		m.specular = 0.12;
	} else if (l.kind == WLF_LILY) {
		// Round pads 20-34 cm, a V notch to the stem, waxy and dark green;
		// a few flowers in high summer.
		float kc = wlf_keep(foot, 2.6);
		vec3 pad = vec3(0.05, 0.13, 0.03);
		vec3 rim = vec3(0.09, 0.19, 0.04);
		if (kc > 0.0) {
			float a_best = 0.0;
			vec3 col = pad;
			vec2 sl = vec2(0.0);
			for (int layer = 0; layer < 2; layer++) {
				float fl = float(layer);
				vec2 q = xz * 2.6 + vec2(fl * 17.3, fl * 5.9);
				vec2 c = floor(q);
				for (int j = -1; j <= 1; j++) {
					for (int i = -1; i <= 1; i++) {
						vec2 cc = c + vec2(float(i), float(j));
						float h = wlf_hash(cc + fl * 41.0);
						if (h > 0.55 + 0.45 * presence) {
							continue;
						}
						vec2 o = cc + 0.5 + (vec2(wlf_hash(cc + 11.0), wlf_hash(cc + 23.0)) - 0.5) * 0.8;
						vec2 dv = q - o;
						float rad = 0.27 + 0.18 * wlf_hash(cc + 31.0);
						float dd = length(dv);
						if (dd > rad) {
							continue;
						}
						float notch_a = wlf_hash(cc + 57.0) * 6.2832;
						float ang = atan(dv.y, dv.x) - notch_a;
						ang = abs(mod(ang + 3.14159, 6.28318) - 3.14159);
						if (ang < 0.13 + 0.05 * (dd / rad)) {
							continue;
						}
						float edge = smoothstep(rad, rad - 0.03, dd);
						if (edge > a_best) {
							a_best = edge;
							float veins = 0.9 + 0.1 * cos(atan(dv.y, dv.x) * 22.0);
							col = mix(pad, rim, smoothstep(rad * 0.6, rad, dd)) * veins
								* (0.85 + 0.3 * wlf_hash(cc + 71.0));
							// A flower in high summer on a few pads.
							float fh = wlf_hash(cc + 91.0);
							float bloom = water_life_season.z;
							if (fh < 0.07 * bloom) {
								vec2 fo = dv - vec2(cos(notch_a + 3.0), sin(notch_a + 3.0)) * rad * 0.35;
								float fd = length(fo);
								float petals = 0.75 + 0.25 * cos(atan(fo.y, fo.x) * 9.0);
								if (fd < 0.085 * petals) {
									col = fh < 0.035 * bloom ? vec3(0.85, 0.80, 0.72) : vec3(0.80, 0.30, 0.45);
									col = mix(col, vec3(0.85, 0.65, 0.05), smoothstep(0.03, 0.0, fd));
								}
							}
							// An upturned rim.
							sl = dv / max(dd, 1e-3) * smoothstep(rad * 0.75, rad, dd) * 0.25;
						}
					}
				}
			}
			m.albedo = mix(pad * 0.9, col, kc);
			m.alpha = mix(0.6 * presence, a_best, kc) * smoothstep(0.0, 0.2, presence);
			m.slope = sl * kc;
		} else {
			m.albedo = pad;
			m.alpha = 0.6 * smoothstep(0.0, 0.3, presence);
		}
		m.roughness = 0.28;
		m.specular = 0.45;
	} else {
		// Filamentous algae: yellow-green blanket weed in streaks along the
		// wind, with trapped bubbles.
		float wa = water_wind.w;
		vec2 along = vec2(cos(wa), sin(wa));
		vec2 across = vec2(-along.y, along.x);
		vec2 p = vec2(dot(xz, along) * 0.8, dot(xz, across) * 3.0);
		float s1 = 1.0 - abs(wlf_vnoise(p) * 2.0 - 1.0);
		float s2 = 1.0 - abs(wlf_vnoise(p * 2.7 + 4.0) * 2.0 - 1.0);
		float streak = s1 * 0.6 + s2 * 0.4;
		vec3 weed = vec3(0.22, 0.26, 0.04);
		vec3 dark = vec3(0.09, 0.13, 0.03);
		m.albedo = mix(dark, weed, streak);
		float kb = wlf_keep(foot, 30.0);
		if (kb > 0.0) {
			vec2 q = xz * 30.0;
			vec2 c = floor(q);
			float h = wlf_hash(c);
			if (h < 0.08) {
				float bub = smoothstep(0.32, 0.0, length(fract(q) - 0.5));
				m.albedo = mix(m.albedo, vec3(0.7, 0.75, 0.6), bub * kb * 0.8);
			}
		}
		m.alpha = smoothstep(0.0, 0.5, presence) * (0.55 + 0.4 * streak);
		m.roughness = 0.5;
		m.specular = 0.3;
	}
	return m;
}
