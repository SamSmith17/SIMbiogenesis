shader_type spatial;
// Street night lights (F-023): one warm camera-facing point per lit house in
// one MultiMesh, the camp_glow recipe. Dark by day (npc_night), a constant
// apparent size far away so a town at night reads from the air, and faded OUT
// up close, where the wall shader's lit windows take over. Without the near
// fade a card in front of the camera blows out the screen (the camp-glow bug).
// fog_disabled is load-bearing: Godot fogs additive quads into grey sheets.
render_mode unshaded, cull_disabled, shadows_disabled, blend_add, depth_draw_never, fog_disabled;

global uniform float npc_night;
// 1 = the grid is up, 0 = a solar storm has taken it down (F-048 slice 13): no house is lit.
global uniform float grid_power;
#include "res://core/city/city_dark.gdshaderinc"
// Ruins (F-045): x = years since the place was left. COLOR.a says whose rule a point follows:
// 1 = the world's, 0.5 = lit whatever the world is, 0 = dark (BuildingBuilder.CHIP_*).
global uniform vec4 ruin_world;
const float RL_DARK_YEARS = 2.0;

uniform float glow_intensity = 3.0;
uniform float world_size : hint_range(0.05, 5.0) = 0.9;
uniform float min_angular_size : hint_range(0.0, 0.05) = 0.010;
uniform float max_world_size : hint_range(1.0, 200.0) = 18.0;
uniform float near_fade_start : hint_range(0.0, 200.0) = 45.0;
uniform float near_fade_end : hint_range(0.0, 400.0) = 110.0;

varying float v_dist;
varying flat float v_lit;

void vertex() {
	vec4 origin_view = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float dist = max(-origin_view.z, 0.001);
	v_dist = dist;
	v_lit = city_lit((MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xz);
	float s = clamp(dist * min_angular_size, world_size, max_world_size);
	vec3 view_pos = origin_view.xyz + vec3(VERTEX.x, VERTEX.y, 0.0) * s;
	POSITION = PROJECTION_MATRIX * vec4(view_pos, 1.0);
}

void fragment() {
	float night = clamp(npc_night, 0.0, 1.0) * clamp(grid_power, 0.0, 1.0) * v_lit;
	bool left = COLOR.a < 0.25 || (COLOR.a > 0.75 && ruin_world.x >= RL_DARK_YEARS);
	if (night <= 0.02 || left) {
		discard;
	}
	float r = length(UV - vec2(0.5)) * 2.0;
	if (r >= 1.0) {
		discard;
	}
	float halo = 1.0 - r;
	halo *= halo;
	float mask = halo * 0.4 + exp(-r * r * 30.0) * 0.6;
	float near_fade = smoothstep(near_fade_start, near_fade_end, v_dist);
	ALBEDO = COLOR.rgb * glow_intensity * night * mask * near_fade;
	EMISSION = vec3(0.0);
}
