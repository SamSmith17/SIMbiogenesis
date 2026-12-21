// The plants on a hero ruin's open floors, rubble and broken wall tops (F-045
// Phase 5, RuinHero): real triangles, colour per vertex. UV.x = how far a
// vertex sways (0 at the root), UV.y = a number per plant. LOOK ONLY.
shader_type spatial;
render_mode cull_disabled, diffuse_burley;

#include "res://vegetation/veg_lighting.gdshaderinc"
#include "res://core/env/cloud_shadow.gdshaderinc"

uniform float wind_speed_ms = 2.0;
uniform vec2 wind_direction = vec2(0.0, 1.0);
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_wp;
varying vec3 v_col;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float w = clamp((wind_speed_ms - 0.5) / 16.0, 0.0, 1.0);
	vec2 dir = dot(wind_direction, wind_direction) > 1e-4 ? normalize(wind_direction) : vec2(0.0, 1.0);
	float ph = UV.y * 6.283 + wp.x * 0.7 + wp.z * 0.9;
	float sway = (sin(TIME * (1.1 + 2.4 * w) + ph) * (0.012 + 0.05 * w) + w * 0.16) * UV.x;
	// The mesh is not turned: its axes are the world's.
	VERTEX.x += dir.x * sway;
	VERTEX.z += dir.y * sway;
	VERTEX.y -= abs(sway) * 0.3 * UV.x;
	v_wp = wp;
	v_col = pow(COLOR.rgb, vec3(2.2)) * (0.9 + 0.2 * fract(UV.y * 7.31));
}

void fragment() {
	vec3 c = veg_saturate(v_col, veg_saturation);
	ALBEDO = c * (FRONT_FACING ? 1.0 : VEG_BACK_FACE) * cloud_light_at(v_wp);
	BACKLIGHT = c * 0.4;
	EMISSION = c * veg_fill_amount() * (1.0 - night_factor);
	ROUGHNESS = 0.78;
	SPECULAR = 0.3;
}
