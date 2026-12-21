// Shell-extruded leaf canopy shader for deciduous trees. Adapted from the grass
// shell technique (vegetation/grass.gdshader): the mesh is a stack of nested
// lumpy ellipsoid "shells" wrapping the crown (see vegetation_card_factory.gd
// _build_leaf_shell_canopy), NOT crossed billboard cards. Each vertex carries
// COLOR.r = shell depth (0 inner core, 1 outer surface) and COLOR.g = normalized
// tree height (for wind). Per fragment, a cell grid over the crown surface stamps
// ONE procedural leaf per cell (a rotated lanceolate mask), randomized per-cell
// and per-instance; a per-shell random gap drops some cells so the OUTER shell's
// holes reveal the INNER shell's leaves — many stacked shells then read as a
// dense volumetric canopy of discrete leaves rather than a blurry billboard puff.
// Opaque cutout (discard) + screen-space dither at distance (same softening as
// foliage.gdshader), the full seasonal response (autumn recolor, leaf-loss
// thinning, spring bud, winter desaturation, snow) driven live by
// VegetationEnvironmentSync, and deciduous-profile wind from VegetationWindDriver.
shader_type spatial;
// diffuse_lambert_wrap: light wraps round leaves as it scatters through a real
// crown, rather than a hard terminator leaving half the canopy in flat ambient.
// ONE opaque pass (2026-10-18). This shipped as depth_prepass_alpha — a depth
// pre-pass AND an alpha pass, each resolving every leaf edge under MSAA — and
// on the user's own site the canopy was 24 of 31 GPU ms at half render scale
// (tools/bench/gpu_toggle_bench.gd). Writing ALPHA_SCISSOR_THRESHOLD beside
// ALPHA keeps the material in the opaque pass: the cutout is still decided by
// the discard rules below, a surviving texel is simply solid, and the measured
// cost fell by 9 ms at 8x MSAA with no visible change in the bench's PNGs.
render_mode cull_disabled, diffuse_lambert_wrap;

#include "res://vegetation/veg_lighting.gdshaderinc"
#include "res://vegetation/wind_vertex.gdshaderinc"
#include "res://vegetation/leaf_phenology.gdshaderinc"
#include "res://vegetation/veg_growth.gdshaderinc"
#include "res://vegetation/veg_fruit.gdshaderinc"
#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"
#include "res://core/wildfire/fire_ground.gdshaderinc"

// 0 = deciduous broadleaf, 1 = conifer needle (grass-style streak mask).
uniform int canopy_profile = 0;

uniform vec3 leaf_color : source_color = vec3(0.16, 0.36, 0.10);
uniform vec3 leaf_shadow : source_color = vec3(0.05, 0.13, 0.04);
uniform vec3 albedo_tint : source_color = vec3(1.0);
uniform vec3 highlight_tint : source_color = vec3(0.42, 0.52, 0.16);

// --- Procedural leaf grid (analogue of the grass fake-blade grid) ---
uniform float cells_per_side : hint_range(4.0, 64.0) = 26.0;
uniform float leaf_size : hint_range(0.3, 1.0) = 0.85;     // leaf fill fraction of a cell
uniform float leaf_aspect : hint_range(1.0, 3.5) = 1.9;    // length / width
uniform float shell_gap : hint_range(0.0, 0.9) = 0.35;     // fraction of empty cells per shell

// --- Alpha cutout + distance dither (mirrors foliage.gdshader) ---
uniform float alpha_dither_min : hint_range(0.0, 1.0) = 0.20;
uniform float alpha_dither_max : hint_range(0.0, 1.0) = 0.50;
uniform float dither_strength : hint_range(0.0, 1.0) = 1.0;
uniform float near_crisp_m : hint_range(0.0, 120.0) = 40.0;
uniform float far_dither_m : hint_range(40.0, 300.0) = 120.0;

// --- Realism knobs (shared names with foliage.gdshader) ---
uniform float roughness_value : hint_range(0.0, 1.0) = 0.95;
uniform vec3 ao_tint : source_color = vec3(0.65, 0.7, 0.55);
uniform float ao_strength : hint_range(0.0, 1.0) = 0.40;
uniform float subsurface_strength : hint_range(0.0, 1.0) = 0.15;
uniform float translucency_strength : hint_range(0.0, 1.0) = 0.25;
uniform float color_variation : hint_range(0.0, 0.25) = 0.14;
uniform float hue_jitter : hint_range(0.0, 0.15) = 0.05;

uniform vec3 haze_color : source_color = vec3(0.07, 0.13, 0.04);
uniform float haze_start : hint_range(0.0, 2000.0) = 200.0;
uniform float haze_end : hint_range(0.0, 2000.0) = 700.0;
uniform float haze_strength : hint_range(0.0, 1.0) = 0.65;

uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
uniform float night_darkness : hint_range(0.0, 1.0) = 0.65;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);

// --- Seasonal phenology + snow (driven live by VegetationEnvironmentSync) ---
uniform float deciduousness : hint_range(0.0, 1.0) = 1.0;
uniform float autumn : hint_range(0.0, 1.0) = 0.0;
uniform float leaf_coverage : hint_range(0.0, 1.0) = 1.0;
uniform float spring_bud : hint_range(0.0, 1.0) = 0.0;
uniform float winter : hint_range(0.0, 1.0) = 0.0;
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float snow_depth_m = 0.0;
uniform vec3 snow_color : source_color = vec3(0.92, 0.94, 0.98);
uniform vec3 autumn_warm : source_color = vec3(0.96, 0.78, 0.12);
uniform vec3 autumn_orange : source_color = vec3(0.93, 0.45, 0.06);
uniform vec3 autumn_hot : source_color = vec3(0.80, 0.13, 0.04);
uniform vec3 bud_color : source_color = vec3(0.55, 0.78, 0.24);

// The passing gust as a lighter band (VegWindLook sheen), from the vertex stage.
varying float v_wind_sheen;
varying float v_view_dist;
varying vec3 v_world_pos;
varying vec3 v_inst_pos;
varying vec3 v_crown_dir;
varying float v_shell_t;
varying float v_growth_leaf;
// F-054 5b: where this point sits on the MATURE tree (model space, metres,
// before growth and wind), and (x) its height up the tree 0..1, (y) 0 for a
// sapling .. 1 for a tree tall enough to carry fruit.
varying vec3 v_fruit_pos;
varying vec2 v_fruit_hg;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// One broadleaf leaf stamped in its grid cell (rotated lanceolate mask with a
// lobed edge), with the per-shell gap + seasonal whole-leaf loss folded in.
// Split into a function so the fragment can stack a SECOND half-cell-offset
// layer: a single leaf per cell reads as a regular dot lattice at the crown
// silhouette, while two interleaved layers overlap into a believable canopy.
float broadleaf_cell_mask(vec2 cf, vec2 seed2, float eff_size, float leaf_loss, float shell_t) {
	vec2 cell = floor(cf);
	vec2 local = fract(cf) - 0.5;
	float gap = hash21(cell + vec2(shell_t * 37.0, shell_t * 23.0) + seed2);
	if (gap < shell_gap + leaf_loss * (1.0 - shell_gap)) {
		return 0.0;
	}
	float ang = hash21(cell + seed2 + 4.1) * 6.2831;
	float ca = cos(ang);
	float sa = sin(ang);
	vec2 p = vec2(local.x * ca - local.y * sa, local.x * sa + local.y * ca);
	// Per-cell size jitter: two near-full uniform grids leave their unfilled
	// cell borders aligned, which reads as dark crosshatch netting over the
	// whole clump.
	float es = eff_size * (0.78 + 0.42 * hash21(cell + seed2 + 12.7));
	float half_w = max(0.5 * es / leaf_aspect, 0.02);
	float half_l = max(0.5 * es, 0.04);
	float ex = p.x / half_w;
	float ey = p.y / half_l;
	float leaf_angle = atan(ex, ey);
	// Lobed edge for realistic broadleaf look (e.g. oak/maple)
	float lobes = 1.0 + 0.25 * sin(leaf_angle * 5.0) * sin(leaf_angle * 3.0);
	// Lanceolate taper: leaf narrows toward its tip (|ey| -> 1). Keep a wide
	// solid plateau and only feather the rim — the old 0.70 falloff plus a 65%
	// taper shaved the ellipse to ~40% of its area and canopies read as dot
	// grids even at leaf_size 0.95.
	float taper = 1.0 - smoothstep(0.0, 1.0, abs(ey)) * 0.45;
	float d = (ex * ex) + (ey * ey);
	return 1.0 - smoothstep(0.82, 1.0, d / max(taper * taper * lobes * lobes, 0.05));
}

void vertex() {
	float shell_t = COLOR.r;
	float top_mask = COLOR.g;
	v_shell_t = shell_t;
	// Mesh NORMAL stores the crown-radial unit direction (leaves point outward),
	// which we reuse both for lighting and to lay out the per-cell leaf grid.
	v_crown_dir = normalize(NORMAL);
	vec3 inst_pos = MODEL_MATRIX[3].xyz;
	// Growth first, in model space (height + crown width from the plant's age).
	float g_gen;
	vec4 g_st = veg_growth_state(INSTANCE_CUSTOM, g_gen);
	v_growth_leaf = g_st.w;
	v_fruit_pos = VERTEX;
	v_fruit_hg = vec2(top_mask, smoothstep(0.18, 0.32, g_st.x));
	VERTEX = veg_growth_apply(VERTEX, g_st.x, g_st.y,
		veg_growth_generation(g_gen, INSTANCE_CUSTOM.w));
	float vert_phase = dot(VERTEX, vec3(17.3, 31.1, 11.7)) + inst_pos.x * 3.7 + inst_pos.z * 5.1;
	float wind_sheen;
	VERTEX = apply_vegetation_wind(VERTEX, inst_pos, mat3(MODEL_MATRIX), top_mask, vert_phase, wind_sheen);
	v_wind_sheen = wind_sheen;
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_view_dist = length((VIEW_MATRIX * vec4(world_pos, 1.0)).xyz);
	v_world_pos = world_pos;
	v_inst_pos = inst_pos;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	// ---- Per-cell procedural leaf over the crown surface ----
	// Spherical parameterisation of the crown-radial direction gives a stable
	// 2D grid that sticks to the canopy surface. A per-instance rotation of the
	// azimuth makes neighbouring trees carry different leaf patterns.
	vec3 dir = normalize(v_crown_dir);
	float inst_seed = hash21(floor(v_inst_pos.xz * 0.5) + 0.5);
	float az = atan(dir.z, dir.x) + inst_seed * 6.2831;
	float incl = acos(clamp(dir.y, -1.0, 1.0));
	float u = fract(az / 6.2831);
	float v = clamp(incl / 3.14159265, 0.0, 1.0);

	float ucells = max(floor(cells_per_side * 2.0), 2.0);
	float vcells = max(floor(cells_per_side), 2.0);
	vec2 cell_f = vec2(u * ucells, v * vcells);
	// Per-shell phase offset so leaves on stacked shells interleave (parallax).
	cell_f += vec2(v_shell_t * 3.17, v_shell_t * 2.11);
	vec2 cell = floor(cell_f);
	vec2 local = fract(cell_f) - 0.5;

	vec2 seed2 = vec2(inst_seed * 19.3, inst_seed * 7.7);
	float ang = hash21(cell + seed2 + 4.1) * 6.2831;
	float ca = cos(ang);
	float sa = sin(ang);
	vec2 p = vec2(local.x * ca - local.y * sa, local.x * sa + local.y * ca);
	float mask;
	// Dormant leaves curl a little; the canopy thins mostly by LOSING leaves
	// (below), which is what the card + impostor tiers do — this used to shrink
	// every leaf to nothing instead, so a tree changed how it went bare as it
	// crossed a ring boundary.
	float size_mul = veg_leaf_size_mul(leaf_coverage, deciduousness);
	float eff_size = max(leaf_size * size_mul, 0.001);
	float leaf_loss = veg_leaf_loss(leaf_coverage, deciduousness);

	if (canopy_profile > 0) {
		// Conifer needles: thin elongated streaks (same technique as grass blades).
		float lean = hash21(cell + seed2 + 9.3) * 0.35;
		vec2 shifted = local - vec2(cos(ang), sin(ang)) * lean * 0.25;
		vec2 blade_local = vec2(shifted.x * ca - shifted.y * sa, shifted.x * sa + shifted.y * ca);
		float radius = max(eff_size * 0.5 / max(leaf_aspect, 1.0), 0.015);
		mask = (1.0 - smoothstep(radius * 0.55, radius, abs(blade_local.x)));
		mask *= 1.0 - smoothstep(0.38, 0.52, abs(blade_local.y));
		// Per-shell empty cells (the parallax gaps that make stacked shells
		// read as a volume) and seasonal leaf loss share one hash: leaf fall
		// widens the gap threshold over surviving cells, so the canopy thins
		// by losing WHOLE leaves and reaches bare exactly at leaf_coverage 0.
		float gap = hash21(cell + vec2(v_shell_t * 37.0, v_shell_t * 23.0) + seed2);
		if (gap < shell_gap + leaf_loss * (1.0 - shell_gap)) {
			mask = 0.0;
		}
	} else {
		// Two interleaved leaf layers (second offset half a cell, own random
		// rotations + gap hash): one leaf per cell reads as a regular dot
		// lattice at the crown silhouette. Gap + seasonal loss live inside
		// broadleaf_cell_mask, per layer.
		mask = broadleaf_cell_mask(cell_f, seed2, eff_size, leaf_loss, v_shell_t);
		mask = max(mask, 0.92 * broadleaf_cell_mask(cell_f + vec2(0.5, 0.5),
			seed2 + 7.3, eff_size, leaf_loss, v_shell_t));
	}

	// F-054 5b: this species' fruit, drawn close up (0 out of season, on a
	// sapling and for a species with no fruit). It joins the leaf mask HERE,
	// before every discard below, so a fruit is whole even where its leaf cell
	// is a gap, and a dead cell (next) still takes it away.
	float fruit_lit = 1.0;
	float fruit_cov = veg_fruit_cluster(v_fruit_pos, dir, v_shell_t, v_fruit_hg.x,
			inst_seed, fruit_lit) * v_fruit_hg.y
			* (1.0 - smoothstep(VEG_FRUIT_NEAR_M, VEG_FRUIT_FAR_M, v_view_dist));
	mask = max(mask, fruit_cov);

	// A declining tree loses whole leaf cells until it stands bare, whatever
	// the season and whether or not it is deciduous (same key as leaf fall).
	if (veg_growth_leaf_gone(cell + seed2, v_growth_leaf)) {
		mask = 0.0;
	}

	ALPHA = mask;
	ALPHA_SCISSOR_THRESHOLD = 0.02;  // opaque pass; the discards below are the cutout

	// ---- Distance dither (mirror foliage.gdshader edge softening) ----
	float dist_t = clamp((v_view_dist - haze_start) / max(haze_end - haze_start, 1.0), 0.0, 1.0);
	float dmin = mix(alpha_dither_min, alpha_dither_min * 0.4, dist_t);
	float dmax = mix(alpha_dither_max, alpha_dither_max * 0.5, dist_t);
	vec2 pxc = floor(FRAGCOORD.xy);
	float dith = fract(sin(dot(pxc, vec2(12.9898, 78.233))) * 43758.5453);
	float threshold = mix(dmin, dmax, dith);
	bool use_scissor = near_crisp_m > 0.0 && v_view_dist < near_crisp_m;
	float crisp_blend = 1.0 - smoothstep(near_crisp_m, far_dither_m, v_view_dist);
	if (crisp_blend > 0.5) {
		use_scissor = true;
	}
	float eff_thresh = mix(threshold, 0.35, 1.0 - dither_strength);
	if (use_scissor) {
		if (mask < 0.35) {
			discard;
		}
	} else if (mask < eff_thresh) {
		discard;
	}
	// Surviving leaves are SOLID. Passing the soft mask straight to ALPHA
	// blended every leaf 35–100% transparent, which stacked into a see-through
	// dotted-ball canopy near and a checkerboard mess in the dither band (the
	// per-pixel dither discard ALREADY thins coverage — semi-transparency on
	// top double-counted it). A leaf is opaque; only its rim feathers.
	ALPHA = clamp(mask * 2.2, 0.0, 1.0);
	ALPHA_SCISSOR_THRESHOLD = 0.02;

	// ---- Lighting normal (double-sided) ----
	// (No manual back-face flip — see veg_lighting.gdshaderinc.)
	float face_factor = FRONT_FACING ? 1.0 : VEG_BACK_FACE;
	vec3 wn = veg_world_normal(NORMAL, INV_VIEW_MATRIX);

	// ---- Base leaf albedo ----
	float canopy_top = clamp(dir.y * 0.5 + 0.5, 0.0, 1.0);
	vec3 albedo = veg_saturate(mix(leaf_shadow, leaf_color, mix(0.35, 1.0, v_shell_t)) * albedo_tint,
			veg_saturation) * face_factor;
	if (canopy_profile == 0) {
		// Midrib / leaf-center brightening for a bit of blade shape.
		float half_w = max(0.5 * leaf_size / leaf_aspect, 0.02);
		vec2 p = vec2(local.x * ca - local.y * sa, local.x * sa + local.y * ca);
		float ex = p.x / half_w;
		float center = 1.0 - smoothstep(0.0, 0.5, abs(ex));
		albedo += highlight_tint * center * 0.12 * canopy_top;
	}

	if (color_variation > 0.0) {
		vec2 vcell = floor(v_world_pos.xz / 2.5);
		float cv = fract(sin(dot(vcell, vec2(17.3, 91.7))) * 43758.5453) * 2.0 - 1.0;
		albedo *= 1.0 + cv * color_variation;
		float sat = 1.0 + cv * color_variation * 0.35;
		float luma0 = dot(albedo, vec3(0.299, 0.587, 0.114));
		albedo = mix(vec3(luma0), albedo, sat);
	}
	if (hue_jitter > 0.0) {
		vec2 hcell = floor(v_world_pos.xz / 3.0);
		float hj = fract(sin(dot(hcell, vec2(41.0, 289.0))) * 43758.5453) * 2.0 - 1.0;
		albedo *= 1.0 + hj * hue_jitter;
	}

	// Seasonal response — shared with the card + impostor tiers via
	// leaf_phenology.gdshaderinc. Hue variety is keyed per tree (the same
	// instance seed the leaf grid uses), so a crown turns as one.
	float svar = veg_phenology_hash(vec2(inst_seed * 73.1, inst_seed * 11.7));
	albedo = veg_apply_bud(albedo, spring_bud * deciduousness, bud_color);
	albedo = veg_apply_autumn(albedo, autumn * deciduousness, svar,
		autumn_warm, autumn_orange, autumn_hot);
	albedo = veg_apply_winter(albedo, winter);
	// F-054 5a + 5b: the fruit found above in its species' colour, plus the
	// flat far-off tint the impostor carries on (amount 0 = the leaf unchanged).
	albedo = veg_fruit_tint(albedo, fruit_cov, fruit_lit,
			smoothstep(VEG_FRUIT_WASH_FROM_M, VEG_FRUIT_WASH_FULL_M, v_view_dist));

	// AO: inner shells sit deeper in the crown volume and read darker.
	albedo = mix(albedo, albedo * ao_tint, (1.0 - v_shell_t) * ao_strength);

	vec3 lit_dir = normalize(sun_direction);
	float sun_up = max(0.0, dot(lit_dir, wn)) * (1.0 - night_factor);
	albedo += highlight_tint * sun_up * subsurface_strength * canopy_top * (1.0 - fruit_cov);
	if (translucency_strength > 0.001) {
		// Real transmission through BACKLIGHT (lit from behind the leaf), not
		// an ALBEDO add that N·L then zeroed exactly where it should glow.
		// (A fruit is solid: no leaf-green light through it.)
		BACKLIGHT = highlight_tint * translucency_strength * canopy_top * (1.0 - night_factor)
				* (1.0 - fruit_cov);
	}

	// Snow settling on the canopy: favours upward-facing normals + the crown top.
	float snow_rough = roughness_value;
	// F-048 1b: a previewed blizzard's snow cover (look only; 0 = the real cover).
	float wxl_hid = 0.0;
	float wxl_sa = wxl_snow_amount(snow_amount);
	float wxl_sd = wxl_snow_depth(snow_depth_m);
	// F-051: this height's snow. The plant's own foot on flat ground, so its leaves do not split it.
	snm_local(v_inst_pos, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);
	if (wxl_sa > 0.001 || wxl_sd > 0.001) {
		float depth_t = clamp(wxl_sd / 1.5, 0.0, 1.0);
		float up = clamp(wn.y * 0.5 + 0.5, 0.0, 1.0);
		float hold = mix(0.6, 1.0, 1.0 - deciduousness);
		float snow_mask = clamp((wxl_sa * 0.35 + depth_t * 0.8) * mix(0.3, 1.0, canopy_top) * (0.35 + 0.65 * up) * hold, 0.0, 1.0);
		albedo = mix(albedo, snow_color, snow_mask);
		snow_rough = mix(roughness_value, 0.6, snow_mask);
		wxl_hid = snow_mask;
	}

	// F-048 1b: hail patches, rime and glaze (look only; nothing at 0).
	float wxl_sp = 0.25;
	vec3 wxl_em;
	float wxl_cv;
	wxl_surface((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, clamp(wn.y * 0.5 + 0.5, 0.0, 1.0), 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), length(VERTEX), 0.0, albedo, snow_rough, wxl_sp, wxl_em, wxl_cv);
	// A covered leaf lets no sun through.
	BACKLIGHT *= 1.0 - max(wxl_hid, wxl_cv);
	
	// A gust passing over: leaf undersides flash lighter (0 in ordinary wind).
	albedo = vwl_sheen_lift(albedo, v_wind_sheen);
	albedo *= 1.0 - night_factor * night_darkness;

	float haze_amount = dist_t * haze_strength * (1.0 - night_factor) * veg_haze_mul;
	ALBEDO = albedo * (1.0 - haze_amount);
	EMISSION = haze_color * haze_amount
			+ albedo * (1.0 - haze_amount) * veg_fill_amount() * (1.0 - night_factor) + wxl_em;
	ALBEDO = veg_hl_albedo(ALBEDO);
	// F-048 8c: a burnt crown goes dark and lets no sun through (unchanged with no fire).
	vec3 fire_e;
	float fire_a;
	ALBEDO = fire_ground_mark(ALBEDO, v_world_pos, 1.0, cloud_shadow_receive, fire_e, fire_a);
	BACKLIGHT *= 1.0 - fire_a;
	ALBEDO *= cloud_light_at(v_world_pos);
	EMISSION += veg_hl_emission();
	ROUGHNESS = snow_rough;
	METALLIC = 0.0;
	SPECULAR = wxl_sp;
}
