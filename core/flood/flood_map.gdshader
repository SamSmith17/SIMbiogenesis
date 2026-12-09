shader_type spatial;
// "The highest water": a flood's peak depth map painted on whatever ground the camera sees (F-048
// slice 9), like the storm swath's and the wildfire's. R = the deepest the water gets there, metres,
// 0 where it stays dry. Bands: under 0.3 m pale, to 1 m blue, to 2 m deep blue, to 4 m violet, beyond
// that magenta.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;

uniform sampler2D map_tex : filter_nearest, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec2 map_origin = vec2(0.0);
uniform float map_size = 6000.0;
uniform float strength : hint_range(0.0, 1.0) = 0.8;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	vec3 w = (INV_VIEW_MATRIX * vec4(v.xyz / v.w, 1.0)).xyz;
	vec2 uv = (w.xz - map_origin) / map_size;
	if (d <= 0.0 || any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		discard;
	}
	float depth = texture(map_tex, uv).r;
	if (depth < 0.1) {
		discard;
	}
	vec3 col;
	if (depth < 0.3) {
		col = vec3(0.65, 0.85, 1.0);
	} else if (depth < 1.0) {
		col = vec3(0.25, 0.6, 1.0);
	} else if (depth < 2.0) {
		col = vec3(0.08, 0.3, 0.85);
	} else if (depth < 4.0) {
		col = vec3(0.45, 0.2, 0.8);
	} else {
		col = vec3(0.85, 0.1, 0.6);
	}
	ALBEDO = col;
	ALPHA = strength;
}
