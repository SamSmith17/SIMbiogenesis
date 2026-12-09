shader_type spatial;
// "The hour it got here": the wildfire's arrival map painted on whatever ground the camera sees
// (F-048 slice 8a), like the storm swath's. R = arrival hour since ignition times the mask, G = the
// mask (1 where the fire ever gets), so linear filtering never blends a "never" value in: the
// arrival is R / G. Burnt ground dark, the burning edge (last half hour) orange-red, and ahead of
// it a line for each hour out to 12 with a faint yellow-to-red tint of the time to arrive.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;

uniform sampler2D map_tex : filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform vec2 map_origin = vec2(0.0);
uniform float map_size = 6000.0;
uniform float now_h = 0.0;
uniform float strength : hint_range(0.0, 1.0) = 0.85;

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
	vec2 m = texture(map_tex, uv).rg;
	if (m.g < 0.5) {
		discard;
	}
	float a = m.r / m.g;
	float t = now_h - a;
	vec3 col;
	float al;
	if (t >= 0.0) {
		if (t < 0.5) {
			float k = t / 0.5;
			col = mix(vec3(1.0, 0.35, 0.05), vec3(0.6, 0.12, 0.04), k);
			al = mix(0.95, 0.75, k);
		} else {
			float k = clamp((t - 0.5) / 6.0, 0.0, 1.0);
			col = mix(vec3(0.16, 0.06, 0.04), vec3(0.04, 0.04, 0.04), k);
			al = 0.72;
		}
	} else {
		float r = -t;
		if (r > 12.0) {
			discard;
		}
		col = mix(vec3(1.0, 0.2, 0.05), vec3(1.0, 0.9, 0.2), clamp(r / 12.0, 0.0, 1.0));
		float f = fract(r);
		float fw = max(fwidth(r), 1e-4);
		float line = 1.0 - smoothstep(0.0, 1.5 * fw + 0.02, min(f, 1.0 - f));
		al = 0.14 + 0.75 * line * (1.0 - r / 14.0);
	}
	ALBEDO = col;
	ALPHA = al * strength;
}
