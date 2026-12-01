shader_type spatial;
render_mode unshaded, cull_back, fog_disabled, shadows_disabled;

// F-032 Display Lab Phase 4: the studio's sphere in its three globe modes.
//   0 Audience            the map as it should look: equirect at lon - spin.
//   1 Through the lasers  what the projectors' frames add up to: each point
//                         is projected into every frame that lights it and
//                         the frames (already weighted) are summed in linear
//                         light. Where the warp leaves the sphere dark: red.
//   2 Difference          |audience - lasers|: black where they agree.
// The mesh is an unrotated SphereMesh centred on the sphere, so VERTEX is the
// point minus the sphere's centre in the rig's frame. The maths is in
// display_warp.gdshaderinc (CPU mirror: DisplayWarp.reconstruct).

#include "res://scenes/ui/globe/globe_eq.gdshaderinc"
#include "res://scenes/ui/displaylab/display_warp.gdshaderinc"

uniform int mode = 0;
uniform sampler2D eq_tex : source_color, filter_linear_mipmap, repeat_enable;
// The projectors' preview frames (ViewportTextures of display_sphere_warp).
uniform sampler2D frame0 : source_color, filter_linear, repeat_disable;
uniform sampler2D frame1 : source_color, filter_linear, repeat_disable;
uniform sampler2D frame2 : source_color, filter_linear, repeat_disable;
uniform sampler2D frame3 : source_color, filter_linear, repeat_disable;
// Extra spin on the AUDIENCE side only (radians). 0 in use; the harness sets
// it to prove the Difference mode sees a disagreement.
uniform float audience_offset_rad = 0.0;
uniform float diff_gain = 1.0;
// Where the warp puts no light (linear).
uniform vec3 dark_color = vec3(0.55, 0.02, 0.02);

varying vec3 v_local;

void vertex() {
	v_local = VERTEX;
}

vec3 frame_px(int k, vec2 fuv) {
	if (k == 0) {
		return textureLod(frame0, fuv, 0.0).rgb;
	}
	if (k == 1) {
		return textureLod(frame1, fuv, 0.0).rgb;
	}
	if (k == 2) {
		return textureLod(frame2, fuv, 0.0).rgb;
	}
	return textureLod(frame3, fuv, 0.0).rgb;
}

void fragment() {
	vec3 n = normalize(v_local);
	vec3 aud = globe_eq_sample(eq_tex, warp_map_dir(n, spin_rad + audience_offset_rad)).rgb;
	vec3 x = sphere_centre + n * sphere_radius;
	vec3 las = vec3(0.0);
	float total = 0.0;
	for (int k = 0; k < MAX_PROJ; k++) {
		if (k < count) {
			vec3 us = warp_uvs(k, x, n);
			if (us.z > 0.0) {
				total += us.z;
				las += frame_px(k, vec2(us.x * 0.5 + 0.5, 0.5 - us.y * 0.5));
			}
		}
	}
	vec3 outc = aud;
	if (mode == 1) {
		outc = las;
	} else if (mode == 2) {
		outc = abs(aud - las) * max(diff_gain, 0.0);
	}
	if (mode != 0 && total <= COVER_EPS) {
		outc = dark_color;
	}
	ALBEDO = outc;
}
