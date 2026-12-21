#ifdef TERRAIN_CUSTOM_AMBIENT
global uniform vec3 terrain_sky_ambient;
#endif
// Look pass 2026-12. The sky's light on ground the sun does not reach, for the share of the ambient the
// player has turned off (Main's veg_sky_fill, the foliage's own fill): shade under trees and the hour
// round sunset stop printing black, and take the sky's blue. 0 = none.
global uniform float veg_sky_fill;
uniform float ground_sky_fill : hint_range(0.0, 3.0) = 1.0;
// Grass is never one colour: lush and dry patches, clumps, and tufts near the eye, where the aerial
// photo is green. 0 = the photo alone.
uniform float ground_veg_detail : hint_range(0.0, 2.0) = 1.0;

uniform sampler2D base_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D detail_tex : source_color, filter_linear_mipmap_anisotropic;
uniform bool use_base = true;
uniform vec3 base_color : source_color = vec3(0.45, 0.42, 0.38);
uniform float extent_ratio = 30.0;
uniform float feather = 0.06;
uniform bool patch_mesh = false;
uniform bool use_detail = false;
uniform bool hide_detail_region = false;
uniform bool hide_centre_region = false;
// "Hyper" ortho: a small central patch at much higher ESRI zoom (the same
// texture that drapes building roofs / berms). Sharpens the core the player
// actually walks. hyper_ratio = this mesh's span / hyper patch span.
uniform sampler2D hyper_tex : source_color, filter_linear_mipmap_anisotropic;
uniform bool use_hyper = false;
uniform float hyper_ratio = 3.0;
uniform float hyper_feather = 0.06;
uniform vec4 hyper_bbox = vec4(-1.0, 1.0, -1.0, 1.0);
uniform bool correct_hyper_mercator = false;
// "Site" patch: the property itself at the best source's NATIVE resolution
// (a regional orthophoto where one exists — ImagerySources — else ESRI z19),
// BC7-compressed. Sharper than hyper, which trades resolution for reach on
// the High/Ultra tiers. Overlaid on top of hyper, under the AI hero patch.
uniform sampler2D site_tex : source_color, filter_linear_mipmap_anisotropic;
uniform bool use_site = false;
uniform float site_ratio = 10.0;
uniform float site_feather = 0.04;
uniform vec4 site_bbox = vec4(-1.0, 1.0, -1.0, 1.0);
uniform bool correct_site_mercator = false;
// "AI hero" patch: an even smaller central square around the map origin whose
// ground has been enhanced by the Gemini image model (beats the ESRI ceiling
// where the player spawns). Overlaid ON TOP of hyper in the same feathered way.
// ai_ratio = this mesh's span / AI patch span.
uniform sampler2D ai_tex : source_color, filter_linear_mipmap_anisotropic;
uniform bool use_ai = false;
uniform float ai_ratio = 100.0;
uniform float ai_feather = 0.08;
uniform vec4 ai_bbox = vec4(-1.0, 1.0, -1.0, 1.0);
uniform bool correct_ai_mercator = false;
// bbox = (west, east, south, north) degrees. z-component unused flags via w.
uniform vec4 base_bbox = vec4(-1.0, 1.0, -1.0, 1.0);
uniform vec4 detail_bbox = vec4(-1.0, 1.0, -1.0, 1.0);
uniform bool correct_base_mercator = false;
uniform bool correct_detail_mercator = false;
// Seasonal ground snow (driven live by TerrainLoader from weather data).
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float snow_depth_m = 0.0; // modelled pack depth — fakes raised surface on flats
uniform vec3 snow_color : source_color = vec3(0.90, 0.93, 0.98);
// Steep terrain sheds snow: below snow_slope_min it stays bare; above
// snow_slope_max it holds fully. Values are world-up dot (1 = flat ground).
uniform float snow_slope_min : hint_range(0.0, 1.0) = 0.45;
uniform float snow_slope_max : hint_range(0.0, 1.0) = 0.80;

// Seasonal leaf litter (veg overhaul Phase 6): where the deciduous canopy shed,
// the ground under it goes brown. `litter_tex` is a coverage mask rasterised
// from the scattered deciduous instances (VegLitterMask), addressed in the same
// centred world-XZ frame the drape uses; extent 0 disables the whole layer, so
// a map with no deciduous forest pays nothing. Strength is pushed live by
// TerrainLoader from the phenology signals — it rises as the canopy empties and
// fades away under snow and at spring leaf-out.
uniform sampler2D litter_tex : source_color, filter_linear, repeat_disable;
uniform float litter_extent_m = 0.0;
uniform float litter_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec3 litter_color : source_color = vec3(0.40, 0.25, 0.11);

// Forest-floor moss (VegFloorMoss, 2026-10-15): a coverage mask fitted to the
// forested rectangle (moss_rect = x0, z0, size m), painted moss-green in
// patches under the trees. strength 0 = off (the default).
// Structure openings (core/earthworks/terrain_hole_mask.gd): the terrain is
// not drawn inside a building's footprint, cut per pixel at the wall line, so
// sunken rooms and basements show the structure's own floor and walls.
uniform sampler2DArray hole_tex : filter_linear, repeat_disable;
uniform int hole_count = 0;
uniform vec4 hole_rects[16];
uniform sampler2D moss_tex : filter_linear, repeat_disable;
uniform vec4 moss_rect = vec4(0.0);
uniform float moss_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec3 moss_color : source_color = vec3(0.22, 0.34, 0.08);

// -----------------------------------------------------------------------------
// Near-field ground detail (foot-level realism).
// The ESRI ortho drape tops out at ~0.25 m/px (z19), so it reads as soft blocks
// when the camera is a metre or two off the ground. Shipping games solve this
// with "material/detail blending": keep the satellite photo for macro colour but
// blend a high-frequency ground detail (albedo grain + a relief NORMAL) into the
// near field, fading out with camera distance. The normal perturbation is the key
// cue — it gives the flat photo real surface relief under the sun/moon.
// This foundation is procedural (asset-free, works offline everywhere). Real
// tiling PBR ground textures can be layered on later via the *_tex stubs below.
uniform bool near_detail_enabled = true;
// Camera-distance fade window (metres): full detail nearer than _start, gone past _end.
uniform float near_detail_start = 4.0;
uniform float near_detail_end = 30.0;
// Repeat length of the coarse grain octave (metres); a finer octave rides on top.
uniform float near_detail_tile_m = 2.5;
// How strongly the procedural relief perturbs the surface normal (0 = flat photo).
uniform float near_detail_bump : hint_range(0.0, 1.0) = 0.55;
// How strongly the albedo grain darkens/lightens the photo colour up close.
uniform float near_detail_albedo : hint_range(0.0, 1.0) = 0.35;
// --- Optional real tiling textures (disabled by default; future upgrade path) ---
uniform bool use_detail_textures = false;
uniform sampler2D detail_albedo_tex : source_color, filter_linear_mipmap, hint_default_white;
uniform sampler2D detail_normal_tex : hint_normal, filter_linear_mipmap;
uniform sampler2D detail_rough_tex : filter_linear_mipmap, hint_default_white;
uniform float detail_tex_tile_m = 2.0;
uniform float detail_tex_normal_strength : hint_range(0.0, 2.0) = 1.0;

#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"
#include "res://core/snow/snow_map.gdshaderinc"
#include "res://core/snow/snow_cover.gdshaderinc"
#include "res://core/wildfire/fire_ground.gdshaderinc"
#include "res://core/terrain/ground_cover.gdshaderinc"
#include "res://core/terrain/forest_floor.gdshaderinc"
#include "res://core/ruins/ruin_ground.gdshaderinc"

varying vec3 v_world_normal;
varying vec3 v_world_pos;

float _asinh(float x) {
	return log(x + sqrt(x * x + 1.0));
}

// --- Cheap value noise / fBm for procedural ground grain ---------------------
float _hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float _vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = _hash12(i);
	float b = _hash12(i + vec2(1.0, 0.0));
	float c = _hash12(i + vec2(0.0, 1.0));
	float d = _hash12(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float _fbm(vec2 p) {
	float s = 0.0;
	float amp = 0.5;
	for (int k = 0; k < 4; k++) {
		s += amp * _vnoise(p);
		p *= 2.0;
		amp *= 0.5;
	}
	return s;
}

// Mercator y of (φ0 + d) minus Mercator y of φ0: the Taylor series of
// ∫ sec φ dφ about φ0 — sec·d + ½·sec·tan·d² + ⅙·sec·(sec²+tan²)·d³ + ¹⁄₂₄·sec·tan·(5sec²+tan²)·d⁴
// — under a millimetre across a whole 120 km drape.
float _merc_rel(float d, float sec0, float tan0) {
	return sec0 * d * (1.0 + 0.5 * tan0 * d + (sec0 * sec0 + tan0 * tan0) * d * d / 6.0
		+ tan0 * (5.0 * sec0 * sec0 + tan0 * tan0) * d * d * d / 24.0);
}

// Equirectangular UV (lon/lat-linear over bbox) → Mercator UV into the drape.
// ⚠ Must be computed RELATIVE to the bbox centre. The direct form,
// asinh(tan(lat)) at each pixel minus at the north edge, subtracts two
// numbers ~0.97 that differ in the 4th decimal over a 1 km patch: float32
// rounding then quantised v into 1–2 m steps, and every hyper / site drape
// rendered as hard-edged 2 m blocks however sharp the photo was (Mount
// Vernon, 2026-10-13). Here every term is a small difference, so v keeps
// full precision; the centre's sec/tan are constants per drape.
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

vec3 sample_drape(sampler2D tex, vec2 equirect_uv, vec4 bbox, bool correct) {
	vec2 suv = correct ? equirect_to_mercator_uv(equirect_uv, bbox) : equirect_uv;
	return texture(tex, suv).rgb;
}

void vertex() {
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	for (int hi = 0; hi < hole_count; hi++) {
		vec4 hr = hole_rects[hi];
		vec2 huv = (v_world_pos.xz - hr.xy) / hr.zw;
		if (huv.x > 0.0 && huv.x < 1.0 && huv.y > 0.0 && huv.y < 1.0
				&& texture(hole_tex, vec3(huv, float(hi))).r > 0.5) {
			discard;
		}
	}
	vec2 uv = UV;
	vec3 col;
	// Taken here, outside every branch (derivatives are undefined inside one).
	float gcv_stripe_px = fwidth(swg_stripe_band(v_world_pos.xz));
	vec2 rg_fw = fwidth(v_world_pos.xz);

	if (patch_mesh) {
		vec2 global_uv = (uv - vec2(0.5)) / extent_ratio + vec2(0.5);
		vec3 base = use_base ? sample_drape(base_tex, global_uv, base_bbox, correct_base_mercator) : base_color;
		vec3 detail = use_detail ? sample_drape(detail_tex, uv, detail_bbox, correct_detail_mercator) : base;
		float edge = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
		float blend = smoothstep(0.0, feather, edge);
		col = use_detail ? mix(base, detail, blend) : base;
		// Overlay the hyper patch (sharpest) in the central hyper square.
		if (use_hyper) {
			vec2 huv = (uv - vec2(0.5)) * hyper_ratio + vec2(0.5);
			if (huv.x > 0.0 && huv.x < 1.0 && huv.y > 0.0 && huv.y < 1.0) {
				vec3 hyper = sample_drape(hyper_tex, huv, hyper_bbox, correct_hyper_mercator);
				float hedge = min(min(huv.x, 1.0 - huv.x), min(huv.y, 1.0 - huv.y));
				col = mix(col, hyper, smoothstep(0.0, hyper_feather, hedge));
			}
		}
		// Native-resolution site patch — layered on top of hyper.
		if (use_site) {
			vec2 suv = (uv - vec2(0.5)) * site_ratio + vec2(0.5);
			if (suv.x > 0.0 && suv.x < 1.0 && suv.y > 0.0 && suv.y < 1.0) {
				vec3 site = sample_drape(site_tex, suv, site_bbox, correct_site_mercator);
				float sedge = min(min(suv.x, 1.0 - suv.x), min(suv.y, 1.0 - suv.y));
				col = mix(col, site, smoothstep(0.0, site_feather, sedge));
			}
		}
		// AI hero patch (sharpest of all) — layered on top of hyper.
		if (use_ai) {
			vec2 auv = (uv - vec2(0.5)) * ai_ratio + vec2(0.5);
			if (auv.x > 0.0 && auv.x < 1.0 && auv.y > 0.0 && auv.y < 1.0) {
				vec3 ai = sample_drape(ai_tex, auv, ai_bbox, correct_ai_mercator);
				float aedge = min(min(auv.x, 1.0 - auv.x), min(auv.y, 1.0 - auv.y));
				col = mix(col, ai, smoothstep(0.0, ai_feather, aedge));
			}
		}
	} else {
		vec2 global_uv = uv;
		vec3 base = use_base ? sample_drape(base_tex, global_uv, base_bbox, correct_base_mercator) : base_color;
		col = base;
		vec2 duv = (uv - vec2(0.5)) * extent_ratio + vec2(0.5);
		float blend = 0.0;
		if (use_detail && duv.x > 0.0 && duv.x < 1.0 && duv.y > 0.0 && duv.y < 1.0) {
			vec3 detail = sample_drape(detail_tex, duv, detail_bbox, correct_detail_mercator);
			float edge = min(min(duv.x, 1.0 - duv.x), min(duv.y, 1.0 - duv.y));
			blend = smoothstep(0.0, feather, edge);
			col = mix(base, detail, blend);
		}
		// Hyper overlay for the coarse mesh (only visible where DetailGround
		// isn't covering the centre; harmless otherwise).
		if (use_hyper) {
			vec2 huv = (uv - vec2(0.5)) * hyper_ratio + vec2(0.5);
			if (huv.x > 0.0 && huv.x < 1.0 && huv.y > 0.0 && huv.y < 1.0) {
				vec3 hyper = sample_drape(hyper_tex, huv, hyper_bbox, correct_hyper_mercator);
				float hedge = min(min(huv.x, 1.0 - huv.x), min(huv.y, 1.0 - huv.y));
				col = mix(col, hyper, smoothstep(0.0, hyper_feather, hedge));
			}
		}
		// Native-resolution site patch — layered on top of hyper.
		if (use_site) {
			vec2 suv = (uv - vec2(0.5)) * site_ratio + vec2(0.5);
			if (suv.x > 0.0 && suv.x < 1.0 && suv.y > 0.0 && suv.y < 1.0) {
				vec3 site = sample_drape(site_tex, suv, site_bbox, correct_site_mercator);
				float sedge = min(min(suv.x, 1.0 - suv.x), min(suv.y, 1.0 - suv.y));
				col = mix(col, site, smoothstep(0.0, site_feather, sedge));
			}
		}
		// AI hero patch (sharpest of all) — layered on top of hyper.
		if (use_ai) {
			vec2 auv = (uv - vec2(0.5)) * ai_ratio + vec2(0.5);
			if (auv.x > 0.0 && auv.x < 1.0 && auv.y > 0.0 && auv.y < 1.0) {
				vec3 ai = sample_drape(ai_tex, auv, ai_bbox, correct_ai_mercator);
				float aedge = min(min(auv.x, 1.0 - auv.x), min(auv.y, 1.0 - auv.y));
				col = mix(col, ai, smoothstep(0.0, ai_feather, aedge));
			}
		}
		// When DetailGround covers the hi-res square, discard coarse fragments there
		// so the two displaced meshes do not z-fight or double-draw the drape.
		if (hide_centre_region || (hide_detail_region && blend > 0.02)) {
			vec2 duv_hide = (uv - vec2(0.5)) * extent_ratio + vec2(0.5);
			if (duv_hide.x > 0.0 && duv_hide.x < 1.0 && duv_hide.y > 0.0 && duv_hide.y < 1.0) {
				float edge_hide = min(min(duv_hide.x, 1.0 - duv_hide.x), min(duv_hide.y, 1.0 - duv_hide.y));
				if (hide_centre_region) {
					discard;
				} else if (smoothstep(0.0, feather, edge_hide) > 0.02) {
					discard;
				}
			}
		}
	}

	float rough = 1.0;

	// --- Near-field ground detail (albedo grain + relief normal) --------------
	// Fades in as the camera approaches so the flat photo reads as real ground at
	// foot level, without touching the distant look the drone view relies on.
	vec3 world_n = normalize(v_world_normal);
	if (near_detail_enabled) {
		float cam_d = distance(v_world_pos, CAMERA_POSITION_WORLD);
		float k = 1.0 - smoothstep(near_detail_start, near_detail_end, cam_d);
		if (k > 0.001) {
			vec2 wp = v_world_pos.xz;
			// Build an arbitrary but stable tangent frame around the geometric
			// normal so relief works on slopes as well as flat ground.
			vec3 up_ref = abs(world_n.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
			vec3 tan_u = normalize(cross(up_ref, world_n));
			vec3 tan_v = cross(world_n, tan_u);
			vec3 detail_n;

			if (use_detail_textures) {
				// Real tiling PBR ground (CC0 AmbientCG set). Pattern-multiply the
				// albedo so the site's true ortho colour is preserved while the
				// texture's fine grain + normal + roughness carry the realism.
				vec2 tuv = wp / max(detail_tex_tile_m, 0.05);
				vec3 talb = texture(detail_albedo_tex, tuv).rgb;
				float tl = max(dot(talb, vec3(0.3333)), 0.05);
				vec3 patt = talb / tl;                       // ~unit-mean grain
				col *= mix(vec3(1.0), patt, k);
				float rr = texture(detail_rough_tex, tuv).r;
				rough = mix(rough, rr, k);
				vec3 nt = texture(detail_normal_tex, tuv).xyz * 2.0 - 1.0;
				nt.xy *= detail_tex_normal_strength;
				detail_n = normalize(world_n + (nt.x * tan_u + nt.y * tan_v));
			} else {
				// Procedural fallback (asset-free): gradient of an fBm height
				// field drives the relief; a finer octave adds crisp micro-grain.
				float scale = 1.0 / max(near_detail_tile_m, 0.05);
				float eps = 0.35 * near_detail_tile_m;
				float h_c = _fbm(wp * scale);
				float h_x = _fbm((wp + vec2(eps, 0.0)) * scale);
				float h_z = _fbm((wp + vec2(0.0, eps)) * scale);
				float f_c = _fbm(wp * scale * 4.0);
				float f_x = _fbm((wp + vec2(eps * 0.25, 0.0)) * scale * 4.0);
				float f_z = _fbm((wp + vec2(0.0, eps * 0.25)) * scale * 4.0);
				vec2 grad = vec2((h_x - h_c) + 0.5 * (f_x - f_c),
								 (h_z - h_c) + 0.5 * (f_z - f_c)) / eps;
				detail_n = normalize(world_n
					- grad.x * tan_u * (near_detail_bump * 8.0)
					- grad.y * tan_v * (near_detail_bump * 8.0));
				float grain = mix(h_c, f_c, 0.5);
				col *= mix(1.0, 0.78 + 0.44 * grain, k * near_detail_albedo);
				rough = mix(rough, clamp(rough * (0.92 + 0.16 * grain), 0.0, 1.0), k);
			}

			world_n = normalize(mix(world_n, detail_n, k));
		}
	}

	if (ground_veg_detail > 0.001) {
		float green = smoothstep(0.004, 0.05, col.g - max(col.r, col.b));
		if (green > 0.001) {
			float veg_d = distance(v_world_pos, CAMERA_POSITION_WORLD);
			vec2 gp = v_world_pos.xz;
			float km = 1.0 - smoothstep(70.0, 260.0, veg_d);
			float kf = 1.0 - smoothstep(5.0, 26.0, veg_d);
			float broad = _fbm(gp * 0.085 + 31.0);
			float mid = km > 0.001 ? _fbm(gp * 0.8 + 7.0) : 0.5;
			float fine = kf > 0.001 ? _fbm(gp * vec2(8.0, 6.5)) * 0.55 + _vnoise(gp * 31.0) * 0.25 + _vnoise(gp * vec2(67.0, 59.0)) * 0.2 : 0.5;
			float a = green * ground_veg_detail;
			col *= 1.0 + a * ((broad - 0.5) * 0.5 + (mid - 0.5) * 0.4 * km + (fine - 0.5) * 0.9 * kf);
			// Drier, yellower where the broad patches run high; deeper green where low.
			col = mix(col, col * vec3(1.22, 1.08, 0.70), a * smoothstep(0.52, 0.80, broad) * 0.45);
			col = mix(col, col * vec3(0.80, 0.98, 0.78), a * smoothstep(0.48, 0.22, broad) * 0.45);
		}
	}

	// Lawns, meadows and painted ground covers near the camera (nothing with no
	// window, and the photo again from a distance).
	gcv_apply(col, world_n, rough, v_world_pos, CAMERA_POSITION_WORLD, normalize(v_world_normal), gcv_stripe_px);

	// The forest's own leaf litter, all year (nothing with no mask).
	ffl_apply(col, world_n, rough, v_world_pos, CAMERA_POSITION_WORLD);

	// The ground of a ruined street: cracked paving, rubble round houses (nothing
	// with no mask, and the photo again from a distance).
	rg_apply(col, rough, v_world_pos, CAMERA_POSITION_WORLD, max(rg_fw.x, rg_fw.y));

	// Moss first: autumn litter and snow lie on top of it.
	if (moss_strength > 0.001 && moss_rect.z > 0.0) {
		vec2 muv = (v_world_pos.xz - moss_rect.xy) / moss_rect.z;
		if (muv.x >= 0.0 && muv.x <= 1.0 && muv.y >= 0.0 && muv.y <= 1.0) {
			float cover = texture(moss_tex, muv).r * moss_strength;
			if (cover > 0.001) {
				float mn = _fbm(v_world_pos.xz * 0.35);
				float mn2 = _fbm(v_world_pos.xz * 1.7 + vec2(7.3, 1.9));
				float amt = clamp(cover * (0.35 + 0.9 * mn), 0.0, 1.0) * 0.85;
				vec3 mc = moss_color * (0.75 + 0.5 * mn2);
				col = mix(col, mc, amt);
				rough = mix(rough, 1.0, amt * 0.6);
			}
		}
	}

	// Leaf litter goes down BEFORE snow, so a winter pack covers it.
	if (litter_extent_m > 0.0 && litter_strength > 0.001) {
		vec2 luv = (v_world_pos.xz + litter_extent_m * 0.5) / litter_extent_m;
		if (luv.x >= 0.0 && luv.x <= 1.0 && luv.y >= 0.0 && luv.y <= 1.0) {
			float cover = texture(litter_tex, luv).r * litter_strength;
			if (cover > 0.001) {
				// Break the mask up so the drift edge isn't a smooth blob — with
				// SMOOTH noise. This used to be a random value per 1.7 m
				// world-space cell (floor + hash), which printed a hard-edged
				// checkerboard over the photo every autumn: it read exactly
				// like huge imagery pixels (Mount Vernon, 2026-10-13).
				float ln = _fbm(v_world_pos.xz * 0.45);
				// Tint, don't repaint: the drape photo still has to read through
				// a leaf layer, and a full replace turned whole hillsides flat
				// brown.
				float amt = clamp(cover * (0.65 + 0.7 * ln), 0.0, 1.0) * 0.75;
				col = mix(col, col * 0.72 + litter_color * 0.45, amt);
				rough = mix(rough, 0.95, amt * 0.5);
			}
		}
	}

	// F-048 1b: a previewed blizzard's snow cover (look only; 0 = the real cover).
	float wxl_sa = wxl_snow_amount(snow_amount);
	float wxl_sd = wxl_snow_depth(snow_depth_m);
	snm_local(v_world_pos, v_world_normal, wxl_sa, wxl_sd);
	if (wxl_sa > 0.001 || wxl_sd > 0.001) {
		// F-051 5: how wet the snow is and which way the wind has drifted it (all 0 with the bands off).
		vec3 snm_wd = snm_wet_drift(v_world_pos, v_world_normal);
		float depth_t = clamp(wxl_sd / 1.5, 0.0, 1.0);
		// Flat ground accumulates; steep faces shed. Small spatial break-up so
		// the snow line is not a perfectly uniform sheet.
		float slope_hold = smoothstep(snow_slope_min, snow_slope_max, clamp(v_world_normal.y, 0.0, 1.0));
		// F-051: where snow can lie. The mesh slope alone cannot see a cliff finer than its own
		// vertices, so the hold map (rock share, hollows, ridges) thins or thickens it. With no
		// map (or a studio that does not take it) this is the mesh slope as before.
		float snm_k = 1.0;
		// F-051 1b: the map's hollow and scour, and its weight; all neutral with no map.
		vec3 snm_hsw = vec3(0.0);
		// The hold the look thresholds, its bias toward snow (gully, ledge), the ledge bands, the
		// noise's pixel footprint and the broad noise (one read a snow pixel; 0.5 = none).
		float snm_kt = 1.0;
		float snm_bias = 0.0;
		float snm_band = 0.0;
		float snm_nfoot = 1.0;
		vec3 snm_bn = vec3(0.5);
		if (snow_map_receive > 0.5 && (snow_hold_rect.w > 0.5 || snow_hold_near_rect.w > 0.5)) {
			float snm_face = abs(dot(normalize(NORMAL), normalize(VIEW)));
			float snm_foot = snm_footprint_m(length(VERTEX), PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y, snm_face);
			// The noise fades by a footprint that a grazing view stretches less (the stretch is
			// along the view only; the full one left far slopes with no detail at all).
			snm_nfoot = snm_footprint_m(length(VERTEX), PROJECTION_MATRIX[1][1], VIEWPORT_SIZE.y, max(snm_face, 0.4));
			vec4 snm_m = snm_hold_at(v_world_pos.xz, snm_foot);
			// The wind scours the side that faces it more, its lee less.
			snm_m.z *= snm_lean(v_world_normal, snm_wd.yz);
			snm_k = snm_hold(slope_hold, snm_m, depth_t);
			snm_hsw = vec3(clamp(snm_m.y, -1.0, 1.0), clamp(snm_m.z, 0.0, 1.0), snm_m.w);
			snm_bn = snm_broad(v_world_pos, snm_nfoot);
			snm_kt = snm_look_hold(snm_k, slope_hold, snm_m.x);
			// Steep ground: the map's hollows are gullies that hold snow, its ridges ribs of rock.
			snm_bias = SNM_GULLY_GAIN * snm_hsw.x * snm_steep(v_world_normal.y) * snm_hsw.z;
			// Ledges only inside ground the map already calls rock.
			float snm_lw = smoothstep(SNM_LEDGE_FROM, SNM_LEDGE_TO, snm_m.x) * snm_hsw.z;
			if (snm_lw > 0.001) {
				snm_band = snm_strata(v_world_pos, snm_nfoot, snm_bn) * snm_lw;
				snm_bias += SNM_LEDGE_SNOW * max(snm_band, 0.0);
				// Inside a face the map calls all rock: snow on its ledges, and pockets of it
				// where the mesh itself is no cliff.
				snm_kt = max(snm_kt + SNM_LEDGE_HOLD * max(snm_band, 0.0),
						SNM_POCKET_HOLD * snm_lw * smoothstep(0.35, 0.7, v_world_normal.y));
			}
		} else {
			snm_k = slope_hold;
		}
		// Smooth break-up (a per-12 m-cell hash drew square snow blocks).
		float n = 0.0;
		if (snm_hsw.z < 0.999) {
			n = _fbm(v_world_pos.xz * 0.08) * 2.0 - 1.0;
		}
		float cover_strength = clamp(wxl_sa * 0.35 + depth_t * 0.75, 0.0, 1.0);
		float cover = clamp(cover_strength * snm_k + n * 0.05 * cover_strength * snm_k, 0.0, 1.0);
		// Deep packs read brighter / softer on horizontal terrain.
		vec3 pack_col = mix(snow_color, vec3(0.96, 0.98, 1.0), depth_t * slope_hold * 0.35);
		float snow_rough = mix(0.72, 0.88, depth_t);
		float bare_rough = 1.0;
		if (snm_hsw.z > 0.001) {
			// F-051 1b: rock or snow, not a grey blend. The hold is thresholded against the noise
			// (a crisp edge near the camera, a contrast curve far away); where the snow lets go
			// the ground is dark wet rock; the snow is whiter, a little blue in hollows.
			// The broad noise alone settles most pixels: all snow at or over snm_dc.z, all rock at
			// or under snm_dc.y. Only the ones between read the finer scales.
			float snm_bd = (snm_bn.r - 0.5) * (1.0 - SNM_BIG_HOLLOW * clamp(snm_hsw.x * snm_hsw.z, 0.0, 1.0));
			vec3 snm_dc = snm_decide(snm_bd, depth_t, snm_bias);
			float snm_hs = step(snm_dc.z, snm_kt);
			// A pack you would sink into hides the ground (the old rule left 0.7 m of snow a
			// quarter see-through, which is the grey in it).
			float snm_op = mix(cover_strength, snm_opacity(cover_strength, depth_t), snm_hsw.z);
			// The snowline: thin snow under deeper snow higher up lies in patches, not as a veil.
			float snm_ln = snm_line(v_world_pos, v_world_normal, wxl_sd) * snm_hsw.z;
			if ((snm_kt > snm_dc.y && snm_kt < snm_dc.z) || snm_ln > 0.001) {
				vec3 snm_fz = snm_breakup(v_world_pos, v_world_normal, snm_nfoot);
				snm_hs = snm_cover(snm_kt, snm_dc.x, snm_fz);
				if (snm_ln > 0.001) {
					float snm_thin = snm_wet_thin(clamp(wxl_sd / SNM_OPAQUE_M, 0.0, 1.0), snm_wd.x);
					snm_op = mix(snm_op, snm_patch(snm_thin, snm_bd, snm_fz, snm_hsw.x, snm_hsw.y) * mix(SNM_PATCH_THIN, 1.0, snm_thin), snm_ln);
				}
			}
			// Rock seen close, only where rock shows: beds and blocks, snow in streaks along the beds.
			vec2 snm_rd = vec2(0.0);
			if (snm_hs < 0.995) {
				snm_rd = snm_rock_detail(v_world_pos, snm_nfoot, (snm_dc.x - snm_kt) / SNM_CATCH_REACH);
				snm_hs = max(snm_hs, SNM_SHELF_CATCH * snm_rd.y * smoothstep(0.0, 0.2, depth_t));
			}
			cover = clamp(snm_op * mix(snm_k, snm_hs * max(snm_k, 1.0), snm_hsw.z), 0.0, 1.0);
			float snm_rk = (1.0 - snm_hs) * snm_hsw.z * smoothstep(0.05, 0.45, snm_op);
			col = snm_rock(col, snm_rk, snm_bd, snm_band + snm_rd.x);
			bare_rough = mix(1.0, SNM_ROCK_ROUGH, snm_rk);
			pack_col = snm_snow(pack_col, snm_hsw.x, 1.0 - clamp(v_world_normal.y, 0.0, 1.0), snm_bd, depth_t, snm_hsw.z);
			snow_rough = snm_snow_rough(snow_rough, snm_hsw.x, snm_hsw.y, snm_hsw.z);
		}
		// Under a roof, a deck or a tent the ground stays bare.
		cover *= mix(1.0, snm_open(v_world_pos), step(0.5, snow_map_receive));
		// Wet snow is darker, greyer and smoother.
		pack_col = snm_wet_snow(pack_col, snm_wd.x);
		snow_rough = snm_wet_rough(snow_rough, snm_wd.x);
		col = mix(col, pack_col, cover);
		rough = mix(bare_rough, snow_rough, cover);
	}

	// F-048 1b: hail patches, rime and glaze (look only; nothing at 0).
	float wxl_sp = 0.5;
	vec3 wxl_em;
	float wxl_cv;
	wxl_surface(v_world_pos, clamp(v_world_normal.y, 0.0, 1.0), 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), length(VERTEX), 1.0, col, rough, wxl_sp, wxl_em, wxl_cv);
	// F-048 8c: charred behind a wildfire's front (nothing with no fire).
	vec3 fire_e;
	float fire_a;
	col = fire_ground_mark(col, v_world_pos, 0.0, cloud_shadow_receive, fire_e, fire_a);
	ALBEDO = col * cloud_light_at(v_world_pos);
	ROUGHNESS = rough;
	SPECULAR = wxl_sp;
	METALLIC = 0.0;
#ifdef TERRAIN_CUSTOM_AMBIENT
	// Settings → Lighting → "SDFGI on terrain" unchecked: built-in ambient/SDFGI is
	// disabled so probe cascades never paint a box edge on the ground, while Ground
	// and DetailGround keep GI_MODE_STATIC so sunlight still bounces OFF the terrain
	// onto structures. `terrain_sky_ambient` is pushed by Main from DaylightModel.
	float hemi = 0.84 + 0.16 * clamp(world_n.y, 0.0, 1.0);
	EMISSION = col * terrain_sky_ambient * hemi;
#endif
#ifndef TERRAIN_CUSTOM_AMBIENT
	if (veg_sky_fill > 0.0005 && ground_sky_fill > 0.001) {
		// The sky's colour at unit brightness, half way to white (clouds light the ground too).
		vec3 sky_c = water_sky_zenith.rgb;
		float sky_l = max(dot(sky_c, vec3(0.2126, 0.7152, 0.0722)), 0.02);
		vec3 sky_tint = mix(vec3(1.0), clamp(sky_c / sky_l, vec3(0.0), vec3(2.0)), 0.32);
		float hemi_f = 0.75 + 0.25 * clamp(world_n.y, 0.0, 1.0);
		EMISSION += col * sky_tint * (veg_sky_fill * ground_sky_fill * 1.6 * hemi_f);
	}
#endif
	// F-048 1b: the sky in the ice, glints and a closed sky's soft light (0 with no look).
	EMISSION += wxl_em;
	// F-048 8c: the burning edge and the embers' glow (0 with no fire).
	EMISSION += fire_e;
	// Apply the (optionally perturbed) world normal. Far away world_n == the
	// geometric normal, so the distant look is untouched; NORMAL is view-space.
	NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);
}
