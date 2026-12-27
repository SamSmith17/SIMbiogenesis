shader_type spatial;
// The atmosphere's glow, drawn on the BACK faces of a shell round the globe
// (additive, no depth write). Each pixel's view ray is followed to its
// closest approach to the Earth's centre; the glow is the air there (a dense
// layer of scale height scale_h, in Earth radii, and a thin one), blue where that point
// is sunlit, orange across the terminator. From inside the shell (a low
// camera) the same rule draws a sky that is brightest at the horizon.
render_mode unshaded, blend_add, cull_front, depth_draw_never;

uniform vec3 sun_dir = vec3(0.0, 0.0, 1.0);
uniform float scale_h = 0.012;
uniform float strength = 0.9;

varying vec3 w_pos;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 cam = CAMERA_POSITION_WORLD;
	vec3 d = normalize(w_pos - cam);
	float t = max(0.0, -dot(cam, d));
	vec3 cp = cam + d * t;
	float h = max(length(cp) - 1.0, 0.0);
	// Two layers: the dense air at the ground, a thin bright line that is
	// nearly white, and the thin air above it, a fainter and deeper blue that
	// is gone before the shell ends.
	float low = exp(-h / (scale_h * 0.55));
	float thin = clamp(1.0 - h / 0.060, 0.0, 1.0);
	float high = thin * thin * thin;
	float s = dot(normalize(cp), normalize(sun_dir));
	float day = smoothstep(-0.28, 0.22, s);
	vec3 c = mix(vec3(0.15, 0.34, 1.0), vec3(0.46, 0.68, 1.0), low);
	float low_sun = 1.0 - smoothstep(0.0, 0.34, abs(s));
	c = mix(c, vec3(1.0, 0.45, 0.16), low_sun * low_sun * 0.75);
	// The night limb keeps a trace of airglow, so the dark side has an edge.
	ALBEDO = c * day * (0.78 * low + 0.22 * high) * strength
		+ vec3(0.004, 0.009, 0.020) * low * (1.0 - day);
}
