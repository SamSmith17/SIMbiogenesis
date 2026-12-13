// F-052 Real camera match, slice 2: the lens remap shared by realcam_remap
// (and, in slice 7, the cube-face shader). The GPU half of
// core/realcam/camera_lens.gd (theta_lut / remap_px), realcam_overscan.gd and
// realcam_color.gd: edit both, the realcam selftest reads LUT_N, THETA_LIMIT,
// JACOBIAN_TAP_SCALE, GAIN_MAX, LUMA, OUTSIDE_COLOR and the uniform names
// out of this file as text (nothing headless compiles a shader).
//
// WHAT IT DOES. A ColorRect fills the output SubViewport. For each output
// pixel (OpenCV pixel-centre convention, px = UV * out_size - 0.5, integer
// coordinates are pixel centres) it
//   1. finds the ray through the real lens: rd = |px - c| / f, then theta by
//      the 1024-sample LUT (CameraLens.lut(), a FORMAT_RF texture, r_d from 0
//      to rd_max), then the unit ray in the LENS frame (x right, y down,
//      z forward);
//   2. looks that ray up in the OVERSCAN image, a plain pinhole of focal f_o
//      centred on the lens axis: pixel = (overscan_size - 1) / 2 + f_o * xy / z;
//   3. decodes sRGB to linear light, averages four rotated-grid taps where
//      the local Jacobian scale (overscan pixels per output pixel) is above
//      JACOBIAN_TAP_SCALE (the fisheye edge minifies, ViewportTextures have
//      no mipmaps), applies vignette, exposure, white balance and
//      saturation in linear light, and encodes back to sRGB.
// BLACK outside the overscan image and for any ray past max theta (r_d beyond
// rd_max, or theta at or past 90 degrees: the overscan is rectilinear).

// LUT samples (CameraLens.LUT_N).
const int LUT_N = 1024;
// theta at or past this is not in a rectilinear overscan (CameraLens._overscan_of).
const float THETA_LIMIT = 1.5707963;
// Taps are taken where the overscan moves this many pixels per output pixel.
const float JACOBIAN_TAP_SCALE = 1.5;
// Vignette gain ceiling (RealCamColor.GAIN_MAX).
const float GAIN_MAX = 1.5;
// Rec.709 luma (RealCamColor.LUMA).
const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
// What a pixel outside the overscan, or past max theta, shows.
const vec3 OUTSIDE_COLOR = vec3(0.0, 0.0, 0.0);
// Rotated-grid supersample offsets, output pixels.
const vec2 TAPS[4] = vec2[4](vec2(0.125, 0.375), vec2(-0.375, 0.125), vec2(-0.125, -0.375), vec2(0.375, -0.125));

// The overscan render (sRGB, LDR) and the theta-by-r_d LUT (1024 x 1, red).
uniform sampler2D overscan : filter_linear, repeat_disable;
uniform sampler2D lut : filter_nearest, repeat_disable;
// The output image (pixels), focal length (pixels) and principal point (pixel
// coordinates, centres at integers).
uniform vec2 out_size = vec2(1920.0, 1080.0);
uniform float f = 1000.0;
uniform vec2 c = vec2(959.5, 539.5);
// The overscan pinhole's focal length and size (pixels).
uniform float f_o = 1000.0;
uniform vec2 overscan_size = vec2(1920.0, 1080.0);
// r_d at the last LUT sample (CameraLens.lut_rd_max()).
uniform float rd_max = 1.0;
// Vignette: gain = 1 + v1 rho^2 + v2 rho^4 + v3 rho^6, rho = distance from the
// principal point over the half diagonal.
uniform float v1 = 0.0;
uniform float v2 = 0.0;
uniform float v3 = 0.0;
// Exposure in stops, white balance gains (RealCamColor.wb_gains), saturation.
uniform float exposure = 0.0;
uniform vec3 wb_gain = vec3(1.0, 1.0, 1.0);
uniform float saturation = 1.0;
uniform bool supersample = true;

vec3 srgb_to_linear(vec3 col) {
	col = max(col, vec3(0.0));
	vec3 hi = pow((col + vec3(0.055)) / 1.055, vec3(2.4));
	vec3 lo = col / 12.92;
	return mix(lo, hi, step(vec3(0.04045), col));
}

vec3 linear_to_srgb(vec3 col) {
	col = clamp(col, vec3(0.0), vec3(1.0));
	// The base of every pow() is clamped above zero.
	vec3 hi = 1.055 * pow(max(col, vec3(0.0000001)), vec3(1.0 / 2.4)) - vec3(0.055);
	vec3 lo = col * 12.92;
	return mix(lo, hi, step(vec3(0.0031308), col));
}

// theta (radians) for a normalised radius, linear between LUT samples. The
// CPU mirror is CameraLens.theta_lut.
float lens_theta(float rd) {
	float x = min(rd / max(rd_max, 0.0000001), 1.0) * float(LUT_N - 1);
	int i = min(int(x), LUT_N - 2);
	float fr = x - float(i);
	float t0 = texelFetch(lut, ivec2(i, 0), 0).r;
	float t1 = texelFetch(lut, ivec2(i + 1, 0), 0).r;
	return mix(t0, t1, fr);
}

// The unit ray (lens frame, z forward) of an output pixel; w = 1 when the
// lens can see it, 0 when r_d is past the LUT's end or theta is past 90 degrees.
vec4 cam_ray(vec2 px) {
	vec2 d = (px - c) / f;
	float rd = length(d);
	if (rd < 0.000001) {
		return vec4(0.0, 0.0, 1.0, 1.0);
	}
	float theta = lens_theta(rd);
	float seen = 0.0;
	if (rd <= rd_max * 1.000001 && theta < THETA_LIMIT) {
		seen = 1.0;
	}
	return vec4((d / rd) * sin(theta), cos(theta), seen);
}

// The same ray with NO 90 degree limit, for the cube render (slice 7): w = 1
// whenever r_d is inside the LUT (the lens can see it, past 90 degrees too).
vec4 cam_ray_full(vec2 px) {
	vec2 d = (px - c) / f;
	float rd = length(d);
	if (rd < 0.000001) {
		return vec4(0.0, 0.0, 1.0, 1.0);
	}
	float theta = lens_theta(rd);
	float seen = 0.0;
	if (rd <= rd_max * 1.000001) {
		seen = 1.0;
	}
	return vec4((d / rd) * sin(theta), cos(theta), seen);
}

// The overscan texture coordinate of a lens ray (the overscan pixel is
// (overscan_size - 1) / 2 + f_o * xy / z, CameraLens._overscan_of); z = 1 when
// the ray is seen AND lands inside the overscan image, else 0.
vec3 overscan_uv(vec4 ray) {
	if (ray.w < 0.5 || ray.z <= 0.000001) {
		return vec3(0.0);
	}
	vec2 opx = (overscan_size - vec2(1.0)) * 0.5 + f_o * ray.xy / ray.z;
	vec2 uv = (opx + vec2(0.5)) / overscan_size;
	float inside = 0.0;
	if (uv.x >= 0.0 && uv.x <= 1.0 && uv.y >= 0.0 && uv.y <= 1.0) {
		inside = 1.0;
	}
	return vec3(uv, inside);
}

// The linear-light colour the lens sees at an output pixel (black outside).
vec3 lens_sample_linear(vec2 px) {
	vec3 uvi = overscan_uv(cam_ray(px));
	if (uvi.z < 0.5) {
		return OUTSIDE_COLOR;
	}
	return srgb_to_linear(textureLod(overscan, uvi.xy, 0.0).rgb);
}

// The Adobe lens-profile polynomial, clamped to [0, GAIN_MAX].
float vignette(float rho) {
	float r2 = rho * rho;
	return clamp(1.0 + r2 * (v1 + r2 * (v2 + r2 * v3)), 0.0, GAIN_MAX);
}

// Vignette, exposure x 2^EV, white balance, saturation about luma, clamp
// (RealCamColor.apply with the vignette gain in front).
vec3 grade(vec3 lin, float rho) {
	vec3 col = lin * vignette(rho) * exp2(exposure) * wb_gain;
	float y = dot(col, LUMA);
	col = vec3(y) + (col - vec3(y)) * saturation;
	return clamp(col, vec3(0.0), vec3(1.0));
}
