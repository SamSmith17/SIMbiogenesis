shader_type spatial;
// The trim of a house shown as glass in the site report film: door frames, rails and stairs as
// they are, and nothing higher over its floor than a door (rafters, ridge beams, collar ties).
render_mode specular_disabled, cull_back;

const float KEEP_M = 2.2;

varying float v_over;
varying flat vec3 v_col;

void vertex() {
	v_over = VERTEX.y - CUSTOM1.x;
	v_col = COLOR.rgb;
}

void fragment() {
	if (v_over > KEEP_M) {
		discard;
	}
	vec3 c = pow(v_col, vec3(2.2));
	ALBEDO = c;
	ROUGHNESS = 0.88;
	EMISSION = c * 0.12;
}
