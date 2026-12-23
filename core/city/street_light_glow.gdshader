shader_type spatial;
// A street light seen from far off (F-058 slice 4a): a camera-facing point, the building_glow
// recipe. Close up the lit lens does it. INSTANCE_CUSTOM.x = feeder.
// fog_disabled is load-bearing: Godot fogs additive quads into grey sheets.
render_mode unshaded, cull_disabled, shadows_disabled, blend_add, depth_draw_never, fog_disabled;
#include "res://core/city/city_power.gdshaderinc"

global uniform float npc_night;
global uniform vec4 ruin_world;

uniform vec3 glow_color : source_color = vec3(1.0, 0.80, 0.54);
uniform float glow_intensity = 2.6;
uniform float world_size = 0.8;
uniform float min_angular_size = 0.007;
uniform float max_world_size = 14.0;
uniform vec2 near_fade = vec2(18.0, 60.0);

varying flat float v_amount;

void vertex() {
	float lit = city_lamp(npc_night) * city_power(INSTANCE_CUSTOM.x) * step(ruin_world.x, 2.0);
	vec4 o = MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0);
	float dist = max(-o.z, 0.001);
	v_amount = lit * smoothstep(near_fade.x, near_fade.y, dist);
	float s = v_amount > 0.01 ? clamp(dist * min_angular_size, world_size, max_world_size) : 0.0;
	POSITION = PROJECTION_MATRIX * vec4(o.xyz + vec3(VERTEX.xy, 0.0) * s, 1.0);
}

void fragment() {
	float r = length(UV - vec2(0.5)) * 2.0;
	if (r >= 1.0) {
		discard;
	}
	float halo = (1.0 - r) * (1.0 - r);
	ALBEDO = glow_color * glow_intensity * v_amount * (halo * 0.3 + exp(-r * r * 30.0) * 0.7);
}
