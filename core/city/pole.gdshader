shader_type spatial;
// Power poles and street lights (F-058 slice 4a): vertex colours, one material for all.
// INSTANCE_CUSTOM = (feeder, seed 0..1, 0, 0). COLOR.a = 1 on a lamp's lens.
render_mode cull_back, diffuse_burley, specular_schlick_ggx;
#include "res://core/soi/shaders/soi_clip.gdshaderinc"
#include "res://core/city/city_power.gdshaderinc"

global uniform float npc_night;
global uniform float veg_sky_fill;
// x = years since the place was left.
global uniform vec4 ruin_world;

// 0 = a steel tower, which stands.
uniform float lean : hint_range(0.0, 1.0) = 1.0;
uniform float lens_glow : hint_range(0.0, 40.0) = 9.0;
uniform vec3 lens_color : source_color = vec3(1.0, 0.80, 0.54);

varying vec3 v_pos;
varying flat vec2 v_who;

void vertex() {
	v_who = INSTANCE_CUSTOM.xy;
	// After three decades alone a pole starts to lean, some much more than others.
	float old = smoothstep(30.0, 140.0, ruin_world.x) * lean;
	if (old > 0.0) {
		float s = fract(v_who.y * 7.31);
		float a = old * (0.03 + 0.42 * s * s * s);
		float w = v_who.y * TAU;
		vec3 ax = vec3(cos(w), 0.0, sin(w));
		float c = cos(a);
		float n = sin(a);
		VERTEX = VERTEX * c + cross(ax, VERTEX) * n + ax * dot(ax, VERTEX) * (1.0 - c);
		NORMAL = NORMAL * c + cross(ax, NORMAL) * n + ax * dot(ax, NORMAL) * (1.0 - c);
	}
	v_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	soi_clip_fragment(v_pos);
	ALBEDO = COLOR.rgb * (0.86 + 0.28 * fract(v_who.y * 13.7));
	ROUGHNESS = 0.82;
	SPECULAR = 0.3;
	EMISSION = ALBEDO * vec3(0.72, 0.86, 1.0) * (veg_sky_fill * 1.4);
	if (COLOR.a > 0.5) {
		float lit = city_lamp(npc_night) * city_power(v_who.x) * step(ruin_world.x, 2.0);
		EMISSION += lens_color * (lens_glow * lit);
	}
}
