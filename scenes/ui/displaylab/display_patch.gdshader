shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// F-032 Display Lab: a projector's picture on the surface it faces (the
// patch mesh DisplayLabRuntime lays 5 mm off the wall). Additive: projected
// light ADDS to whatever lights the wall, so it washes out by day. UV = the
// picture; UV2.x = DisplayPhoto.patch_emission(lux) at that vertex (the
// simplified lux of DisplayThrow, so the far side of a keystoned picture is
// dimmer); `gain` = brightness x time-of-day exposure, 0 when switched off.
// fog_disabled: Godot fogs unshaded additive quads too (the camp-glow lesson).

uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float gain = 1.0;
// Soft edge, as a share of the picture (keeps the outline from shimmering).
uniform float edge = 0.004;
// A projector's black is not black (contrast is finite).
uniform float black = 0.003;

varying float v_emit;

void vertex() {
	v_emit = UV2.x;
}

void fragment() {
	vec3 px = texture(tex, UV).rgb + vec3(max(black, 0.0));
	float w = max(edge, 0.0001);
	vec2 a = smoothstep(vec2(0.0), vec2(w), UV);
	vec2 b = smoothstep(vec2(0.0), vec2(w), vec2(1.0) - UV);
	ALBEDO = px * max(v_emit, 0.0) * max(gain, 0.0) * a.x * a.y * b.x * b.y;
}
