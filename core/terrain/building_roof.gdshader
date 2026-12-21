shader_type spatial;

// OSM building roofs: procedural staggered shingle courses on pitched faces,
// membrane/gravel on flat ones. Mesh contract (BuildingBuilder): UV.x =
// metres along the eave (course direction), UV.y = true metres up the slope,
// so courses stay level and square on gables/hips/skillions; COLOR.rgb =
// per-building roof tint, COLOR.a = roof material in quarters: 0 flat
// membrane, 0.25 fascia board (COLOR.rgb = the trim colour, never the photo),
// 0.5 clay barrel tile, 0.75 standing-seam metal, 1 asphalt shingle (old
// meshes carry only 0 and 1, which read as before); UV2 = geo-registered
// plan position over the central ortho square (0..1 inside the patch — see
// BuildingBuilder.ORTHO_HALF_EXTENT_M) for sampling the real aerial photo;
// CUSTOM0 = (the house's seed, metres above its base, its eave height, its
// walls' RuinModel.Mat), CUSTOM1 = its own ruin record, only where one is.
render_mode cull_disabled, diffuse_lambert, specular_schlick_ggx;

uniform float course_height_m : hint_range(0.10, 0.40) = 0.18;
uniform float tab_width_m : hint_range(0.15, 0.60) = 0.30;
uniform float course_shadow : hint_range(0.0, 1.0) = 0.50;
uniform float tab_jitter : hint_range(0.0, 0.30) = 0.09;
uniform float roof_roughness : hint_range(0.3, 1.0) = 0.90;
// Age (look pass 2026-12): shingles that differ, dark algae streaks down the slope, lichen and moss
// where the sun is weakest, granules that glint, and the butts as real relief. 0 = the clean roof.
uniform float roof_age : hint_range(0.0, 1.0) = 0.6;
uniform float roof_relief : hint_range(0.0, 2.0) = 1.0;

// Ortho projection: when use_ortho is on, roofs whose UV2 lies inside the patch
// sample the real satellite photo instead of the tinted procedural pattern; the
// procedural shade stays layered on top (ortho_relief) so shingle courses /
// membrane grain still read up close. ortho_uv_scale remaps UV2 when the bound
// texture covers a LARGER square than the hyper patch (detail-drape fallback:
// scale = hyper_half / detail_half).
uniform sampler2D ortho_tex : source_color, filter_linear_mipmap;
uniform bool use_ortho = false;
uniform float ortho_blend : hint_range(0.0, 1.0) = 1.0;
uniform float ortho_relief : hint_range(0.0, 1.0) = 0.35;
uniform float ortho_uv_scale = 1.0;
// (west, east, south, north) of the bound ortho texture; Mercator sample fix.
uniform vec4 ortho_bbox = vec4(-1.0, 1.0, -1.0, 1.0);
uniform bool correct_ortho_mercator = false;
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float snow_depth_m = 0.0;
uniform vec3 snow_color : source_color = vec3(0.90, 0.93, 0.98);

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"
global uniform float veg_sky_fill;
uniform float sky_fill_gain : hint_range(0.0, 3.0) = 1.0;

// Ruins (F-045). With nothing ruined rl_d.w is 0 and every block below is one skipped branch.
#include "res://core/ruins/ruin_look.gdshaderinc"
varying flat vec4 rl_a;
varying flat vec4 rl_b;
varying flat vec4 rl_c;
varying flat vec4 rl_d;
varying flat vec4 rl_e;
// x = metres above the base, y = metres above the eave
varying vec2 rl_h;

varying vec2 v_geo_uv;
varying vec3 v_world_pos;
varying vec3 v_world_normal;

float hash2(vec2 p) {
	return fract(sin(dot(p, vec2(41.3, 289.1))) * 43758.5453);
}

float _asinh(float x) {
	return log(x + sqrt(x * x + 1.0));
}

// Mercator y relative to the bbox centre (Taylor series of ∫ sec φ dφ). The
// direct asinh(tan(lat)) difference loses ~1–2 m to float32 cancellation and
// stepped the roof photo — see terrain_detail.gdshader, which this mirrors.
float _merc_rel(float d, float sec0, float tan0) {
	return sec0 * d * (1.0 + 0.5 * tan0 * d + (sec0 * sec0 + tan0 * tan0) * d * d / 6.0
		+ tan0 * (5.0 * sec0 * sec0 + tan0 * tan0) * d * d * d / 24.0);
}

vec2 equirect_to_mercator_uv(vec2 uv, vec4 bbox_wesn) {
	float lat_n = radians(clamp(bbox_wesn.w, -85.05112878, 85.05112878));
	float lat_s = radians(clamp(bbox_wesn.z, -85.05112878, 85.05112878));
	float span = lat_s - lat_n;
	float phi0 = 0.5 * (lat_n + lat_s);
	float sec0 = 1.0 / cos(phi0);
	float tan0 = tan(phi0);
	float m_n = _merc_rel(-0.5 * span, sec0, tan0);
	float m_s = _merc_rel(0.5 * span, sec0, tan0);
	float m = _merc_rel(span * (uv.y - 0.5), sec0, tan0);
	float denom = m_n - m_s;
	float v = abs(denom) > 1e-12 ? (m_n - m) / denom : uv.y;
	return vec2(uv.x, v);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash2(i);
	float b = hash2(i + vec2(1.0, 0.0));
	float c = hash2(i + vec2(0.0, 1.0));
	float d = hash2(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

void vertex() {
	v_geo_uv = UV2;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vec4 rl_va;
	vec4 rl_vb;
	vec4 rl_vc;
	vec4 rl_vd;
	vec4 rl_ve;
	rl_channels(CUSTOM1, CUSTOM0.x, int(CUSTOM0.w + 0.5), clamp(int(round(COLOR.a * 4.0)), 0, 4), rl_va, rl_vb, rl_vc, rl_vd, rl_ve);
	rl_a = rl_va;
	rl_b = rl_vb;
	rl_c = rl_vc;
	rl_d = rl_vd;
	rl_e = rl_ve;
	rl_h = vec2(CUSTOM0.y, CUSTOM0.y - CUSTOM0.z);
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}

	int mat = int(round(COLOR.a * 4.0));
	float pitched = step(0.5, COLOR.a);
	// Ruins: where the roof has fallen in it is not drawn; next to a hole the
	// sheathing is gone and the rafters stand bare.
	vec2 rl_fw = vec2(fwidth(UV.x), fwidth(UV.y)) + 1e-4;
	float rl_px = max(rl_fw.x, rl_fw.y);
	float rl_edge = 1.0;
	float rl_rafter = 0.0;
	float rl_under = 0.0;
	if (rl_d.w > 0.5) {
		if (rl_b.z > 0.002) {
			rl_edge = rl_fall_edge(rl_fall(v_world_pos.xz, rl_e.w), rl_b.z);
			if (ruin_look.w > 0.5) {
				if (rl_edge < 0.0) {
					discard;
				}
				if (rl_edge < 0.045 && mat != 1 && pitched > 0.5) {
					float rl_r = abs(fract(UV.x / RLK_RAFTER_M) - 0.5);
					if (rl_r < 0.40 - rl_fw.x * 0.5 && rl_px < 0.25) {
						discard;
					}
					rl_rafter = 1.0;
				}
			}
		}
		rl_under = max(rl_under, step(dot(v_world_normal, CAMERA_POSITION_WORLD - v_world_pos), 0.0));
		if (rl_under > 0.5) {
			// Seen from inside the shell: the underside, in the dark, and nothing more.
			ALBEDO = vec3(0.20, 0.17, 0.14) * RLK_INSIDE
				* (0.7 + 0.6 * rl_hash(vec2(floor(UV.x / RLK_RAFTER_M), rl_e.w * 31.0)));
			ROUGHNESS = 1.0;
			if (dot(NORMAL, VIEW) < 0.0) {
				NORMAL = -NORMAL;
			}
		}
	}
	// (a fragment() may not return: the rest of the body is one branch, not re-indented)
	if (rl_under < 0.5) {
	float metal = 0.0;
	float rough = roof_roughness;

	// Shingle courses: odd courses offset half a tab, per-tab value jitter, a
	// butt shadow along each course's bottom edge and faint tab gaps.
	float band = UV.y / course_height_m;
	float cidx = floor(band);
	float fy = fract(band);
	float aa = fwidth(band) * 1.5 + 1e-4;
	float tab = UV.x / tab_width_m + mod(cidx, 2.0) * 0.5;
	float tidx = floor(tab);
	float fx = fract(tab);

	float jit = (hash2(vec2(tidx, cidx)) - 0.5) * 2.0 * tab_jitter;
	float butt = 1.0 - course_shadow * smoothstep(0.14 + aa, 0.0, fy);
	float gap = 1.0 - 0.3 * course_shadow
		* (smoothstep(0.04, 0.0, fx) + smoothstep(1.0 - 0.04, 1.0, fx));
	float shingle = (1.0 + jit) * butt * gap;

	// Collapse to plain tint before the pattern aliases at distance.
	float det = clamp(fwidth(band) * 2.0, 0.0, 1.0);
	shingle = mix(shingle, 1.0, det);

	// Flat roofs: fine gravel grain + broad weather patches.
	float membrane = (0.92 + 0.16 * vnoise(UV * 6.0))
		* (1.0 + (vnoise(UV * 0.35) - 0.5) * 0.10);

	float shade = mix(membrane, shingle, pitched);
	if (mat == 2) {
		// Clay barrel tile: courses 0.33 m up the slope, barrels 0.24 m
		// across, a dark lap under each course, per-tile colour.
		float tc = UV.y / 0.33;
		float tci = floor(tc);
		float tf = fract(tc);
		float bx = UV.x / 0.24 + mod(tci, 2.0) * 0.5;
		float barrel = 0.78 + 0.32 * sin(fract(bx) * PI);
		float lap = 1.0 - 0.45 * smoothstep(0.16 + fwidth(tc), 0.0, tf);
		float tj = (hash2(vec2(floor(bx), tci)) - 0.5) * 0.25;
		float t_det = clamp(fwidth(tc) * 2.0, 0.0, 1.0);
		shade = mix(barrel * lap * (1.0 + tj), 0.95, t_det);
		rough = 0.8;
	} else if (mat == 3) {
		// Standing-seam metal: a raised seam every 0.45 m, flat pans between.
		float sx = UV.x / 0.45;
		float sf = fract(sx);
		float saa = fwidth(sx) * 1.5 + 1e-4;
		float seam = 1.0 - smoothstep(0.03, 0.03 + saa, min(sf, 1.0 - sf));
		float sdet = clamp(saa * 3.0, 0.0, 1.0);
		shade = mix(1.0 + 0.22 * seam, 1.0, sdet);
		shade *= 0.96 + 0.08 * vnoise(UV * vec2(0.4, 0.15));
		metal = 0.55;
		rough = 0.38;
	} else if (mat == 1) {
		shade = 0.96 + 0.06 * vnoise(UV * 4.0);
		rough = 0.7;
	}
	vec3 base_rgb = COLOR.rgb * shade;
	vec3 clean_rgb = base_rgb;
	float hgt = 0.0;
	float glint = 0.0;
	if (roof_age > 0.001 && mat != 1) {
		vec2 fwu = vec2(fwidth(UV.x), fwidth(UV.y)) + 1e-4;
		float px = max(fwu.x, fwu.y);
		// Bundles of shingles from different pallets, and weathering in broad patches.
		float patch_n = vnoise(UV * vec2(0.22, 0.5) + 7.0) * 0.6 + vnoise(UV * 1.4) * 0.4;
		base_rgb *= 1.0 + (patch_n - 0.5) * 0.36 * roof_age;
		// Broad weathering that holds at any distance: warmer and paler where the sun bakes it.
		float broad_n = vnoise(UV * vec2(0.09, 0.16) + 19.0);
		base_rgb = mix(base_rgb, base_rgb * vec3(1.10, 1.04, 0.94), (broad_n - 0.35) * 0.5 * roof_age);
		if (pitched > 0.5 && mat != 3 && mat != 2) {
			// Single tabs a shade off their neighbours (seen near).
			float tk = 1.0 - smoothstep(0.03, 0.10, px);
			base_rgb *= 1.0 + (hash2(vec2(tidx, cidx) + 31.0) - 0.5) * 0.20 * tk * roof_age;
			// The butt of each course stands proud.
			hgt = 0.006 * (1.0 - smoothstep(0.0, 0.85, fy)) * (1.0 - det);
			// Mineral granules: fine grain and a glint toward the sun.
			float gk = 1.0 - smoothstep(0.002, 0.008, px);
			float gr = hash2(floor(UV * 420.0));
			base_rgb *= 1.0 + (gr - 0.5) * 0.30 * gk;
			glint = step(0.965, gr) * gk;
		}
		// Algae streaks run down from the ridge, most on the slope the sun dries last (north: -Z).
		float north = smoothstep(-0.25, 0.5, -v_world_normal.z);
		float run_n = vnoise(vec2(UV.x * 2.6, 3.0)) * 0.7 + vnoise(vec2(UV.x * 9.0, UV.y * 0.35)) * 0.3;
		float streak = smoothstep(0.5, 0.85, run_n) * (0.35 + 0.65 * north) * pitched;
		base_rgb = mix(base_rgb, base_rgb * vec3(0.55, 0.55, 0.52), streak * 0.6 * roof_age);
		// Lichen spots and moss in the damp: pale green-grey discs, moss along the butts.
		float lk = 1.0 - smoothstep(0.02, 0.07, px);
		vec2 lc = UV * 5.0;
		vec2 li = floor(lc);
		vec2 lf = fract(lc) - 0.5 - (vec2(hash2(li), hash2(li + 9.0)) - 0.5) * 0.5;
		float damp = vnoise(UV * 0.6 + 40.0);
		float spot = (1.0 - smoothstep(0.08, 0.20, length(lf))) * step(0.80 - 0.25 * north, hash2(li + 3.0) * 0.6 + damp * 0.4);
		base_rgb = mix(base_rgb, vec3(0.42, 0.46, 0.36), spot * lk * 0.55 * roof_age);
		float moss = smoothstep(0.62, 0.9, damp) * north * pitched * (1.0 - smoothstep(0.0, 0.4, fy));
		base_rgb = mix(base_rgb, vec3(0.16, 0.24, 0.08), moss * lk * 0.7 * roof_age);
		rough = clamp(rough + (patch_n - 0.5) * 0.12 - glint * 0.5, 0.25, 1.0);
	}

	// What ageing did to the colour, so a roof painted from the aerial photo ages too.
	vec3 age_ratio = clamp(base_rgb / max(clean_rgb, vec3(0.02)), vec3(0.35), vec3(1.6));
	if (use_ortho && mat != 1) {
		// Remap the hyper-patch geo UV into the bound texture's square, inset
		// slightly so compressed-mip edge bleed from neighbouring ground pixels
		// never lands on a roof.
		vec2 ouv = (v_geo_uv - 0.5) * ortho_uv_scale + 0.5;
		if (all(greaterThan(ouv, vec2(0.005))) && all(lessThan(ouv, vec2(0.995)))) {
			vec2 suv = correct_ortho_mercator ? equirect_to_mercator_uv(ouv, ortho_bbox) : ouv;
			vec3 photo = texture(ortho_tex, suv).rgb
				* mix(1.0, shade, ortho_relief);
			base_rgb = mix(base_rgb, photo * age_ratio, ortho_blend);
		}
	}

	// Ruins, after the photo is laid on, so a roof painted from the air ages too.
	if (rl_d.w > 0.5) {
		float rl_bare;
		float rl_ro;
		float rl_li;
		float rl_no = smoothstep(-0.25, 0.5, -v_world_normal.z);
		base_rgb = rl_roof(base_rgb, UV, v_world_pos.xz, rl_h.y, rl_edge, rl_px, mat, pitched, rl_no,
			rl_a, rl_b, rl_c, rl_e, rl_bare, rl_ro, rl_li);
		if (rl_rafter > 0.5) {
			base_rgb = vec3(0.16, 0.13, 0.10) * (0.7 + 0.6 * rl_hash(vec2(floor(UV.x / RLK_RAFTER_M), rl_e.w * 31.0)));
		}
		// Roughness also feeds the depth pass, which runs on every layer of a street:
		// it comes off the flat channels, never off the look's noise.
		rough = mix(rough, 0.97, clamp(rl_a.x * 0.7 + rl_a.z * 0.4, 0.0, 1.0));
		metal *= 1.0 - clamp(rl_ro + rl_a.x * 0.8, 0.0, 1.0);
		if (rl_under > 0.5) {
			// Seen from inside the shell: the underside, in the dark.
			base_rgb = vec3(0.20, 0.17, 0.14) * RLK_INSIDE * (0.6 + 0.8 * rl_luma(base_rgb));
			if (dot(NORMAL, VIEW) < 0.0) {
				NORMAL = -NORMAL;
			}
		}
	}

	if (roof_relief > 0.001 && hgt != 0.0) {
		// Bump from screen derivatives of the height (Mikkelsen 2010).
		float hh = hgt * roof_relief;
		vec3 dpx = dFdx(VERTEX);
		vec3 dpy = dFdy(VERTEX);
		vec3 r1 = cross(dpy, NORMAL);
		vec3 r2 = cross(NORMAL, dpx);
		float det_b = dot(dpx, r1);
		vec3 bn = abs(det_b) * NORMAL - sign(det_b) * (dFdx(hh) * r1 + dFdy(hh) * r2);
		if (dot(bn, bn) > 1e-20) {
			NORMAL = normalize(mix(NORMAL, normalize(bn), 0.85));
		}
	}
	ALBEDO = base_rgb;
	ROUGHNESS = rough;
	// F-048 1b: a previewed blizzard's snow cover (look only; 0 = the real cover).
	float wxl_sa = wxl_snow_amount(snow_amount);
	float wxl_sd = wxl_snow_depth(snow_depth_m);
	// F-051: this height's snow, and the slope's (as before with no snow bands).
	snm_local(v_world_pos, v_world_normal, wxl_sa, wxl_sd);
	if (wxl_sa > 0.001 || wxl_sd > 0.001) {
		float depth_t = clamp(wxl_sd / 1.5, 0.0, 1.0);
		float up = clamp(v_world_normal.y, 0.0, 1.0);
		// Flat roofs load deepest; pitched still hold snow on the upward face.
		float hold = smoothstep(0.20, 0.88, up) * mix(1.0, 0.55, pitched);
		float cov = clamp(wxl_sa * 0.45 + depth_t * 0.85, 0.0, 1.0) * hold;
		ALBEDO = mix(ALBEDO, mix(snow_color, vec3(0.97, 0.99, 1.0), depth_t * 0.4), cov);
		ROUGHNESS = mix(ROUGHNESS, 0.9, cov);
	}
	// F-048 1b: hail patches, rime and glaze (look only; nothing at 0).
	float wxl_sp = mat == 3 ? 0.5 : 0.2;
	vec3 wxl_al = ALBEDO;
	float wxl_ro = ROUGHNESS;
	vec3 wxl_em;
	float wxl_cv;
	wxl_surface((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, clamp(v_world_normal.y, 0.0, 1.0), 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), length(VERTEX), 2.0, wxl_al, wxl_ro, wxl_sp, wxl_em, wxl_cv);
	ALBEDO = wxl_al;
	ROUGHNESS = wxl_ro;
	METALLIC = metal;
	SPECULAR = wxl_sp;
	EMISSION += wxl_em;
	// Look pass 2026-12: the sky's own light on faces the sun does not reach (Main's veg_sky_fill, the
	// share of the ambient the player turned off), in the sky's colour. A shaded wall is blue-grey, not black.
	if (veg_sky_fill > 0.0005) {
		vec3 sf_c = water_sky_zenith.rgb;
		float sf_l = max(dot(sf_c, vec3(0.2126, 0.7152, 0.0722)), 0.02);
		vec3 sf_tint = mix(vec3(1.0), clamp(sf_c / sf_l, vec3(0.0), vec3(2.0)), 0.22);
		float sf_up = mix(0.55, 1.0, clamp(v_world_normal.y * 0.5 + 0.5, 0.0, 1.0));
		EMISSION += ALBEDO * sf_tint * (veg_sky_fill * sky_fill_gain * 1.6 * sf_up);
	}
	}  // rl_under
}
