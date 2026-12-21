// Grass blades of a lawn or a meadow (SwardRuntime tufts). Real blade
// geometry: each tuft is a handful of curved, tapering blades.
//
// Mesh contract (SwardMesh.tuft_mesh): VERTEX = the blade's centre line in
// UNIT-HEIGHT space (a 1 m tall sward), UV2 = the blade's root (x, z), UV.y = 0
// at the root and 1 at the tip, UV.x = side (-1..1, already tapered),
// COLOR.r = a random number per blade, COLOR.g = 1 on a stem that carries a
// seed head, COLOR.ba = the across direction (x, z) packed 0..1.
// INSTANCE_CUSTOM.r = a random number per tuft, .g = its height factor.
//
// The vertex stage sets the real height (the sward grows and is mown with one
// uniform, no rebuild), and sinks blades into the carpet with distance, so
// nothing pops where the tufts end.
shader_type spatial;
render_mode cull_disabled;

#include "res://vegetation/veg_lighting.gdshaderinc"
#include "res://vegetation/wind_vertex.gdshaderinc"
#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"
#include "res://core/wildfire/fire_ground.gdshaderinc"
#include "res://vegetation/sward/sward_patch.gdshaderinc"

uniform float height_m = 0.08;
uniform float blade_width_m = 0.007;
// 0 green .. 1 straw.
uniform float cure : hint_range(0.0, 1.0) = 0.0;
// Seed heads on the marked stems, 0..1.
uniform float heading : hint_range(0.0, 1.0) = 0.0;
// Each blade has its OWN distance at which it is gone, between these two: the
// sward thins out over the whole band. (One shared distance drew a circle on
// the lawn that moved with the camera.)
uniform float fade_start_m = 8.0;
uniform float fade_end_m = 12.0;
// 0 = a lawn's patches (drier, lusher), 1 = a meadow's (curing in patches).
uniform float tall_patch = 0.0;
// A lawn's shagginess: 0 = cut like a green, 1 = tussocks, long stray blades,
// tips lying over and dead leaves among them.
uniform float shag : hint_range(0.0, 1.0) = 0.0;
// What a faded blade shrinks to (the carpet's own height).
uniform float sink_m = 0.04;
uniform float widen_far = 1.5;
uniform vec3 root_color : source_color = vec3(0.07, 0.20, 0.04);
uniform vec3 tip_color : source_color = vec3(0.24, 0.46, 0.11);
uniform vec3 straw_color : source_color = vec3(0.62, 0.52, 0.27);
uniform vec3 seed_color : source_color = vec3(0.55, 0.45, 0.30);
uniform float color_var : hint_range(0.0, 1.0) = 0.5;
// Mowing stripes: blades lean one way on one pass and the other on the next.
uniform vec2 stripe_dir = vec2(1.0, 0.0);
uniform float stripe_width_m = 0.53;
uniform float stripe_lean : hint_range(0.0, 1.0) = 0.0;
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
uniform float night_darkness : hint_range(0.0, 1.0) = 0.82;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform float snow_depth_m = 0.0;
uniform vec3 snow_color : source_color = vec3(0.92, 0.94, 0.98);

varying float v_t;
varying float v_rnd;
varying float v_seed_stem;
varying float v_sheen;
varying float v_keep;
varying float v_dead;
varying vec3 v_patch;
varying vec3 v_world_pos;

void vertex() {
	vec3 blade_root = vec3(UV2.x, 0.0, UV2.y);
	v_t = UV.y;
	v_rnd = fract(COLOR.r + INSTANCE_CUSTOM.r * 0.731);
	v_seed_stem = COLOR.g;
	vec3 inst_pos = MODEL_MATRIX[3].xyz;
	vec3 world_root = (MODEL_MATRIX * vec4(blade_root, 1.0)).xyz;
	float dist = distance(world_root, CAMERA_POSITION_WORLD);
	float gone_rnd = fract(v_rnd * 7.31 + INSTANCE_CUSTOM.r * 3.17 + COLOR.r * 1.93);
	float gone_at = mix(fade_start_m, fade_end_m, gone_rnd);
	float fade = 1.0 - smoothstep(gone_at * 0.8, gone_at, dist);
	// How much of the sward's blades still stand at this distance.
	float keep = clamp((fade_end_m - dist) / max(fade_end_m - fade_start_m, 0.01), 0.0, 1.0);
	v_keep = keep;
	v_dead = 0.0;
	// (A blade that is gone needs no patches: half the vertices are.)
	v_patch = fade <= 0.001 ? vec3(0.0) : tall_patch > 0.5 ? vec3(swp_meadow_cure(world_root.xz, cure, color_var), 0.0, 0.0) : swp_lawn_patch(world_root.xz);
	float tall = height_m * INSTANCE_CUSTOM.g;
	float lie = 0.0;
	if (shag > 0.001 && fade > 0.001) {
		float rnd_b = fract(v_rnd * 13.7 + COLOR.r * 5.3);
		float clump = swp_lawn_clump(world_root.xz);
		// Lush spots get ahead between mowings, dry ones hardly grow.
		float stand = mix(0.5, 1.6, smoothstep(0.2, 0.8, clump)) * (1.0 + 0.3 * v_patch.y - 0.28 * v_patch.x);
		// One blade in eight the mower laid flat instead of cutting.
		stand *= 1.0 + 0.75 * smoothstep(0.86, 1.0, rnd_b);
		tall *= mix(1.0, stand, shag);
		lie = shag * (0.25 + 0.75 * rnd_b);
		v_dead = shag * step(0.87, fract(rnd_b * 9.1 + v_rnd));
	}
	tall = mix(min(tall, sink_m), tall, fade);
	vec3 rel = VERTEX - blade_root;
	vec3 pos = blade_root + rel * tall;
	if (lie > 0.0) {
		// Tips lie over, each tussock its own way.
		float lie_a = INSTANCE_CUSTOM.b * 6.283 + (v_rnd - 0.5) * 2.4;
		vec3 lie_world = vec3(cos(lie_a), 0.0, sin(lie_a)) * tall * 0.8 * lie * v_t * v_t;
		pos += lie_world * mat3(MODEL_MATRIX);
		pos.y -= tall * 0.22 * lie * lie * v_t * v_t;
	}
	// Mown one way then the other: the lean alternates stripe by stripe.
	if (stripe_lean > 0.0) {
		vec2 across_stripe = vec2(-stripe_dir.y, stripe_dir.x);
		float band = floor(dot(world_root.xz, across_stripe) / stripe_width_m);
		float way = mod(band, 2.0) < 0.5 ? 1.0 : -1.0;
		vec3 lean_world = vec3(stripe_dir.x, 0.0, stripe_dir.y) * way * stripe_lean * tall * 0.9 * v_t * v_t;
		pos += lean_world * mat3(MODEL_MATRIX);
	}
	vec2 across = COLOR.ba * 2.0 - 1.0;
	// Fewer blades, each a little wider: the cover holds.
	float wide = blade_width_m * (1.0 + (1.0 - keep) * widen_far);
	// A seed head is a little wider than its stem.
	wide *= 1.0 + v_seed_stem * heading * smoothstep(0.7, 0.8, v_t) * (1.0 - smoothstep(0.92, 1.0, v_t)) * 2.2;
	pos.xz += across * UV.x * wide * 0.5;
	if (fade <= 0.001) {
		// One point: no triangle is left to draw.
		pos = vec3(0.0, -0.5, 0.0);
	}
	VERTEX = pos;
	float vert_phase = v_rnd * 6.283 + inst_pos.x * 3.7 + inst_pos.z * 5.1;
	float wind_sheen = 0.0;
	if (fade > 0.001) {
		VERTEX = apply_vegetation_wind(VERTEX, inst_pos, mat3(MODEL_MATRIX), v_t, vert_phase, wind_sheen);
	}
	v_sheen = wind_sheen;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	// The normals lean up, so a sward is lit like its ground. Godot turns a
	// back face's round, which pointed half the blades at the soil: they were
	// black specks on a sunlit lawn.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec3 base = mix(root_color, tip_color, smoothstep(0.0, 0.85, v_t));
	// Blade to blade: lighter, darker, a little yellower or bluer.
	float jit = (v_rnd - 0.5) * color_var * mix(0.35, 1.0, v_keep);
	base *= 1.0 + jit * 0.7;
	base = mix(base, base * vec3(1.18, 1.05, 0.72), clamp(jit * 1.6, 0.0, 1.0));
	base = mix(base, base * vec3(0.86, 1.0, 1.08), clamp(-jit * 1.6, 0.0, 1.0));
	float cure_here = cure;
	if (tall_patch > 0.5) {
		cure_here = v_patch.x;
	} else {
		base = swp_lawn_tint(base, v_patch, color_var);
	}
	// Curing runs from the tip down; old leaves at the base go first too.
	float cured = clamp(cure_here * 1.7 - (1.0 - v_t) * 0.55 + (v_rnd - 0.5) * 0.35 * cure_here, 0.0, 1.0);
	base = mix(base, straw_color * (0.85 + 0.3 * v_rnd), cured);
	base = mix(base, straw_color * 0.72, v_dead * 0.75);
	float head = v_seed_stem * heading * smoothstep(0.7, 0.78, v_t);
	base = mix(base, seed_color * (0.8 + 0.4 * v_rnd), head);
	// Down in the sward it is darker.
	// (The last, widest blades of a ring stand alone: shaded like the thick of
	// the sward they were dark specks on it.)
	base *= mix(mix(0.86, 0.5, smoothstep(0.0, 0.7, v_keep)), 1.0, smoothstep(0.0, 0.45, v_t));
	// The side turned away is in its own shade, more so in tall grass.
	if (!FRONT_FACING) {
		base *= mix(0.85, 0.66, tall_patch);
	}
	base = veg_saturate(base, veg_saturation);

	float rough = 0.82;
	float wxl_sa = wxl_snow_amount(snow_amount);
	float wxl_sd = wxl_snow_depth(snow_depth_m);
	// F-051: this height's snow (flat ground; as before with no snow bands).
	snm_local(v_world_pos, vec3(0.0, 1.0, 0.0), wxl_sa, wxl_sd);
	if (wxl_sa > 0.001 || wxl_sd > 0.001) {
		float depth_t = clamp(wxl_sd / 1.2, 0.0, 1.0);
		float bury = clamp(wxl_sa * (1.0 - v_t * 0.5) + depth_t * 1.15, 0.0, 1.0);
		base = mix(base, snow_color, bury);
		rough = mix(rough, 0.55, bury);
	}
	float wxl_sp = 0.25;
	vec3 wxl_em;
	float wxl_cv;
	wxl_surface((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, 0.85, 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), length(VERTEX), 1.0, base, rough, wxl_sp, wxl_em, wxl_cv);

	base = vwl_sheen_lift(base, v_sheen);
	base *= 1.0 - night_factor * night_darkness;

	ALBEDO = fire_char_albedo(base, v_world_pos, 1.0, cloud_shadow_receive) * cloud_light_at(v_world_pos);
	// Light comes through a blade: the sward glows when the sun is behind it.
	BACKLIGHT = base * 0.55 * (1.0 - wxl_cv);
	EMISSION = base * veg_fill_amount() * (1.0 - night_factor) + wxl_em;
	ROUGHNESS = rough;
	METALLIC = 0.0;
	SPECULAR = wxl_sp;
}
