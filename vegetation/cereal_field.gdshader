shader_type spatial;
render_mode cull_disabled, diffuse_burley;

// Wheat, barley and rye on a field polygon (F-054 slice 8a): the carpet under
// the clumps (FieldRowRuntime.sheet_mesh, one per 32 m square). The blades are stripes in the
// fragment, the grain heads are hashed cells near the tip, and the wind is the
// shared vegetation wind on the sheet's height. Mesh contract (same as the
// terrace canopy): UV = world XZ, UV2.y = 0 at the ground and 1 at the tip,
// UV2.x = 1 on the sides.

#include "res://vegetation/wind_vertex.gdshaderinc"

uniform float growth : hint_range(0.0, 1.0) = 0.0;
uniform float ripe : hint_range(0.0, 1.0) = 0.0;
uniform float blade_h = 0.9;
// 0 wheat (awns), 1 barley (heavy head), 2 rye (long sparse head).
uniform float cereal_form = 0.0;
uniform vec3 young : source_color = vec3(0.38, 0.56, 0.22);
uniform vec3 ripe_color : source_color = vec3(0.86, 0.70, 0.22);

varying float v_tip;
varying float v_side;
varying float v_sheen;

float cf_hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float cf_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(cf_hash(i), cf_hash(i + vec2(1.0, 0.0)), u.x),
		mix(cf_hash(i + vec2(0.0, 1.0)), cf_hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

void vertex() {
	v_tip = UV2.y;
	v_side = UV2.x;
	v_sheen = 0.0;
	if (growth < 0.04) {
		// Prep, fallow or just cut: nothing standing, sheet below the ground.
		VERTEX.y -= 0.6;
	} else {
		// A ragged top: the same world noise on the top and on a wall's top
		// edge, so they meet.
		float rag = 0.84 + 0.3 * cf_noise(UV * 0.45) + 0.08 * cf_noise(UV * 3.1);
		VERTEX.y += UV2.y * blade_h * growth * rag;
		vec3 inst_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
		float vert_phase = dot(VERTEX, vec3(17.3, 31.1, 11.7));
		float sheen;
		VERTEX = apply_vegetation_wind(VERTEX, inst_pos, mat3(MODEL_MATRIX), UV2.y, vert_phase, sheen);
		v_sheen = sheen;
	}
}

void fragment() {
	vec2 p = UV;
	float n = cf_noise(p * 2.3) * 0.55 + cf_noise(p * 8.0) * 0.3 + cf_noise(p * 27.0) * 0.15;
	// The sheet only has corners, so the vertex wind barely shows. The stripe
	// phase rides the same wind uniforms. The eye meets the side of the
	// volume, so the stalks run up v_tip, not across the world XZ.
	float along = dot(p, wind_direction);
	float wobble = sin(TIME * sway_frequency * 1.7 + along * 0.4) * wind_strength * 18.0;
	float bend = cf_noise(p * 0.35) * 1.4 + wobble;
	// Cycles per metre along the row: wheat fine, barley broader, rye between.
	float pitch = cereal_form < 0.5 ? 14.0 : (cereal_form < 1.5 ? 7.0 : 10.0);
	float stalk = 0.5 + 0.5 * sin((p.x + p.y) * pitch + bend);
	// Taken outside the branch: derivatives in uneven control flow are undefined.
	float near = 1.0 - smoothstep(0.02, 0.06, length(fwidth(p)));
	if (v_side > 0.5) {
		// A wall runs any way across the world: stalks on both axes.
		stalk = 0.5 + 0.25 * (sin(p.x * pitch + bend) + sin(p.y * pitch * 1.13 + bend * 0.7));
		// A comb of stalk tips instead of a straight edge, up close only (far
		// off it would alias into beads).
		float near = 1.0 - smoothstep(0.02, 0.06, length(fwidth(p)));
		if (v_tip > 1.0 - near * (0.34 - 0.3 * stalk + 0.1 * cf_noise(p * 11.0))) {
			discard;
		}
	}
	// Seen from above, hard stripes read as rows of corrugation: keep them soft
	// and broken by the noise.
	float blades = mix(v_side > 0.5 ? 0.5 : mix(0.62, 0.82, n), 1.0, smoothstep(0.15, 0.85, stalk));
	vec3 col = mix(young, ripe_color, clamp(ripe, 0.0, 1.0));
	col *= (0.82 + 0.28 * n) * blades;
	col = mix(col * 0.55, col, smoothstep(0.02, 0.22, v_tip));
	// The stems low on a wall are in the crop's own shade.
	col = mix(col, col * mix(0.42, 1.0, smoothstep(0.1, 0.8, v_tip)), v_side);
	// Heads on the side as well as the top. Wheat: modest head, fine awns.
	// Barley: a short wide dense head. Rye: a long sparse head.
	float head_y0 = 0.72;
	float head_y1 = 0.90;
	float awn = 1.0;
	float density = 0.42;
	float cells = 6.0;
	float ax = 0.02;
	float ay = 0.08;
	if (cereal_form >= 0.5 && cereal_form < 1.5) {
		head_y0 = 0.58;
		head_y1 = 0.82;
		awn = 0.05;
		density = 0.12;
		cells = 4.0;
		ax = 0.055;
		ay = 0.10;
	} else if (cereal_form >= 1.5) {
		head_y0 = 0.62;
		head_y1 = 0.96;
		awn = 0.25;
		density = 0.55;
		cells = 5.0;
		ax = 0.012;
		ay = 0.18;
	}
	float head_gate = smoothstep(head_y0, head_y1, v_tip) * smoothstep(0.55, 0.85, growth);
	if (head_gate > 0.0) {
		vec2 g = p * vec2(cells, cells * 0.65);
		vec2 cell = floor(g);
		vec2 q = fract(g) - 0.5;
		float h = cf_hash(cell);
		q.y += (v_tip - head_y0) * 1.4 - 0.4;
		float e = (q.x * q.x) / ax + (q.y * q.y) / ay;
		float head = (1.0 - smoothstep(0.55, 1.05, e)) * step(density, h) * head_gate * smoothstep(0.2, 0.7, stalk);
		vec3 head_col = mix(ripe_color * 0.9, ripe_color * 1.2 + vec3(0.06, 0.04, 0.0), ripe);
		col = mix(col, head_col, head * 0.92);
		float awn_mask = smoothstep(head_y1 - 0.04, 0.99, v_tip) * smoothstep(0.55, 0.92, stalk) * awn;
		col = mix(col, ripe_color * 1.12, awn_mask * 0.75);
	}
	col *= mix(1.0, 0.84, v_side);
	col = vwl_sheen_lift(col, v_sheen);
	ALBEDO = col;
	ROUGHNESS = 0.88;
	SPECULAR = 0.2;
	BACKLIGHT = vec3(0.12, 0.15, 0.05);
}
