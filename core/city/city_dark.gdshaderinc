// The houses on a feeder that is cut (F-058 slice 6): a small map of their footprints,
// 0 = no power, read only while something is cut (city_dark_rect.w). GridTown.dark_map.
global uniform sampler2D city_dark_tex : filter_nearest, repeat_disable;
global uniform vec4 city_dark_rect;   // x0, z0, side (m), on

float city_lit(vec2 xz) {
	if (city_dark_rect.w < 0.5) {
		return 1.0;
	}
	vec2 uv = (xz - city_dark_rect.xy) / city_dark_rect.z;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		return 1.0;
	}
	return textureLod(city_dark_tex, uv, 0.0).r;
}
