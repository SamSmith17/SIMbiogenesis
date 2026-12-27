shader_type spatial;
// The weather shell just above the ground: clouds from an infrared mosaic
// (equirect, gray + alpha: higher gray = colder = higher cloud top, mapped
// to cover through gray_lo..gray_hi) lit by the Sun, and rain (an RGBA
// colour-ramped image, transparent where dry) drawn over them. Both fade out
// as the camera comes down below the cloud deck. The equirect seam at ±180°
// samples with the gradient of a seam-free copy of u, so mip selection does
// not draw a line down the antimeridian.
render_mode unshaded, blend_mix, cull_back, depth_draw_never, shadows_disabled;
#include "res://scenes/ui/globe/globe_eq.gdshaderinc"

uniform sampler2D cloud_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D rain_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool has_clouds = false;
uniform bool has_rain = false;
uniform float cloud_opacity = 0.92;
uniform float rain_opacity = 0.85;
uniform float gray_lo = 0.30;
uniform float gray_hi = 0.66;
uniform vec3 sun_dir = vec3(0.0, 0.0, 1.0);

varying vec3 w_pos;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 n = normalize(w_pos);
	float cam_alt = length(CAMERA_POSITION_WORLD) - 1.0;
	float ndl = dot(n, normalize(sun_dir));
	float lit = smoothstep(-0.12, 0.2, ndl);
	vec3 col = vec3(0.0);
	float a = 0.0;
	if (has_clouds) {
		// Close up a 10 km pixel is a big soft step: break its edges up.
		vec4 c = globe_eq_sample_smooth(cloud_tex, n, vec2(0.0));
		float near = 1.0 - smoothstep(0.25, 0.9, globe_eq_texels(cloud_tex, n));
		float g = c.r;
		if (near > 0.0 && c.a > 0.0) {
			// Only where there is cloud to fray: on the thinnest veils the
			// noise alone crossed the threshold and drew specks.
			g += (globe_fbm3(n * 620.0) - 0.5) * 0.26 * near * smoothstep(gray_lo + 0.02, gray_lo + 0.20, g);
		}
		float cover = smoothstep(gray_lo, gray_hi, g) * c.a;
		float fade = smoothstep(0.003, 0.012, cam_alt);
		// The ground's own light (globe_surface): white by day, warm under a
		// low Sun, the sky's blue past the terminator, a deep blue at night.
		vec3 tone = mix(vec3(0.40, 0.55, 1.0), vec3(1.0, 0.80, 0.62), smoothstep(-0.10, 0.07, ndl));
		tone = mix(tone, vec3(1.0), smoothstep(0.02, 0.24, ndl));
		// Colder tops stand higher: the slope between here and a step toward
		// the Sun shades the side turned away, and low cloud is a little
		// greyer than the high tops.
		vec3 s_dir = normalize(sun_dir);
		vec3 toward = s_dir - n * ndl;
		vec3 n_s = normalize(n + toward / max(length(toward), 0.05) * 0.009);
		vec4 c_s = globe_eq_sample(cloud_tex, n_s);
		float slope = (c.r - mix(c.r, c_s.r, c_s.a)) * smoothstep(0.02, 0.35, length(toward));
		float relief = clamp(1.0 + slope * 1.5, 0.66, 1.08) * mix(0.80, 1.0, smoothstep(gray_lo, gray_hi + 0.12, c.r));
		vec3 cc = tone * lit * relief * mix(vec3(0.90, 0.95, 1.06), vec3(1.0), smoothstep(0.7, 1.0, relief)) + vec3(0.016, 0.024, 0.045) * (1.0 - lit);
		col = cc;
		a = cover * cloud_opacity * fade;
	}
	if (has_rain) {
		// The rain picture is 0.1 degrees a pixel. Up close it is read as a
		// smooth field whose edges wander by part of a pixel.
		float rnear = 1.0 - smoothstep(0.25, 0.9, globe_eq_texels(rain_tex, n));
		vec2 warp = vec2(0.0);
		float fray = 1.0;
		if (rnear > 0.0) {
			warp = (vec2(globe_fbm3(n * 700.0), globe_fbm3(n * 700.0 + 41.0)) - 0.5) * 2.4 * rnear;
			fray = mix(1.0, 0.72 + 0.56 * globe_fbm3(n * 1900.0 + 9.0), rnear);
		}
		vec4 r = globe_eq_sample_smooth(rain_tex, n, warp);
		float ra = min(1.0, smoothstep(0.12 * rnear, 1.0 - 0.25 * rnear, r.a) * fray) * rain_opacity * smoothstep(0.0016, 0.005, cam_alt);
		vec3 rc = r.rgb * mix(0.55, 1.0, lit);
		col = mix(col * a, rc, ra) / max(a + ra * (1.0 - a), 1e-4);
		a = a + ra * (1.0 - a);
	}
	ALBEDO = col;
	ALPHA = a;
}
