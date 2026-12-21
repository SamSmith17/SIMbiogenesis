// Foliage card shader for MultiMeshInstance3D-based vegetation scatter.
shader_type spatial;
// diffuse_lambert_wrap: light wraps round a leaf card the way it scatters
// through a real crown, instead of a hard terminator that leaves half of every
// card in flat ambient.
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

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D drape_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform bool use_drape = false;
uniform float drape_extent_m = 30000.0;
uniform float drape_match_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec3  albedo_tint : source_color = vec3(1.0);
uniform vec3  highlight_tint : source_color = vec3(1.0);
uniform float alpha_dither_min : hint_range(0.0, 1.0) = 0.20;
uniform float alpha_dither_max : hint_range(0.0, 1.0) = 0.50;
uniform float dither_strength : hint_range(0.0, 1.0) = 1.0;
uniform float trunk_uv_cutoff : hint_range(0.0, 1.0) = 0.0;
uniform float near_crisp_m : hint_range(0.0, 120.0) = 40.0;
uniform float far_dither_m : hint_range(40.0, 300.0) = 120.0;
uniform float roughness_value  : hint_range(0.0, 1.0) = 0.95;
uniform vec3  ao_tint : source_color = vec3(0.65, 0.7, 0.55);
uniform float ao_strength : hint_range(0.0, 1.0) = 0.35;
uniform vec3  haze_color    : source_color           = vec3(0.07, 0.13, 0.04);
uniform float haze_start    : hint_range(0.0, 2000.0) = 200.0;
uniform float haze_end      : hint_range(0.0, 2000.0) = 700.0;
uniform float haze_strength : hint_range(0.0, 1.0)   = 0.65;
uniform float lean_amount : hint_range(0.0, 1.0) = 0.30;
uniform float subsurface_strength : hint_range(0.0, 1.0) = 0.15;
uniform float translucency_strength : hint_range(0.0, 1.0) = 0.25;
uniform float canopy_roundness : hint_range(0.0, 1.0) = 0.40;
uniform float color_variation : hint_range(0.0, 0.25) = 0.12;
uniform float hue_jitter : hint_range(0.0, 0.15) = 0.0;
// Soft procedural tufts on billboard whorls (pine near LOD). Round blobs, not needles.
uniform float fur_strength : hint_range(0.0, 1.0) = 0.0;
uniform float fur_cells : hint_range(4.0, 48.0) = 20.0;
uniform float fur_tuft_size : hint_range(0.15, 1.0) = 0.58;
uniform float fur_gap : hint_range(0.0, 0.85) = 0.24;
// Near-invisible billboard layer under leaf shells (deciduous hybrid shadow proxy).
uniform float color_fade : hint_range(0.0, 1.0) = 1.0;
// Per-instance whorl spin/offset for pines (breaks vertical repeat on shared mesh).
uniform float whorl_variation_strength : hint_range(0.0, 1.0) = 0.0;
uniform float whorl_band_h : hint_range(0.2, 2.0) = 0.62;
// Pine: tighten whorl alpha toward the top edge of each card (cone silhouette).
uniform float cone_sharpness : hint_range(0.0, 1.0) = 0.0;
uniform float seasonal_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec3 seasonal_tint : source_color = vec3(1.0, 0.92, 0.75);
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
// How dark foliage goes at full night. Multiplies ALBEDO by (1 - night*this) so
// the moon's directional light can't make leaves glow; dim ambient still tints
// them as moonlit. 0 = no change (previous behaviour).
uniform float night_darkness : hint_range(0.0, 1.0) = 0.65;
// How much SUN a card keeps where the shadow map says it is shadowed. A crown
// of crossed alpha cards is almost entirely in its own shadow, so by the
// shadow map a pine or a photocard is lit by ambient alone — and with a low
// world ambient (0.05 is a real player setting) it printed near-black beside
// sunlit leaf shells. Real foliage transmits and scatters light through the
// crown (a shaded needle is ~30-50 % of a sunlit one, not ~0), so the sun's
// shadow is floored here. Directional (sun/moon) only — local lights keep
// their own attenuation.
uniform float shadow_floor : hint_range(0.0, 1.0) = 0.45;
// --- Seasonal phenology + snow (driven live by VegetationEnvironmentSync) ---
// deciduousness: 0 = evergreen conifer, 1 = deciduous broadleaf (per-material).
uniform float deciduousness : hint_range(0.0, 1.0) = 1.0;
uniform float autumn : hint_range(0.0, 1.0) = 0.0;        // warm-colour blend
uniform float leaf_coverage : hint_range(0.0, 1.0) = 1.0; // 1 full canopy, 0 bare
uniform float spring_bud : hint_range(0.0, 1.0) = 0.0;    // fresh growth tint
uniform float winter : hint_range(0.0, 1.0) = 0.0;        // dormancy desaturation
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;   // ground snow cover
uniform float snow_depth_m = 0.0;
uniform vec3 snow_color : source_color = vec3(0.92, 0.94, 0.98);
uniform vec3 autumn_warm : source_color = vec3(0.96, 0.78, 0.12);   // yellow
uniform vec3 autumn_orange : source_color = vec3(0.93, 0.45, 0.06); // orange
uniform vec3 autumn_hot : source_color = vec3(0.80, 0.13, 0.04);    // red
uniform vec3 bud_color : source_color = vec3(0.55, 0.78, 0.24);
// Broadleaf leaf SPRAYS (VegBroadleafBuilder): the vertex COLOR carries what a
// card's UV.y used to stand in for — r = depth into the crown (0 = outer
// leaves), g = height fraction of the tree (wind), b = a per-spray seed (leaf
// fall). Off for every card / conifer material, so they are unchanged.
uniform bool spray_mode = false;
// Shrubs: the mesh normal is the plant's round mass, good from both sides, so the
// engine's turn-around on back faces is undone (a card seen from behind came out black).
uniform bool keep_mesh_normal = false;

// The passing gust as a lighter band (VegWindLook sheen), from the vertex stage.
varying float v_wind_sheen;
varying float v_view_dist;
varying vec3 v_world_pos;
varying flat vec3 v_inst_pos;
varying float v_growth_leaf;
// 0 on a sapling, 1 from about a third of full height (same gate as the shell
// crown): a "Maturity age" of decades must not hide a bearing orchard's fruit.
varying float v_fruit_grown;
// The point on the MATURE tree in model space (before growth and wind), so a
// fruit rides the leaves it sits on.
varying vec3 v_fruit_pos;
// The eye's ray to this vertex in the tree's model space.
varying vec3 v_fruit_view;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float pine_fur_tuft(vec2 uv, vec3 inst_pos) {
	float ucells = max(fur_cells, 4.0);
	vec2 cell_f = uv * ucells;
	vec2 cell = floor(cell_f);
	vec2 local = fract(cell_f) - 0.5;
	float inst_seed = hash21(floor(inst_pos.xz * 0.5) + 0.5);
	vec2 seed2 = vec2(inst_seed * 19.3, inst_seed * 7.7);
	float ang = hash21(cell + seed2 + 4.1) * 6.2831;
	float ca = cos(ang);
	float sa = sin(ang);
	vec2 p = vec2(local.x * ca - local.y * sa, local.x * sa + local.y * ca);
	float radius = max(fur_tuft_size * 0.42, 0.06);
	float d = length(p / radius);
	float tuft = 1.0 - smoothstep(0.50, 1.0, d);
	float gap = hash21(cell + seed2 + 9.3);
	if (gap < fur_gap) {
		tuft = 0.0;
	}
	return tuft;
}

void vertex() {
	float top_mask = spray_mode ? COLOR.g : 1.0 - UV.y;
	vec3 inst_pos = MODEL_MATRIX[3].xyz;
	// Growth first, in model space (height + crown width from the plant's age).
	float g_gen;
	vec4 g_st = veg_growth_state(INSTANCE_CUSTOM, g_gen);
	v_growth_leaf = g_st.w;
	v_fruit_grown = smoothstep(0.18, 0.32, g_st.x);
	v_fruit_pos = VERTEX;
	VERTEX = veg_growth_apply(VERTEX, g_st.x, g_st.y,
		veg_growth_generation(g_gen, INSTANCE_CUSTOM.w));
	if (whorl_variation_strength > 0.001 && VERTEX.y > 0.15) {
		float inst_seed = hash21(inst_pos.xz * 0.37);
		float tier = floor(VERTEX.y / max(whorl_band_h, 0.05));
		float tier_rot = (hash21(vec2(tier, inst_seed * 41.0)) - 0.5)
			* 3.14159 * whorl_variation_strength * 0.55;
		vec2 xz = VERTEX.xz;
		float c = cos(tier_rot);
		float s = sin(tier_rot);
		VERTEX.x = xz.x * c - xz.y * s;
		VERTEX.z = xz.x * s + xz.y * c;
	}
	float vert_phase = dot(VERTEX, vec3(17.3, 31.1, 11.7));
	float wind_sheen;
	VERTEX = apply_vegetation_wind(VERTEX, inst_pos, mat3(MODEL_MATRIX), top_mask, vert_phase, wind_sheen);
	v_wind_sheen = wind_sheen;

	vec3 to_cam_xz = CAMERA_POSITION_WORLD - inst_pos;
	to_cam_xz.y = 0.0;
	float cam_dist_xz = length(to_cam_xz);
	float lean_blend = smoothstep(30.0, 100.0, cam_dist_xz);
	vec3 lean_dir = cam_dist_xz > 0.5 ? to_cam_xz / cam_dist_xz : vec3(0.0, 0.0, 1.0);

	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_pos += lean_dir * (top_mask * top_mask * lean_amount * lean_blend);

	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world_pos, 1.0);
	v_view_dist = length((VIEW_MATRIX * vec4(world_pos, 1.0)).xyz);
	v_world_pos = world_pos;
	v_inst_pos = inst_pos;
	v_fruit_view = inverse(mat3(MODEL_MATRIX)) * (world_pos - CAMERA_POSITION_WORLD);
}

// Godot's diffuse_lambert_wrap, re-stated so the sun's shadow can be floored
// (see shadow_floor). Specular is left at 0 on purpose: a leaf card is matte.
void light() {
	float ndl = dot(NORMAL, LIGHT);
	float wrap = 1.0 + ROUGHNESS;
	float diffuse = max(0.0, (ndl + ROUGHNESS) / (wrap * wrap));
	float att = LIGHT_IS_DIRECTIONAL ? mix(shadow_floor, 1.0, ATTENUATION) : ATTENUATION;
	DIFFUSE_LIGHT += LIGHT_COLOR * att * diffuse / PI;
	// Transmission (the fragment's BACKLIGHT, lit from behind the card).
	DIFFUSE_LIGHT += LIGHT_COLOR * att * BACKLIGHT * max(0.0, -ndl) / PI;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	vec4 tex = texture(albedo_tex, UV);
	float alpha = tex.a;
	if (cone_sharpness > 0.001) {
		// Emphasize the upper arc of each whorl puff so stacked tiers read as a cone.
		float top_arc = smoothstep(0.08, 0.72, 1.0 - UV.y);
		float horiz = 1.0 - abs(UV.x - 0.5) * 2.0;
		alpha *= mix(1.0, top_arc * mix(0.55, 1.0, horiz), cone_sharpness);
	}
	float fur_tuft = 0.0;
	if (fur_strength > 0.001) {
		fur_tuft = pine_fur_tuft(UV, v_inst_pos);
		// Internal texture only — do not blob past the billboard puff silhouette.
		float inner = tex.a * (0.88 + 0.12 * fur_tuft);
		alpha = mix(tex.a, inner, fur_strength);
	}
	// F-054 5b: species fruit on the close crown (sprays, palms, cactus). It
	// joins the leaf's alpha HERE, before the cutout below: a spray card is
	// mostly gaps between its leaves, and a fruit drawn only on leaf texels came
	// out as a few flecks. A card passing through a fruit now shows the whole
	// disc of it, so the cards round a fruit add up to a round fruit. Amount 0
	// costs one branch.
	float fruit_seed = hash21(floor(v_inst_pos.xz * 0.5) + 0.5);
	vec3 fruit_dir = dot(v_fruit_pos, v_fruit_pos) > 1e-4 ? normalize(v_fruit_pos) : vec3(0.0, 1.0, 0.0);
	float fruit_shell = spray_mode ? (1.0 - COLOR.r) : 0.85;
	float fruit_h = spray_mode ? COLOR.g : (1.0 - UV.y);
	float fruit_lit = 1.0;
	float fruit_cov = veg_fruit_cluster_seen(v_fruit_pos, fruit_dir, fruit_shell, fruit_h,
			fruit_seed, v_fruit_view, fruit_lit) * v_fruit_grown
			* (1.0 - smoothstep(VEG_FRUIT_NEAR_M, VEG_FRUIT_FAR_M, v_view_dist));
	alpha = max(alpha, fruit_cov);

	ALPHA = alpha;
	ALPHA_SCISSOR_THRESHOLD = 0.02;  // opaque pass; the discards below are the cutout

	float dist_t = clamp((v_view_dist - haze_start) / max(haze_end - haze_start, 1.0), 0.0, 1.0);
	float dmin = mix(alpha_dither_min, alpha_dither_min * 0.4, dist_t);
	float dmax = mix(alpha_dither_max, alpha_dither_max * 0.5, dist_t);

	vec2  px      = floor(FRAGCOORD.xy);
	float dither  = fract(sin(dot(px, vec2(12.9898, 78.233))) * 43758.5453);
	float threshold = mix(dmin, dmax, dither);

	bool use_scissor = (trunk_uv_cutoff > 0.0 && UV.y > trunk_uv_cutoff)
		|| (near_crisp_m > 0.0 && v_view_dist < near_crisp_m);
	float crisp_blend = 1.0 - smoothstep(near_crisp_m, far_dither_m, v_view_dist);
	if (crisp_blend > 0.5) {
		use_scissor = true;
	}

	float eff_thresh = mix(threshold, 0.35, 1.0 - dither_strength);
	if (use_scissor) {
		if (alpha < 0.35) {
			discard;
		}
	} else if (alpha < eff_thresh) {
		discard;
	}

	// Deciduous leaf loss: thin the card by discarding clumps of its foliage as
	// leaf_coverage drops in late autumn / winter. The key is the card's own UV
	// grid plus a per-instance seed, so a gap stays put on the tree — this used
	// to reuse `dither` (screen space) and crawled across the canopy whenever
	// the camera moved.
	float leaf_inst_seed = hash21(floor(v_inst_pos.xz * 0.5) + 0.5);
	// Whole numbers only: the depth and the colour pass round this hash a little
	// differently, and a key carrying fractions let a leaf fall in one and not in the
	// other, which left a hole through to the background.
	vec2 leaf_inst = floor(vec2(leaf_inst_seed * 193.0, leaf_inst_seed * 77.0));
	vec2 leaf_key = floor(UV * 13.0) + leaf_inst;
	if (spray_mode) {
		// Per spray, and per leaf-sized cell of it: a crown thins spray by
		// spray, not the same leaf of every spray at once.
		float spray_id = floor(COLOR.b * 255.0 + 0.5);
		leaf_key = floor(UV * vec2(7.0, 3.0)) + vec2(spray_id * 7.0, spray_id) + leaf_inst;
	}
	// A fruit hangs on after its leaves have gone.
	if (fruit_cov < 0.5 && veg_leaf_fallen(leaf_key, leaf_coverage, deciduousness)) {
		discard;
	}
	// A declining tree thins to a bare snag whatever the season, evergreen or not.
	if (veg_growth_leaf_gone(leaf_key, v_growth_leaf)) {
		discard;
	}

	// (No manual back-face flip — see veg_lighting.gdshaderinc.)
	float face_factor = FRONT_FACING ? 1.0 : VEG_BACK_FACE;
	vec3 nrm = (keep_mesh_normal && !FRONT_FACING) ? -NORMAL : NORMAL;
	if (canopy_roundness > 0.001) {
		vec3 to_crown = v_world_pos - v_inst_pos;
		to_crown.y = max(to_crown.y, 0.0);
		if (dot(to_crown, to_crown) > 1e-4) {
			// The crown normal is WORLD space; NORMAL is view space.
			vec3 round_n = normalize((VIEW_MATRIX * vec4(normalize(to_crown + vec3(0.0, 0.35, 0.0)), 0.0)).xyz);
			float crown_t = (spray_mode ? 1.0 - COLOR.r : 1.0 - UV.y) * canopy_roundness;
			nrm = normalize(mix(nrm, round_n, crown_t));
		}
	}
	NORMAL = nrm;
	vec3 wn = veg_world_normal(nrm, INV_VIEW_MATRIX);

	vec3 albedo = veg_saturate(tex.rgb * albedo_tint, veg_saturation) * face_factor;
	if (keep_mesh_normal) {
		// No two twigs quite the same green.
		albedo *= 0.80 + 0.38 * fract(COLOR.b * 7.3);
	}
	if (fur_strength > 0.001) {
		albedo *= 1.0 + (fur_tuft - 0.45) * 0.14 * fur_strength;
		albedo += highlight_tint * fur_tuft * 0.06 * fur_strength * (1.0 - UV.y);
	}
	if (hue_jitter > 0.0) {
		vec2 cell = floor(v_world_pos.xz / 3.0);
		float hj = fract(sin(dot(cell, vec2(41.0, 289.0))) * 43758.5453) * 2.0 - 1.0;
		albedo *= 1.0 + hj * hue_jitter;
	}
	if (color_variation > 0.0) {
		vec2 vcell = floor(v_world_pos.xz / 2.5);
		float cv = fract(sin(dot(vcell, vec2(17.3, 91.7))) * 43758.5453) * 2.0 - 1.0;
		albedo *= 1.0 + cv * color_variation;
		float sat = 1.0 + cv * color_variation * 0.35;
		float luma = dot(albedo, vec3(0.299, 0.587, 0.114));
		albedo = mix(vec3(luma), albedo, sat);
	}
	if (seasonal_strength > 0.0) {
		albedo = mix(albedo, albedo * seasonal_tint, seasonal_strength);
	}

	// Seasonal response — shared with the leaf-shell and impostor tiers via
	// leaf_phenology.gdshaderinc, so a tree looks the same season on both sides
	// of a ring boundary. Hue variety is keyed PER TREE (the instance seed), not
	// per world cell, so a single crown turns as one.
	float svar = veg_phenology_hash(vec2(leaf_inst_seed * 73.1, leaf_inst_seed * 11.7));
	albedo = veg_apply_bud(albedo, spring_bud * deciduousness, bud_color);
	albedo = veg_apply_autumn(albedo, autumn * deciduousness, svar,
		autumn_warm, autumn_orange, autumn_hot);
	albedo = veg_apply_winter(albedo, winter);

	// The fruit worked out above, before the cutout.
	albedo = veg_fruit_tint(albedo, fruit_cov, fruit_lit,
			smoothstep(VEG_FRUIT_WASH_FROM_M, VEG_FRUIT_WASH_FULL_M, v_view_dist));

	if (use_drape && drape_match_strength > 0.0 && drape_extent_m > 0.0) {
		vec2 duv = (v_world_pos.xz + drape_extent_m * 0.5) / drape_extent_m;
		if (duv.x >= 0.0 && duv.x <= 1.0 && duv.y >= 0.0 && duv.y <= 1.0) {
			vec3 drape = texture(drape_tex, duv).rgb;
			// Not on a fruit: the photo's green would brown a red apple.
			albedo = mix(albedo, albedo * drape / max(drape.g, 0.05), drape_match_strength * (1.0 - fruit_cov));
		}
	}

	// Card: darker toward its foot. Spray: darker deep inside the crown.
	float bottom_t = spray_mode ? COLOR.r : UV.y;
	albedo = mix(albedo, albedo * ao_tint, bottom_t * ao_strength);

	vec3 lit_dir = normalize(sun_direction);
	float sun_up = max(0.0, dot(lit_dir, wn)) * (1.0 - night_factor);
	float top_mask = spray_mode ? 1.0 - COLOR.r : 1.0 - UV.y;
	// The leaves' yellow-green sun glow, not on a fruit (it turned red apples brown).
	albedo += highlight_tint * sun_up * subsurface_strength * top_mask * (1.0 - fruit_cov);
	if (translucency_strength > 0.001) {
		// Real transmission: BACKLIGHT is lit by the sun from BEHIND the leaf.
		// (Added into ALBEDO it was then multiplied by N·L, which is ~0 exactly
		// where the glow belongs, and only desaturated the front toward yellow.)
		BACKLIGHT = highlight_tint * translucency_strength * top_mask * (1.0 - night_factor)
				* (1.0 - fruit_cov);
	}

	// Snow settling on the canopy: favours upward-facing normals and the top of
	// the card. Evergreens (low deciduousness) hold more snow than bare branches.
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
		float top = spray_mode ? 1.0 - COLOR.r : 1.0 - UV.y;
		float hold = mix(0.6, 1.0, 1.0 - deciduousness);
		float snow_mask = clamp((wxl_sa * 0.35 + depth_t * 0.8) * mix(0.25, 1.0, top) * (0.35 + 0.65 * up) * hold, 0.0, 1.0);
		albedo = mix(albedo, snow_color, snow_mask);
		snow_rough = mix(roughness_value, 0.6, snow_mask);
		wxl_hid = snow_mask;
	}

	// F-048 1b: hail patches, rime and glaze (look only; nothing at 0).
	float wxl_sp = 0.25;
	vec3 wxl_em;
	float wxl_cv;
	wxl_surface((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, clamp(wn.y * 0.5 + 0.5, 0.0, 1.0), 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), length(VERTEX), 0.0, albedo, snow_rough, wxl_sp, wxl_em, wxl_cv);
	// Snow, rime and hail on a leaf stop the sun shining through it (a crown lit from
	// behind stayed its own colour under any cover).
	BACKLIGHT *= 1.0 - max(wxl_hid, wxl_cv);
	
	// A gust passing over: leaf undersides flash lighter (0 in ordinary wind).
	albedo = vwl_sheen_lift(albedo, v_wind_sheen);

	// Darken at night so the moon's directional light can't make leaves glow.
	albedo *= 1.0 - night_factor * night_darkness;

	float haze_amount = dist_t * haze_strength * (1.0 - night_factor) * veg_haze_mul;
	ALBEDO    = albedo * (1.0 - haze_amount) * color_fade;
	EMISSION  = (haze_color * haze_amount
			+ albedo * (1.0 - haze_amount) * veg_fill_amount() * (1.0 - night_factor) + wxl_em) * color_fade;
	// F-042 slice 6b: a cloud's shadow, on the albedo like the ground beside the tree (so a
	// forest and a field darken by the same share), before the selection glow.
	// F-048 8c: a burnt crown goes dark and lets no sun through (unchanged with no fire).
	vec3 fire_e;
	float fire_a;
	ALBEDO = fire_ground_mark(ALBEDO, v_world_pos, 1.0, cloud_shadow_receive, fire_e, fire_a);
	BACKLIGHT *= 1.0 - fire_a;
	ALBEDO   *= cloud_light_at(v_world_pos);
	ALBEDO    = veg_hl_albedo(ALBEDO);
	EMISSION += veg_hl_emission();

	ROUGHNESS = snow_rough;
	METALLIC  = 0.0;
	// A leaf is matte: the default 0.5 put a grey sheen on every grazing card.
	SPECULAR  = wxl_sp;
}
