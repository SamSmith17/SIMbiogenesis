shader_type spatial;
render_mode cull_disabled, blend_mix, depth_draw_opaque;

// F-054 slice 10b: one quad. density (0..1) only mixes clear water toward an
// opaque mat. culture_kind picks the pattern: 0 even green, 1 blue-green
// streaks, 2 a red-and-green mat, 3 small lighter discs. Nothing is instanced.
uniform float density : hint_range(0.0, 1.0) = 0.0;
uniform vec4 water_color : source_color = vec4(0.10, 0.22, 0.28, 0.85);
uniform vec4 culture_color : source_color = vec4(0.55, 0.36, 0.18, 1.0);
uniform float culture_kind : hint_range(0.0, 3.0) = 2.0;

float n2(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 uv, float scale) {
	vec2 g = floor(uv * scale);
	vec2 f = fract(uv * scale);
	f = f * f * (3.0 - 2.0 * f);
	float a = n2(g);
	float b = n2(g + vec2(1.0, 0.0));
	float c = n2(g + vec2(0.0, 1.0));
	float d = n2(g + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

vec3 matte_of(vec2 uv, vec3 tint, float kind) {
	if (kind < 0.5) {
		float n = n2(floor(uv * 40.0));
		return tint * mix(0.94, 1.04, n);
	}
	if (kind < 1.5) {
		float band = 0.5 + 0.5 * sin(uv.y * 28.0);
		float n = n2(floor(uv * vec2(10.0, 36.0)));
		vec3 c = mix(tint * 0.78, tint * 1.12, band * 0.7 + n * 0.3);
		c.b = mix(c.b, min(tint.b * 1.25, 1.0), 0.45);
		return c;
	}
	if (kind < 2.5) {
		float m = vnoise(uv, 9.0) * 0.62 + vnoise(uv, 21.0) * 0.38;
		vec3 red = vec3(min(tint.r * 1.35, 1.0), tint.g * 0.42, tint.b * 0.50);
		vec3 green = vec3(tint.r * 0.32, min(tint.g * 1.65, 0.88), tint.b * 0.38);
		return mix(red, green, smoothstep(0.36, 0.64, m));
	}
	vec3 gap = tint * vec3(0.70, 0.78, 0.62);
	vec3 leaf = tint * vec3(1.08, 1.16, 0.80);
	float cover = 0.0;
	for (int i = 0; i < 2; i++) {
		float scale = i == 0 ? 26.0 : 44.0;
		vec2 cell = floor(uv * scale);
		vec2 f = fract(uv * scale) - 0.5;
		vec2 j = vec2(n2(cell + float(i) * 3.0), n2(cell + vec2(19.1, 7.7))) - 0.5;
		float rad = i == 0 ? 0.30 : 0.22;
		cover = max(cover, smoothstep(rad, rad * 0.45, length(f - j * 0.62)));
	}
	return mix(gap, leaf, cover);
}

void fragment() {
	float d = clamp(density, 0.0, 1.0);
	vec3 matte = matte_of(UV, culture_color.rgb, culture_kind);
	ALBEDO = mix(water_color.rgb, matte, d);
	ALPHA = mix(water_color.a, 1.0, d);
	ROUGHNESS = mix(0.08, 0.82, d);
	METALLIC = 0.0;
	SPECULAR = mix(0.55, 0.18, d);
}
