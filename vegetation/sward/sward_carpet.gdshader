// The body of the TALL grass beyond its blades (SwardRuntime): one sheet per
// 48 m chunk that follows the terrain, cut to the grass's own outline by a
// coverage mask (R lawn, G wild meadow, B hay meadow, A a painted ground
// cover; 0.5 m texels).
//
// The ground colour of a lawn and a meadow is drawn by the TERRAIN
// (core/terrain/ground_cover.gdshaderinc) from the same mask and the same
// colour functions (sward_ground.gdshaderinc). This sheet only gives a meadow
// its height: it stands up beyond the blades, comes down to the ground at its
// own edge and with distance or camera height, and is gone before the terrain
// fades the grass back to the aerial photo. A private studio has no such
// terrain: there `lawn_sheet` 1 draws the lawn on the sheet too.
//
// Mesh contract (SwardMesh.carpet_mesh): VERTEX in chunk space with the ground
// height baked in, UV = the mask's uv.
shader_type spatial;
render_mode cull_back;

#include "res://vegetation/veg_lighting.gdshaderinc"
#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"
#include "res://core/wildfire/fire_ground.gdshaderinc"
#include "res://vegetation/sward/sward_ground.gdshaderinc"

uniform sampler2D cover_tex : filter_linear, repeat_disable;
// x lawn, y meadow, z hay.
uniform vec3 sward_heights = vec3(0.06, 0.8, 0.6);
uniform vec3 sward_cures = vec3(0.0);
uniform vec3 sward_heading = vec3(0.0);
uniform float lawn_lift = 0.7;
// 1 = this sheet is the lawn too (a studio); 0 = the terrain draws the lawn.
uniform float lawn_sheet = 1.0;
// The tall grass's sheet is low inside this distance (the blades are there).
uniform float tall_low_m = 0.06;
// Where real lawn blades stand (near) and where the sheet is the lawn (far).
uniform float lawn_near_m = 6.0;
uniform float lawn_far_m = 11.0;
uniform float tall_near_m = 9.0;
uniform float tall_far_m = 16.0;
// The sheet comes down from x and is gone by y (distance), and the same for
// the camera's height over it (z, w).
uniform vec4 sheet_reach = vec4(200.0, 260.0, 1000.0, 2000.0);
uniform float lawn_color_var = 0.5;
uniform float meadow_color_var = 0.6;
uniform float stripe_amount = 0.0;
uniform float shag = 0.0;
uniform float flowers = 0.0;
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
uniform float night_darkness : hint_range(0.0, 1.0) = 0.82;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float snow_depth_m = 0.0;
uniform vec3 snow_color : source_color = vec3(0.92, 0.94, 0.98);

varying vec3 v_world_pos;
varying float v_dist;

float swc_tall_rise(float dist) {
	return smoothstep(tall_near_m, tall_far_m, dist);
}

// 1 where the sheet stands, 0 where it has come down (far away, or seen from
// well above).
float swc_stand(float dist, float above) {
	return (1.0 - smoothstep(sheet_reach.x, sheet_reach.y, dist)) * (1.0 - smoothstep(sheet_reach.z, sheet_reach.w, above));
}

void vertex() {
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 cov = textureLod(cover_tex, UV, 0.0).rgb;
	cov.r *= lawn_sheet;
	float dist = distance(world, CAMERA_POSITION_WORLD);
	float stand = swc_stand(dist, CAMERA_POSITION_WORLD.y - world.y);
	float rise = swc_tall_rise(dist) * stand;
	// Under real blades the sheet is the thatch between them; further off it
	// rises to be the lawn itself.
	float lawn_y = sward_heights.x * mix(0.1, lawn_lift, smoothstep(lawn_near_m, lawn_far_m, dist));
	float meadow_y = mix(tall_low_m, sward_heights.y * 0.82, rise);
	float hay_y = mix(min(tall_low_m, sward_heights.z), sward_heights.z * 0.82, rise);
	// Height by what covers the spot. The sheet is cut where the cover is a
	// half, and it meets the ground there: no step at its edge.
	float total = cov.r + cov.g + cov.b;
	float lift = (cov.r * lawn_y + cov.g * meadow_y + cov.b * hay_y) / max(total, 0.001);
	lift *= smoothstep(0.45, 0.92, min(total, 1.0));
	float snow_d = wxl_snow_depth(snow_depth_m);
	float snow_c = 0.0;
	snm_local(world, vec3(0.0, 1.0, 0.0), snow_c, snow_d);
	lift = max(lift * (1.0 - clamp(snow_d / 0.6, 0.0, 0.8)), 0.0);
	// A little further off the ground with distance: the terrain's own mesh
	// gets coarser there.
	lift += 0.012 + dist * 0.0012;
	VERTEX.y += lift;
	v_world_pos = world + vec3(0.0, lift, 0.0);
	v_dist = dist;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	vec3 cov = texture(cover_tex, UV).rgb;
	cov.r *= lawn_sheet;
	float cover = min(cov.r + cov.g + cov.b, 1.0);
	vec2 wp2 = v_world_pos.xz;
	float stripe_px = fwidth(swg_stripe_band(wp2));
	// The edge: tufts, a hand wide. Never a ruled line, never a wave.
	float edge_n = swg_noise(wp2 * 9.0) * 0.55 + swg_noise(wp2 * 2.6) * 0.45;
	float tall_s = (cov.g + cov.b) / max(cov.r + cov.g + cov.b, 0.001);
	if (cover + (edge_n - 0.5) * mix(0.32, 0.6, tall_s) < mix(0.5, 0.62, tall_s)) {
		discard;
	}
	// Gone, by a screen-door, once it has come down.
	float above = CAMERA_POSITION_WORLD.y - v_world_pos.y;
	float gone = 1.0 - (1.0 - smoothstep(sheet_reach.y * 0.9, sheet_reach.y, v_dist)) * (1.0 - smoothstep(mix(sheet_reach.z, sheet_reach.w, 0.8), sheet_reach.w, above));
	if (gone > 0.0 && swg_hash(floor(FRAGCOORD.xy)) < gone) {
		discard;
	}
	float total = max(cov.r + cov.g + cov.b, 0.001);
	vec3 wgt = cov / total;
	float tall_w = wgt.g + wgt.b;
	vec3 d = swg_detail(wp2, v_dist);
	float mid = d.y;

	vec3 lawn = vec3(0.0);
	if (wgt.r > 0.004) {
		float lawn_rise = smoothstep(lawn_near_m, lawn_far_m, v_dist);
		lawn = swg_lawn(wp2, CAMERA_POSITION_WORLD.xz, d, lawn_rise, sward_cures.x, lawn_color_var, stripe_amount, stripe_px, shag);
	}
	vec3 tall = vec3(0.0);
	if (tall_w > 0.004) {
		float rise = swc_tall_rise(v_dist);
		float cure_t = clamp(dot(wgt.gb, sward_cures.yz) / max(tall_w, 0.001), 0.0, 1.0);
		float head_t = clamp(dot(wgt.gb, sward_heading.yz) / max(tall_w, 0.001), 0.0, 1.0);
		float fl = cov.g > 0.3 * total ? flowers : 0.0;
		tall = swg_tall(wp2, v_dist, d, rise, cure_t, head_t, meadow_color_var, fl, tall_far_m);
	}

	vec3 base = lawn * wgt.r + tall * tall_w;
	base = veg_saturate(base, veg_saturation);

	float rough = 0.9;
	float wxl_sa = wxl_snow_amount(snow_amount);
	float wxl_sd = wxl_snow_depth(snow_depth_m);
	// F-051: this height's snow (flat ground; as before with no snow bands).
	snm_local(v_world_pos, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);
	if (wxl_sa > 0.001 || wxl_sd > 0.001) {
		float bury = clamp(wxl_sa * (0.75 + 0.5 * mid) + clamp(wxl_sd / 0.5, 0.0, 1.0), 0.0, 1.0);
		base = mix(base, snow_color, bury);
		rough = mix(rough, 0.55, bury);
	}
	float wxl_sp = 0.2;
	vec3 wxl_em;
	float wxl_cv;
	wxl_surface(v_world_pos, 1.0, 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), v_dist, 1.0, base, rough, wxl_sp, wxl_em, wxl_cv);

	base *= 1.0 - night_factor * night_darkness;
	ALBEDO = fire_char_albedo(base, v_world_pos, 1.0, cloud_shadow_receive) * cloud_light_at(v_world_pos);
	EMISSION = base * veg_fill_amount() * (1.0 - night_factor) + wxl_em;
	ROUGHNESS = rough;
	METALLIC = 0.0;
	SPECULAR = wxl_sp;
}
