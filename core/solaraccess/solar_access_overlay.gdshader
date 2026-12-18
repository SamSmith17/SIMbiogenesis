shader_type spatial;
// A sun and shade study painted on the world (SolarAccessOverlay). A full-screen quad that reads the
// depth buffer, so the colour sits exactly on the surface. Each point of the study knows its height: a
// pixel only takes the colour of a point at its own height, so a roof's colour never lands on the ground
// under the eaves, on a wall or in a tree's crown.
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, depth_test_disabled, fog_disabled, shadows_disabled;

uniform sampler2D data_tex : filter_nearest, repeat_disable; // energy (< 0 = nothing), access, hours, height
uniform sampler2D ramp_tex : source_color, filter_linear, repeat_disable;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest, repeat_disable;
uniform bool has_data = false;
uniform vec3 centre = vec3(0.0);
uniform float size_m = 100.0;
uniform int points = 1;
uniform int layer = 0;          // 0 energy, 1 hours, 2 access
uniform float top = 1.0;
uniform float fade_below = 0.0; // share of top under which the colour steps back
uniform float strength : hint_range(0.0, 1.0) = 0.8;
uniform int spot_count = 0;
uniform int spot_sel = -1;
uniform vec4 spots[12];         // x, z, width, depth
uniform float spot_y[12];

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

vec4 over(vec4 under, vec4 c) {
	float a = c.a + under.a * (1.0 - c.a);
	return vec4(a > 0.0 ? (c.rgb * c.a + under.rgb * under.a * (1.0 - c.a)) / a : vec3(0.0), a);
}

void fragment() {
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 v = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	vec3 w = (INV_VIEW_MATRIX * vec4(v.xyz / v.w, 1.0)).xyz;
	vec2 rel = w.xz - centre.xz;
	vec2 edge = abs(rel) - size_m * 0.5;
	float out_by = max(edge.x, edge.y);
	float px = max(length(v.xyz / v.w) * 0.0015, 0.02);
	if (d <= 0.0 || out_by > px * 2.0) {
		discard;
	}
	vec4 c = vec4(0.0);
	if (has_data && out_by < 0.0) {
		float cell = size_m / float(points);
		float tol = min(0.25 + 0.75 * cell, 1.2);
		vec2 t = (rel / size_m + 0.5) * float(points) - 0.5;
		ivec2 b = ivec2(floor(t));
		vec2 f = t - vec2(b);
		float ws = 0.0;
		float val = 0.0;
		for (int k = 0; k < 4; k++) {
			ivec2 o = ivec2(k & 1, k >> 1);
			vec4 s = texelFetch(data_tex, clamp(b + o, ivec2(0), ivec2(points - 1)), 0);
			float near = 1.0 - smoothstep(tol * 0.7, tol, abs(s.a + centre.y - w.y));
			float wk = (o.x == 1 ? f.x : 1.0 - f.x) * (o.y == 1 ? f.y : 1.0 - f.y) * near * (s.r < 0.0 ? 0.0 : 1.0);
			ws += wk;
			val += wk * (layer == 0 ? s.r : (layer == 1 ? s.b : s.g));
		}
		if (ws > 1e-4) {
			float x = clamp(val / ws / top, 0.0, 1.0);
			c = vec4(texture(ramp_tex, vec2(x * 0.996 + 0.002, 0.5)).rgb, strength * smoothstep(0.0, 0.35, ws));
			if (x < fade_below) {
				c.a *= 0.18;
			}
		}
	} else if (!has_data && out_by < 0.0) {
		c = vec4(1.0, 0.82, 0.25, 0.10);
	}
	for (int k = 0; k < spot_count; k++) {
		vec2 q = abs(w.xz - spots[k].xy) - spots[k].zw * 0.5;
		float o = max(q.x, q.y);
		float line = max(px * 1.6, 0.05);
		if (o < line && o > -line && abs(w.y - spot_y[k]) < 2.5) {
			c = over(c, vec4(k == spot_sel ? vec3(1.0) : vec3(0.05, 0.07, 0.12), 0.95));
		}
	}
	if (out_by > -px * 2.0) {
		c = over(c, vec4(1.0, 0.86, 0.35, 0.95));
	}
	if (c.a <= 0.0) {
		discard;
	}
	ALBEDO = c.rgb;
	ALPHA = c.a;
}
