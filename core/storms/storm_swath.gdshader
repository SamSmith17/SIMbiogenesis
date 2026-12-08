shader_type spatial;
// The strongest-wind map painted on whatever ground the camera sees (F-048 slice 6a). A full-screen
// quad that reads the depth buffer: the colour sits exactly on the surface at any terrain detail. (A
// draped mesh with 40 m squares sank into every hill.) No fog: fog tints the empty parts of the map.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;

uniform sampler2D map_tex : source_color, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec2 map_centre = vec2(0.0);
uniform float map_half_m = 2000.0;
uniform float strength : hint_range(0.0, 1.0) = 0.75;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	vec3 w = (INV_VIEW_MATRIX * vec4(v.xyz / v.w, 1.0)).xyz;
	vec2 uv = (w.xz - map_centre) / (2.0 * map_half_m) + 0.5;
	if (d <= 0.0 || any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		discard;
	}
	vec4 c = texture(map_tex, uv);
	ALBEDO = c.rgb;
	ALPHA = c.a * strength;
}
