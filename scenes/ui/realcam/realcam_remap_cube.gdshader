shader_type canvas_item;
render_mode unshaded;

// F-052 Real camera match, slice 7: the cube render. The frame a real camera
// would record, drawn from FIVE (or six) square pinhole faces instead of one
// rectilinear overscan, for lenses past about 150 degrees or whose overscan the
// cap would starve (RealCamOverscan.plan use_cube). Drawn by a ColorRect that
// fills the output SubViewport (RealCamRenderer's LensSVP), whose CHILD
// viewports are the faces; the engine draws children first, so this never
// samples a stale face. Its CPU mirror is core/realcam/realcam_cube.gd
// (RealCamCube): the selftest PARSES OVERLAP_DEG, the face ids, the face axes
// and the two tangents out of this file as text. Edit both.
//
// Directions here are in the VIEW frame: x right, y UP, z forward. The lens
// frame of cam_ray_full() has y DOWN, so view = (x, -y, z).
//
// A face is a pinhole of half-angle 45 + OVERLAP_DEG: a = d.rt / d.fw and
// b = d.up / d.fw run from -face_tan_out to +face_tan_out across it, and
// uv = (0.5 + 0.5 a / T, 0.5 - 0.5 b / T). The feather weight of a face is 1
// while max(|a|, |b|) <= face_tan_in and falls to 0 (smoothstep) at face_tan_out;
// the weights of the faces that cover a ray are divided by their sum, so they
// add up to exactly 1. A ray no face covers, or one the lens cannot see (r_d
// past the LUT), is black.

#include "res://scenes/ui/realcam/realcam_lens.gdshaderinc"

// The overlap each face gets past its 90 degree core (RealCamCube.OVERLAP_DEG).
const float OVERLAP_DEG = 5.0;
// Face ids (RealCamCube.FACE_*): the uniform sampler names follow them.
const int FACE_FRONT = 0;
const int FACE_LEFT = 1;
const int FACE_RIGHT = 2;
const int FACE_UP = 3;
const int FACE_DOWN = 4;
const int FACE_BACK = 5;
const int FACE_COUNT = 6;
// Per face, in the view frame (RealCamCube.AXES): forward, right, up.
const vec3 FACE_FW[6] = vec3[6](
	vec3(0.0, 0.0, 1.0), vec3(-1.0, 0.0, 0.0), vec3(1.0, 0.0, 0.0),
	vec3(0.0, 1.0, 0.0), vec3(0.0, -1.0, 0.0), vec3(0.0, 0.0, -1.0));
const vec3 FACE_RT[6] = vec3[6](
	vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(0.0, 0.0, -1.0),
	vec3(1.0, 0.0, 0.0), vec3(1.0, 0.0, 0.0), vec3(-1.0, 0.0, 0.0));
const vec3 FACE_UPV[6] = vec3[6](
	vec3(0.0, 1.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 1.0, 0.0),
	vec3(0.0, 0.0, -1.0), vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0));

// The faces (sRGB, LDR), square, each 90 + 2 * OVERLAP_DEG degrees wide.
uniform sampler2D face_front : filter_linear, repeat_disable;
uniform sampler2D face_left : filter_linear, repeat_disable;
uniform sampler2D face_right : filter_linear, repeat_disable;
uniform sampler2D face_up : filter_linear, repeat_disable;
uniform sampler2D face_down : filter_linear, repeat_disable;
uniform sampler2D face_back : filter_linear, repeat_disable;
// Whether the back face exists (the plan adds it past RealCamCube.BACK_FACE_THETA_DEG).
uniform bool has_back = false;
// tan(45 + OVERLAP_DEG) and tan(45 - OVERLAP_DEG) (RealCamCube.tan_outer / tan_inner).
uniform float face_tan_out = 1.19175359259;
uniform float face_tan_in = 0.83909963119;
// A face's focal length, pixels: (face side / 2) / face_tan_out.
uniform float face_f = 1000.0;

// The face a view-frame direction is dominant in (RealCamCube.face_of; ties go
// z, then x, then y).
int dominant_face(vec3 d) {
	vec3 a = abs(d);
	if (a.z >= a.x && a.z >= a.y) {
		return d.z >= 0.0 ? FACE_FRONT : FACE_BACK;
	}
	if (a.x >= a.y) {
		return d.x >= 0.0 ? FACE_RIGHT : FACE_LEFT;
	}
	return d.y >= 0.0 ? FACE_UP : FACE_DOWN;
}

// xy = the face texture coordinate of a direction, z = its feather weight
// (RealCamCube.face_uv / raw_weight); all 0 behind the face.
vec3 face_uv_weight(int face, vec3 d) {
	float fw = dot(d, FACE_FW[face]);
	if (fw <= 0.000000000001) {
		return vec3(0.0);
	}
	float a = dot(d, FACE_RT[face]) / fw;
	float b = dot(d, FACE_UPV[face]) / fw;
	float e = max(abs(a), abs(b));
	float t = clamp((face_tan_out - e) / (face_tan_out - face_tan_in), 0.0, 1.0);
	float w = t * t * (3.0 - 2.0 * t);
	return vec3(0.5 + 0.5 * a / face_tan_out, 0.5 - 0.5 * b / face_tan_out, w);
}

vec3 face_texel(int face, vec2 uv) {
	if (face == FACE_FRONT) {
		return textureLod(face_front, uv, 0.0).rgb;
	}
	if (face == FACE_LEFT) {
		return textureLod(face_left, uv, 0.0).rgb;
	}
	if (face == FACE_RIGHT) {
		return textureLod(face_right, uv, 0.0).rgb;
	}
	if (face == FACE_UP) {
		return textureLod(face_up, uv, 0.0).rgb;
	}
	if (face == FACE_DOWN) {
		return textureLod(face_down, uv, 0.0).rgb;
	}
	return textureLod(face_back, uv, 0.0).rgb;
}

// The linear-light colour a lens ray sees: the feather-weighted mean of every
// face that covers it (black when the lens cannot see it or no face does).
vec3 cube_ray_linear(vec4 ray) {
	if (ray.w < 0.5) {
		return OUTSIDE_COLOR;
	}
	vec3 d = vec3(ray.x, -ray.y, ray.z);
	vec3 acc = vec3(0.0);
	float wsum = 0.0;
	for (int i = 0; i < FACE_COUNT; i++) {
		if (i == FACE_BACK && !has_back) {
			break;
		}
		vec3 uw = face_uv_weight(i, d);
		if (uw.z > 0.0) {
			acc += uw.z * srgb_to_linear(face_texel(i, uw.xy));
			wsum += uw.z;
		}
	}
	if (wsum <= 0.000000000001) {
		return OUTSIDE_COLOR;
	}
	return acc / wsum;
}

void fragment() {
	vec2 px = UV * out_size - vec2(0.5);
	// How many face pixels one output pixel covers here, taken before any branch
	// so the derivatives are defined (a face pixel is 1 / face_f rad at its centre).
	vec4 ray = cam_ray_full(px);
	float ang = max(length(dFdx(ray.xyz)), length(dFdy(ray.xyz)));
	float jac = ang * face_f;
	vec3 lin = vec3(0.0);
	if (supersample && jac > JACOBIAN_TAP_SCALE) {
		for (int i = 0; i < 4; i++) {
			lin += cube_ray_linear(cam_ray_full(px + TAPS[i]));
		}
		lin *= 0.25;
	} else {
		lin = cube_ray_linear(ray);
	}
	float rho = length(px - c) / max(0.5 * length(out_size), 0.000001);
	COLOR = vec4(linear_to_srgb(grade(lin, rho)), 1.0);
}
