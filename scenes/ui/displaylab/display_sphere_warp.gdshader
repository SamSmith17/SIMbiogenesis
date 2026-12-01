shader_type canvas_item;
render_mode unshaded;

// F-032 Display Lab Phase 4: the frame ONE projector must show so that the
// spinning map lands on the sphere. Drawn by a ColorRect that fills a bare
// SubViewport of the frame's size; UV (0..1, y down) is the output pixel.
//
// Per pixel: its ray through this projector's lens -> the first hit on the
// sphere -> the map's lat / lon there (tilt, then longitude - spin) -> the
// equirect's colour x this projector's share of the edge blend (all in linear
// light, sRGB-encoded on the way out). Black where the ray misses the sphere
// or the warp gives this projector nothing. The CPU mirror is
// DisplayWarp.frame_image; the maths is in display_warp.gdshaderinc.

#include "res://scenes/ui/globe/globe_eq.gdshaderinc"
#include "res://scenes/ui/displaylab/display_warp.gdshaderinc"

uniform sampler2D eq_tex : filter_linear_mipmap, repeat_enable;
// Which projector this frame is for (0 .. count - 1).
uniform int which = 0;
// false = the plain warped map with no edge blend (what a camera at the lens
// sees; the harness compares that with a Camera3D render).
uniform bool use_blend = true;

void fragment() {
	int wi = clamp(which, 0, MAX_PROJ - 1);
	vec2 pix = vec2(UV.x * 2.0 - 1.0, 1.0 - UV.y * 2.0);
	vec4 l = p_lens[wi];
	vec3 dw = p_bx[wi] * (l.x * (pix.x + l.z)) + p_by[wi] * (l.y * (pix.y + l.w)) - p_bz[wi];
	vec3 o = p_pos[wi] - sphere_centre;
	float qa = max(dot(dw, dw), 0.000001);
	float qb = 2.0 * dot(o, dw);
	float qc = dot(o, o) - sphere_radius * sphere_radius;
	float disc = qb * qb - 4.0 * qa * qc;
	// A miss still gets a direction (the closest approach), so the texture
	// gradients below are defined on every pixel.
	float t = (-qb - sqrt(max(disc, 0.0))) / (2.0 * qa);
	vec3 n = normalize(o + dw * t);
	vec3 texel = globe_eq_sample(eq_tex, warp_map_dir(n, spin_rad)).rgb;
	vec3 x = sphere_centre + n * sphere_radius;
	float total = 0.0;
	float mine = 0.0;
	for (int k = 0; k < MAX_PROJ; k++) {
		if (k < count) {
			float s = warp_uvs(k, x, n).z;
			total += s;
			if (k == wi) {
				mine = s;
			}
		}
	}
	float wgt = 0.0;
	if (total > COVER_EPS) {
		wgt = mine / total;
	}
	if (!use_blend) {
		wgt = 1.0;
	}
	vec3 outc = vec3(0.0);
	if (disc > 0.0 && t > 0.0 && wi < count) {
		outc = warp_linear_to_srgb(warp_srgb_to_linear(texel) * wgt);
	}
	COLOR = vec4(outc, 1.0);
}
