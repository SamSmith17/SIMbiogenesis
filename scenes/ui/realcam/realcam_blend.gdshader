shader_type canvas_item;
render_mode unshaded;

// F-052 Real camera match, slice 3: the overlay workspace's blend of the REAL
// frame and the SIM render. Drawn by a ColorRect the size of the image on
// screen (RealCamOverlayView), so UV (0..1, y down) is the image; both
// pictures have the record's aspect, the sim's from the renderer's own lens.
// Both textures are display-referred (sRGB bytes, as the 2D pipeline
// reads them), so the blend is a plain mix in that space.
//
//   mode 0  opacity     sim -> real by `opacity`
//   mode 1  difference  |real - sim| * diff_gain (black where they agree)
//   mode 2  edges       a Sobel of the REAL frame in cyan over the sim
//   mode 3  flicker     sim, real, sim, ... by flicker_phase (< 0.5 = sim)
//   mode 4  swipe       sim left of swipe_x, real right of it, a white line
//
// The pure mirror of the mode ids is RealCamOverlayView.MODES (pinned by the
// selftest, which parses this file's uniforms).

uniform sampler2D real_tex : source_color, filter_linear_mipmap;
uniform sampler2D sim_tex : source_color, filter_linear;
uniform int mode = 0;
uniform float opacity = 0.5;
uniform float swipe_x = 0.5;
uniform float flicker_phase = 0.0;
uniform vec2 real_texel = vec2(0.0005, 0.0005);
uniform bool has_real = true;
uniform vec3 edge_color = vec3(0.0, 0.9, 1.0);
uniform float edge_gain = 4.0;
uniform float diff_gain = 3.0;

float luma(vec3 c) {
	return dot(c, vec3(0.2126, 0.7152, 0.0722));
}

float real_luma(vec2 uv) {
	return luma(texture(real_tex, uv).rgb);
}

void fragment() {
	vec3 sim = texture(sim_tex, UV).rgb;
	vec3 real = has_real ? texture(real_tex, UV).rgb : sim;
	vec3 outc = sim;
	if (mode == 0) {
		outc = mix(sim, real, opacity);
	} else if (mode == 1) {
		outc = clamp(abs(real - sim) * diff_gain, 0.0, 1.0);
	} else if (mode == 2) {
		// One screen pixel at least, so a big photo shown small still has lines.
		vec2 st = max(real_texel, vec2(fwidth(UV.x), fwidth(UV.y)));
		float tl = real_luma(UV + vec2(-st.x, -st.y));
		float tc = real_luma(UV + vec2(0.0, -st.y));
		float tr = real_luma(UV + vec2(st.x, -st.y));
		float ml = real_luma(UV + vec2(-st.x, 0.0));
		float mr = real_luma(UV + vec2(st.x, 0.0));
		float bl = real_luma(UV + vec2(-st.x, st.y));
		float bc = real_luma(UV + vec2(0.0, st.y));
		float br = real_luma(UV + vec2(st.x, st.y));
		float gx = (tr + 2.0 * mr + br) - (tl + 2.0 * ml + bl);
		float gy = (bl + 2.0 * bc + br) - (tl + 2.0 * tc + tr);
		float e = clamp(length(vec2(gx, gy)) * edge_gain, 0.0, 1.0);
		outc = mix(sim, edge_color, has_real ? e * clamp(0.25 + opacity * 0.75, 0.0, 1.0) : 0.0);
	} else if (mode == 3) {
		outc = flicker_phase < 0.5 ? sim : real;
	} else if (mode == 4) {
		outc = UV.x < swipe_x ? sim : real;
		if (abs(UV.x - swipe_x) < max(fwidth(UV.x), 0.0005)) {
			outc = vec3(1.0);
		}
	}
	COLOR = vec4(outc, 1.0);
}
