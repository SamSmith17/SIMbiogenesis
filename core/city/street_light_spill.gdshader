shader_type spatial;
// The pool of light a street light leaves on the road, seen from farther than the real lights
// reach (StreetLightRuntime): a flat additive disc fading IN where those fade OUT.
// Depth-tested, so a house or a car stands in front of it. INSTANCE_CUSTOM.x = feeder, .z = how much dimmer a small lamp is.
render_mode unshaded, cull_disabled, shadows_disabled, blend_add, depth_draw_never, fog_disabled;
#include "res://core/city/city_power.gdshaderinc"

global uniform float npc_night;
global uniform vec4 ruin_world;

uniform vec3 glow_color : source_color = vec3(1.0, 0.80, 0.54);
uniform float strength = 0.55;
// Set by StreetLightRuntime from its lights' reach; x = y = 0 shows the disc at any distance.
uniform vec2 fade_in_m = vec2(60.0, 130.0);

varying flat float v_amount;

void vertex() {
	float lit = city_lamp(npc_night) * city_power(INSTANCE_CUSTOM.x) * step(ruin_world.x, 2.0);
	float d = length((MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz);
	v_amount = lit * (fade_in_m.y > 0.0 ? smoothstep(fade_in_m.x, fade_in_m.y, d) : 1.0) * (1.0 - INSTANCE_CUSTOM.z);
	if (v_amount < 0.01) {
		VERTEX = vec3(0.0);
	}
}

void fragment() {
	float r = length(UV - vec2(0.5)) * 2.0;
	if (r >= 1.0) {
		discard;
	}
	float fall = (1.0 - r) * (1.0 - r) / (1.0 + r * r * 5.0);
	ALBEDO = glow_color * (strength * v_amount * fall);
}
