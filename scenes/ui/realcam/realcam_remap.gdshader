shader_type canvas_item;
render_mode unshaded;

// F-052 Real camera match, slice 2: the frame a real camera would record.
// Drawn by a ColorRect that fills the output SubViewport (RealCamRenderer's
// LensSVP); UV (0..1, y down) is the output pixel. The overscan render is the
// LensSVP's CHILD viewport, which the engine draws first, so this never
// samples a stale frame. The maths is in realcam_lens.gdshaderinc; its CPU
// mirror is CameraLens.remap_px + RealCamColor.

#include "res://scenes/ui/realcam/realcam_lens.gdshaderinc"

void fragment() {
	vec2 px = UV * out_size - vec2(0.5);
	// The overscan pixels one output pixel covers here (the local Jacobian
	// scale). Taken before any branch so the derivatives are well defined.
	vec3 here = overscan_uv(cam_ray(px));
	vec2 opx = here.xy * overscan_size;
	float jac = max(length(dFdx(opx)), length(dFdy(opx)));
	vec3 lin = vec3(0.0);
	if (supersample && jac > JACOBIAN_TAP_SCALE) {
		for (int i = 0; i < 4; i++) {
			lin += lens_sample_linear(px + TAPS[i]);
		}
		lin *= 0.25;
	} else {
		lin = lens_sample_linear(px);
	}
	float rho = length(px - c) / max(0.5 * length(out_size), 0.000001);
	COLOR = vec4(linear_to_srgb(grade(lin, rho)), 1.0);
}
