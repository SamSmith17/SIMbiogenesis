// Snow on land (core/globe/globe_snow.gd, GlobeSnow; the numbers are its own,
// and globe_selftest reads them back). Two months and the weight between them,
// half a degree a cell, read as a smooth field; the edge of the snow is broken
// into patches, so it reads as snow lying here and not there, not as cells.
// Include after globe_eq.gdshaderinc and globe_ocean.gdshaderinc.

const float SNW_FADE_NEAR = 0.030;
const float SNW_FADE_FAR = 0.150;
const float SNW_LAT_BOTTOM = -60.0;

uniform bool has_snow = false;
uniform sampler2D snow_a : filter_linear, repeat_enable;
uniform sampler2D snow_b : filter_linear, repeat_enable;
uniform sampler2D snow_land : filter_linear, repeat_enable;
uniform float snow_step = 5.0;
uniform float snow_mix = 0.0;
uniform vec3 snow_color : source_color = vec3(0.90, 0.92, 0.95);

// Snow in shade is this much of snow in the light (bluer, as under a sky),
// and the most of a wood's snow its trees hide.
const vec3 SNW_SHADE = vec3(0.60, 0.71, 0.90);
const float SNW_CANOPY = 0.42;

// How white the ground is, 0..1. photo: the ground's own colour. wood: how
// much of it is trees standing out of the snow, out.
float snow_amount(vec3 n, vec3 photo, out float wood) {
	wood = 0.0;
	float lat = degrees(asin(clamp(n.y, -1.0, 1.0)));
	if (lat < SNW_LAT_BOTTOM + 1.0) {
		return 0.0;
	}
	vec2 uv = vec2(atan(n.x, n.z) / (2.0 * PI) + 0.5, clamp((90.0 - lat) / 150.0, 0.004, 0.996));
	float unit = 255.0 * snow_step / 100.0;
	float a = mix(globe_bicubic(snow_a, uv).r, globe_bicubic(snow_b, uv).r, snow_mix) * unit;
	if (a < 0.02) {
		return 0.0;
	}
	float land = globe_bicubic(snow_land, uv).r * unit;
	// The coast: the ocean's own mask where it is loaded, else the land share.
	float sea = has_ocean ? ocean_sample(n).x : 1.0 - smoothstep(0.35, 0.6, land);
	float shore = (1.0 - sea) * smoothstep(0.04, 0.25, land);
	// The mask is 5 km; along a coast the photo itself knows what is water.
	shore *= 1.0 - smoothstep(0.004, 0.02, photo.b - photo.r * 1.1) * (1.0 - smoothstep(0.90, 1.0, land));
	if (shore <= 0.0) {
		return 0.0;
	}
	float ragged = (globe_fbm3(n * 260.0) - 0.5) * 1.1 * (1.0 - abs(2.0 * a - 1.0));
	float w = smoothstep(0.22, 0.78, a + ragged);
	// Woods stand dark out of the snow; open ground and ice do not. A wide
	// step: a wood thins out into open land.
	float green = photo.g - 0.5 * (photo.r + photo.b);
	float l = dot(photo, vec3(0.299, 0.587, 0.114));
	wood = smoothstep(-0.004, 0.036, green) * (1.0 - smoothstep(0.05, 0.22, l));
	return w * shore;
}

// The snowed ground's colour. photo: the ground's own colour here; soft: the
// same picture blurred, so photo against soft is the land's own light and
// shade (slopes, rivers, clearings), which the snow keeps: lit snow is white,
// shaded snow bluer. In a wood the trees show through, darker where the
// picture is.
vec3 snow_look(vec3 photo, vec3 soft, float wood) {
	float l = dot(photo, vec3(0.299, 0.587, 0.114));
	float ls = dot(soft, vec3(0.299, 0.587, 0.114));
	float relief = clamp((l - ls) / (ls + 0.02) * 1.5, -1.0, 1.0);
	float tone = mix(0.80, 1.0, smoothstep(0.012, 0.22, l)) + 0.24 * relief;
	vec3 snow = snow_color * mix(SNW_SHADE, vec3(1.0), smoothstep(0.42, 0.98, tone));
	// Conifers in winter: the picture's summer olive, greyer and cooler.
	vec3 trees = mix(vec3(l), photo, 0.55) * vec3(1.05, 1.40, 1.32) + vec3(0.010, 0.016, 0.016);
	return mix(snow, trees, wood * clamp(SNW_CANOPY * (0.82 - 0.9 * relief), 0.10, 0.66));
}
