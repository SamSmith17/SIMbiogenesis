// Grass that comes back on a ruined street (F-045 Phase 4b, RuinSuccession).
// The blade geometry is SwardMesh's meadow tuft; this shader only differs in
// WHEN it grows: INSTANCE_CUSTOM.x = the year the tuft is born (in the group's
// own time), .y = a random number, .z = its height factor, and the uniform
// `growth_year` is the group's age (the ruin's years, or the calendar's). A tuft
// is born at its x and takes `grow_years` to reach its height; tufts not born yet
// are not drawn at all (MultiMesh.visible_instance_count), so nothing here ever
// shows a seedling that does not exist. Nothing is rebuilt as the age moves.
shader_type spatial;
render_mode cull_disabled;

#include "res://vegetation/veg_lighting.gdshaderinc"
#include "res://vegetation/wind_vertex.gdshaderinc"
#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"
#include "res://core/weather/winter_look.gdshaderinc"
#include "res://core/snow/snow_band.gdshaderinc"

uniform float growth_year = 0.0;
uniform float growth_freeze = 0.0;
uniform float grow_years = 1.4;
uniform float height_m = 0.55;
uniform float blade_width_m = 0.012;
uniform float fade_start_m = 40.0;
uniform float fade_end_m = 90.0;
uniform vec3 root_color : source_color = vec3(0.07, 0.19, 0.04);
uniform vec3 tip_color : source_color = vec3(0.26, 0.45, 0.12);
uniform vec3 straw_color : source_color = vec3(0.60, 0.50, 0.27);
uniform float autumn : hint_range(0.0, 1.0) = 0.0;
uniform float winter : hint_range(0.0, 1.0) = 0.0;
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
uniform float night_darkness : hint_range(0.0, 1.0) = 0.82;
uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform float snow_amount : hint_range(0.0, 1.0) = 0.0;
uniform vec3 snow_color : source_color = vec3(0.92, 0.94, 0.98);

varying float v_t;
varying float v_rnd;
varying float v_age;
varying float v_sheen;
varying vec3 v_world_pos;

void vertex() {
	vec3 blade_root = vec3(UV2.x, 0.0, UV2.y);
	v_t = UV.y;
	v_rnd = fract(COLOR.r + INSTANCE_CUSTOM.y * 0.731);
	vec3 inst_pos = MODEL_MATRIX[3].xyz;
	vec3 world_root = (MODEL_MATRIX * vec4(blade_root, 1.0)).xyz;
	float dist = distance(world_root, CAMERA_POSITION_WORLD);
	float gone_at = mix(fade_start_m, fade_end_m, fract(v_rnd * 7.31 + INSTANCE_CUSTOM.y * 3.17));
	float fade = 1.0 - smoothstep(gone_at * 0.8, gone_at, dist);
	float elapsed = growth_freeze > 0.5 ? 1e4 : max(growth_year - INSTANCE_CUSTOM.x, 0.0);
	float grown = smoothstep(0.0, 1.0, elapsed / max(grow_years, 0.05));
	v_age = grown;
	float tall = height_m * INSTANCE_CUSTOM.z * max(grown, 0.03) * fade;
	vec3 rel = VERTEX - blade_root;
	vec3 pos = blade_root + rel * tall;
	vec2 across = COLOR.ba * 2.0 - 1.0;
	float wide = blade_width_m * (1.0 + (1.0 - clamp((fade_end_m - dist) / max(fade_end_m - fade_start_m, 0.01), 0.0, 1.0)) * 1.4);
	pos.xz += across * UV.x * wide * 0.5;
	if (fade <= 0.001) {
		pos = vec3(0.0, -0.5, 0.0);
	}
	VERTEX = pos;
	float wind_sheen = 0.0;
	if (fade > 0.001) {
		VERTEX = apply_vegetation_wind(VERTEX, inst_pos, mat3(MODEL_MATRIX), v_t, v_rnd * 6.283 + inst_pos.x * 3.7 + inst_pos.z * 5.1, wind_sheen);
	}
	v_sheen = wind_sheen;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	soi_clip_fragment(v_world_pos);
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec3 base = mix(root_color, tip_color, smoothstep(0.0, 0.85, v_t));
	float jit = (v_rnd - 0.5) * 0.6;
	base *= 1.0 + jit * 0.7;
	base = mix(base, base * vec3(1.18, 1.05, 0.72), clamp(jit * 1.6, 0.0, 1.0));
	// Dry in autumn, dead in winter: from the tip down.
	float cured = clamp((autumn * 0.55 + winter * 0.8) * 1.5 - (1.0 - v_t) * 0.4 + (v_rnd - 0.5) * 0.3, 0.0, 1.0);
	base = mix(base, straw_color * (0.85 + 0.3 * v_rnd), cured);
	base *= mix(0.6, 1.0, smoothstep(0.0, 0.5, v_t));
	base = veg_saturate(base, veg_saturation);
	// F-051: this height's snow (as before with no snow bands).
	float snow_here = snow_amount;
	float deep_here = 0.0;
	snm_local(v_world_pos, vec3(0.0, 1.0, 0.0), snow_here, deep_here);
	base = mix(base, snow_color, clamp(snow_here * (1.0 - v_t * 0.5), 0.0, 1.0));
	base = vwl_sheen_lift(base, v_sheen);
	base *= 1.0 - night_factor * night_darkness;
	ALBEDO = base * cloud_light_at(v_world_pos);
	BACKLIGHT = base * 0.5;
	EMISSION = base * veg_fill_amount() * (1.0 - night_factor);
	ROUGHNESS = 0.82;
	METALLIC = 0.0;
	SPECULAR = 0.25;
}
